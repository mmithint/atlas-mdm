/* dev.usp_simulate_gold_event: writes one gold event into the dev mirror, as the data engineer's nightly build and export
   would (FINAL_PLAN_2.0/03 sections 4.4 and 5). MIG-1. Lets the whole SAP lifecycle be shown on the mirror before the
   data engineer's notebooks exist; the app reads these events with app.usp_ingest_gold_events (MIG-4). Called by the
   admin-only "Simulate SAP event" card (MIG-3), removed from the deployed app in APP-10.

   @event_type and the change it makes to dev.gold_applied_change (by @change_request_id, which must have been applied):
     SUBMITTED        PendingSAP or Rejected -> Submitted (in an EVOLVE file; @export_batch_id optional)   build mode STATUS
     SAP_VERIFIED     PendingSAP, Submitted, Mismatch or Rejected -> InSync (closed); SAP value = approved   build mode FULL
     SAP_MISMATCH     PendingSAP or Submitted -> Mismatch; @sap_value required and different from the approved value;
                      gold keeps the approved value (handoff G-06)                                          build mode FULL
     SAP_REJECTED     Submitted -> Rejected                                                                 build mode STATUS
     SAP_DATA_CHANGED no applied change needed: SAP changed a value on a target (@change_request_id's target, or
                      @entity_type + @atlas_entity_id + @target_table + column / class / characteristic); @sap_value is
                      the new SAP value. Nothing in gold changes (the app flags open requests on that target)  build mode FULL
   Any other move: THROW 50712. Synthetic ids only (negative). Own transaction, or a savepoint inside the caller's. */
