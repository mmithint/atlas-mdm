/* =====================================================================
   app.usp_equipment_requests   APP-4; MIG-3 rewrite on ATLAS ids; screen S-5 ("Requests on this equipment");
                                function getEquipmentRequests
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only.
   Needs: app.vw_equipment_request, app.vw_request_queue, app.vw_gold_equipment. Test: db/tests/t_request_reads.sql

   Every change request about one object, in any status: for an equipment, its own requests and those about the FLOC it
   is installed at; for a FLOC, its own. Open ones first, newest first, with the overlap count of app.vw_equipment_request
   and gold's SAP status. Open visibility (POC-APP-04).

   Two result sets, always in this order:
     1  one row: total_count
     2  the newest 100 rows: request_id, request_ref, request_status, status_group, is_open, entity_type, atlas_entity_id,
        functional_location, field_code, target_label, target_key, source_label, sap_status, requested_at_utc,
        other_open_requests_same_target, change_action, old_value, new_value (MIG-9: a REPLACE_CLASS row shows as
        "Replace class: old -> new")
   @only_set (testing aid, NULL = all). An unknown object gives a count of 0 and no rows, not an error.
   Refusal: 50341 entity type not EQUIPMENT / FLOC.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_equipment_requests
    @entity_type     nvarchar(10),
    @atlas_entity_id int,
    @only_set        tinyint = NULL
AS
BEGIN
    SET NOCOUNT ON;

    IF @entity_type IS NULL OR @entity_type NOT IN (N'EQUIPMENT', N'FLOC')
        THROW 50341, N'The entity type must be EQUIPMENT or FLOC.', 1;

    DECLARE @floc int = CASE WHEN @entity_type = N'EQUIPMENT'
                             THEN (SELECT TOP (1) e.atlas_floc_id FROM app.vw_gold_equipment AS e WHERE e.atlas_equipment_id = @atlas_entity_id)
                        END;

    DECLARE @ids TABLE (request_id bigint NOT NULL PRIMARY KEY);
    INSERT INTO @ids (request_id)
    SELECT q.request_id
    FROM app.vw_equipment_request AS q
    WHERE (q.entity_type = @entity_type AND q.atlas_entity_id = @atlas_entity_id)
       OR (@floc IS NOT NULL AND q.entity_type = N'FLOC' AND q.atlas_entity_id = @floc);

    IF @only_set IS NULL OR @only_set = 1
    SELECT CAST(COUNT(*) AS int) AS total_count FROM @ids;

    IF @only_set IS NULL OR @only_set = 2
    SELECT TOP (100)
        q.request_id, q.request_ref, q.request_status, rq.status_group, q.is_open, q.entity_type, q.atlas_entity_id,
        q.functional_location, q.field_code, q.target_label, q.target_key, q.source_label, rq.sap_status, q.requested_at_utc,
        q.other_open_requests_same_target, rq.change_action, rq.old_value, rq.new_value
    FROM @ids AS i
    JOIN app.vw_equipment_request AS q ON q.request_id = i.request_id
    JOIN app.vw_request_queue AS rq ON rq.request_id = i.request_id
    ORDER BY q.is_open DESC, q.requested_at_utc DESC, q.request_id DESC;
END