CREATE OR ALTER PROCEDURE dev.usp_simulate_gold_event
    @event_type          nvarchar(24),
    @change_request_id   bigint        = NULL,
    @sap_value           nvarchar(400) = NULL,
    @export_batch_id     int           = NULL,
    @entity_type         nvarchar(10)  = NULL,
    @atlas_entity_id     int           = NULL,
    @target_table        nvarchar(64)  = NULL,
    @column_name         nvarchar(128) = NULL,
    @class_name          nvarchar(20)  = NULL,
    @characteristic_name nvarchar(30)  = NULL,
    @actor               nvarchar(256),
    @o_event_id          bigint        = NULL OUTPUT,
    @o_build_run_id      int           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT OFF;
    DECLARE @now datetime2(3) = SYSUTCDATETIME(), @outer int = @@TRANCOUNT;
    DECLARE @status nvarchar(12), @approved nvarchar(400), @requested_old nvarchar(400), @new_status nvarchar(12), @mode nvarchar(10);
    DECLARE @msg nvarchar(400), @run int, @event bigint;

    IF @event_type IS NULL OR @event_type NOT IN (N'SUBMITTED', N'SAP_VERIFIED', N'SAP_MISMATCH', N'SAP_REJECTED', N'SAP_DATA_CHANGED')
        THROW 50710, N'@event_type must be SUBMITTED, SAP_VERIFIED, SAP_MISMATCH, SAP_REJECTED or SAP_DATA_CHANGED.', 1;
    IF NULLIF(LTRIM(RTRIM(@actor)), N'') IS NULL
        THROW 50703, N'@actor is required.', 1;

    IF @change_request_id IS NOT NULL
    BEGIN
        SELECT @status = a.sync_status, @approved = a.approved_value, @requested_old = a.requested_old_value,
               @entity_type = a.entity_type, @atlas_entity_id = a.atlas_entity_id, @target_table = a.target_table,
               @column_name = a.column_name, @class_name = a.class_name, @characteristic_name = a.characteristic_name
        FROM dev.gold_applied_change AS a WHERE a.change_request_id = @change_request_id;
        IF @status IS NULL
            THROW 50711, N'This request has no row in dev.gold_applied_change: apply it first (dev.usp_build_golden REQUEST).', 1;
    END
    ELSE IF @event_type <> N'SAP_DATA_CHANGED'
        THROW 50711, N'@change_request_id is required for this event type.', 1;

    IF @event_type = N'SAP_DATA_CHANGED' AND (@entity_type IS NULL OR @atlas_entity_id IS NULL OR @target_table IS NULL)
        THROW 50713, N'SAP_DATA_CHANGED needs a request or @entity_type, @atlas_entity_id and @target_table.', 1;
    IF @atlas_entity_id >= 0
        THROW 50715, N'Synthetic (negative) ATLAS ids only.', 1;

    SET @new_status = CASE
        WHEN @event_type = N'SUBMITTED'    AND @status IN (N'PendingSAP', N'Rejected') THEN N'Submitted'
        WHEN @event_type = N'SAP_VERIFIED' AND @status IN (N'PendingSAP', N'Submitted', N'Mismatch', N'Rejected') THEN N'InSync'
        WHEN @event_type = N'SAP_MISMATCH' AND @status IN (N'PendingSAP', N'Submitted') THEN N'Mismatch'
        WHEN @event_type = N'SAP_REJECTED' AND @status = N'Submitted' THEN N'Rejected'
        WHEN @event_type = N'SAP_DATA_CHANGED' THEN @status
        ELSE NULL END;
    IF @event_type <> N'SAP_DATA_CHANGED' AND @new_status IS NULL
    BEGIN
        SET @msg = N'A ' + @event_type + N' event is not possible from sync status ' + @status + N'.';
        THROW 50712, @msg, 1;
    END
    IF @event_type = N'SAP_MISMATCH'
       AND (@sap_value IS NULL OR UPPER(LTRIM(RTRIM(@sap_value))) = UPPER(LTRIM(RTRIM(ISNULL(@approved, N'')))))
        THROW 50714, N'SAP_MISMATCH needs @sap_value different from the approved value.', 1;

    SET @mode = CASE WHEN @event_type IN (N'SUBMITTED', N'SAP_REJECTED') THEN N'STATUS' ELSE N'FULL' END;

    IF @outer = 0 BEGIN TRANSACTION; ELSE SAVE TRANSACTION dev_simulate_event;
    BEGIN TRY
        INSERT INTO dev.gold_build_run
            (mode, sap_batch_id, change_request_id, started_by, started_at_utc, completed_at_utc, status, entities_inserted,
             entities_updated, changes_applied, changes_stale, changes_posted, changes_mismatch, population_rows, error_message)
        VALUES (@mode, NULL, @change_request_id, @actor, @now, @now, N'SUCCEEDED', 0, 0, 0, 0,
                CASE WHEN @event_type = N'SAP_VERIFIED' THEN 1 ELSE 0 END, CASE WHEN @event_type = N'SAP_MISMATCH' THEN 1 ELSE 0 END, 0,
                N'simulated by dev.usp_simulate_gold_event');
        SET @run = CAST(SCOPE_IDENTITY() AS int);

        IF @event_type <> N'SAP_DATA_CHANGED'
            UPDATE dev.gold_applied_change
            SET sync_status = @new_status,
                submitted_at_utc = CASE WHEN @event_type = N'SUBMITTED' THEN @now ELSE submitted_at_utc END,
                export_batch_id = CASE WHEN @event_type = N'SUBMITTED' THEN @export_batch_id ELSE export_batch_id END,
                closed_at_utc = CASE WHEN @event_type = N'SAP_VERIFIED' THEN @now ELSE closed_at_utc END,
                sap_value_current = CASE WHEN @event_type = N'SAP_VERIFIED' THEN approved_value
                                         WHEN @event_type = N'SAP_MISMATCH' THEN @sap_value ELSE sap_value_current END,
                message = N'Simulated ' + @event_type + N'.'
            WHERE change_request_id = @change_request_id;

        /* the target row's own sap_sync_status follows the change */
        IF @event_type IN (N'SUBMITTED', N'SAP_VERIFIED')
        BEGIN
            IF @target_table = N'equipment_characteristic'
                UPDATE dev.gold_equipment_characteristic SET sap_sync_status = @new_status, _rebuilt_at_utc = @now
                WHERE atlas_equipment_id = @atlas_entity_id AND equip_class = @class_name AND characteristic = @characteristic_name AND value_seq = 1;
            ELSE IF @target_table = N'floc_characteristic'
                UPDATE dev.gold_floc_characteristic SET sap_sync_status = @new_status, _rebuilt_at_utc = @now
                WHERE atlas_floc_id = @atlas_entity_id AND floc_class = @class_name AND characteristic = @characteristic_name AND value_seq = 1;
            ELSE IF @target_table = N'equipment_class'
                UPDATE dev.gold_equipment_class SET sap_sync_status = @new_status, _rebuilt_at_utc = @now
                WHERE atlas_equipment_id = @atlas_entity_id AND equip_class = @class_name;
            ELSE IF @target_table = N'floc_class'
                UPDATE dev.gold_floc_class SET sap_sync_status = @new_status, _rebuilt_at_utc = @now
                WHERE atlas_floc_id = @atlas_entity_id AND floc_class = @class_name;
        END
        IF @entity_type = N'EQUIPMENT'
            UPDATE e SET sap_sync_status = CASE
                    WHEN e.record_origin = N'ATLAS_NEW' THEN N'AtlasOnly'
                    WHEN e.sap_sync_status = N'NotInSAP' THEN N'NotInSAP'
                    WHEN EXISTS (SELECT 1 FROM dev.gold_applied_change AS a WHERE a.entity_type = N'EQUIPMENT' AND a.atlas_entity_id = e.atlas_equipment_id AND a.target_table = N'equipment' AND a.sync_status = N'Submitted') THEN N'Submitted'
                    WHEN EXISTS (SELECT 1 FROM dev.gold_applied_change AS a WHERE a.entity_type = N'EQUIPMENT' AND a.atlas_entity_id = e.atlas_equipment_id AND a.target_table = N'equipment' AND a.sync_status = N'PendingSAP') THEN N'PendingSAP'
                    ELSE N'InSync' END
            FROM dev.gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_entity_id;
        ELSE IF @entity_type = N'FLOC'
            UPDATE f SET sap_sync_status = CASE
                    WHEN f.record_origin = N'ATLAS_NEW' THEN N'AtlasOnly'
                    WHEN f.sap_sync_status = N'NotInSAP' THEN N'NotInSAP'
                    WHEN EXISTS (SELECT 1 FROM dev.gold_applied_change AS a WHERE a.entity_type = N'FLOC' AND a.atlas_entity_id = f.atlas_floc_id AND a.target_table = N'floc' AND a.sync_status = N'Submitted') THEN N'Submitted'
                    WHEN EXISTS (SELECT 1 FROM dev.gold_applied_change AS a WHERE a.entity_type = N'FLOC' AND a.atlas_entity_id = f.atlas_floc_id AND a.target_table = N'floc' AND a.sync_status = N'PendingSAP') THEN N'PendingSAP'
                    ELSE N'InSync' END
            FROM dev.gold_floc AS f WHERE f.atlas_floc_id = @atlas_entity_id;

        INSERT INTO dev.gold_sync_event
            (event_type, change_request_id, entity_type, atlas_entity_id, target_table, column_name, class_name, characteristic_name,
             old_value, new_value, sap_batch_id, export_batch_id, build_run_id, occurred_at_utc, message)
        VALUES (@event_type, CASE WHEN @event_type = N'SAP_DATA_CHANGED' THEN NULL ELSE @change_request_id END,
                @entity_type, @atlas_entity_id, @target_table, @column_name, @class_name, @characteristic_name,
                CASE WHEN @event_type = N'SAP_DATA_CHANGED' THEN NULL ELSE @requested_old END,
                CASE WHEN @event_type IN (N'SAP_MISMATCH', N'SAP_DATA_CHANGED') THEN @sap_value ELSE @approved END,
                NULL, CASE WHEN @event_type = N'SUBMITTED' THEN @export_batch_id END, @run, @now,
                N'Simulated by ' + LEFT(@actor, 200) + N'.');
        SET @event = CAST(SCOPE_IDENTITY() AS bigint);

        IF @outer = 0 COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @outer = 0 AND @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        ELSE IF @outer > 0 AND XACT_STATE() = 1 ROLLBACK TRANSACTION dev_simulate_event;
        THROW;
    END CATCH;

    SELECT @o_event_id = @event, @o_build_run_id = @run;
END;
