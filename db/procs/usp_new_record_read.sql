/* =====================================================================
   app.usp_new_record_read      APP-7b: the proposed record of a new heater request, for the request page (NEW-07;
                                decisions D-85, D-113, D-119)
   Single statement per file; CREATE OR ALTER, safe to run again. Reads only. Tests: db/tests/t_new_record.sql

   Two result sets (none when the request is not a new heater request; the function then answers "not found"):
     1 one row: request_id, request_ref, request_status, parent_atlas_floc_id, functional_location, floc_description,
       profit_center_name (shown, not sent, D-117), equip_class, required_source (FIELD_MAP or FALLBACK, D-113),
       missing_count, can_complete (the caller may change "Details for SAP" now: pending, and a member of the current
       stage's group or an admin, D-119), atlas_equipment_id (once gold created it)
     2 one row per field of the form (app.fn_new_record_fields) in display order: field_code, section, label, data_type,
       max_length, unit, list_kind, domain_name, parent_field_code, on_create_only, is_required_final, prefill_source,
       value, is_missing (required before the final approval and empty), updated_by, updated_at_utc
   The values of the lists (classes, codes) are read with app.usp_new_record_form.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_new_record_read
    @request_id  bigint,
    @actor_email nvarchar(256) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @actor nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @status nvarchar(24), @rg nvarchar(64), @ag nvarchar(64), @pc nvarchar(40), @floc nvarchar(40);
    SELECT @status = r.request_status, @rg = r.responsible_group, @ag = r.accountable_group, @pc = r.profit_center_name,
           @floc = r.functional_location
    FROM app.change_request AS r WHERE r.request_id = @request_id AND r.source_type = N'NEW_RECORD';
    IF @status IS NULL RETURN;

    DECLARE @can bit = 0;
    IF @status IN (N'PENDING_RESPONSIBLE', N'PENDING_ACCOUNTABLE') AND @actor IS NOT NULL
    BEGIN
        DECLARE @stage nvarchar(12) = CASE WHEN @status = N'PENDING_RESPONSIBLE' THEN N'RESPONSIBLE' ELSE N'ACCOUNTABLE' END;
        DECLARE @grp nvarchar(64) = CASE WHEN @stage = N'RESPONSIBLE' THEN @rg ELSE @ag END;
        SELECT @can = CASE WHEN ISNULL(e.is_admin, 0) = 1 OR ISNULL(e.is_group_member, 0) = 1 THEN 1 ELSE 0 END
        FROM app.fn_stage_eligibility(@actor, @stage, @grp, @pc) AS e;
    END

    SELECT r.request_id, r.request_ref, r.request_status,
           f.atlas_floc_id AS parent_atlas_floc_id,
           CAST(r.functional_location AS nvarchar(40)) AS functional_location,
           CAST(f.functional_location_description AS nvarchar(100)) AS floc_description,
           CAST(r.profit_center_name AS nvarchar(40)) AS profit_center_name,
           CAST(r.class_code AS nvarchar(20)) AS equip_class,
           (SELECT TOP (1) x.required_source FROM app.fn_new_record_fields() AS x) AS required_source,
           (SELECT COUNT(*) FROM app.fn_new_record_missing(@request_id)) AS missing_count,
           CAST(ISNULL(@can, 0) AS bit) AS can_complete,
           r.atlas_entity_id AS atlas_equipment_id
    FROM app.change_request AS r
    OUTER APPLY (SELECT TOP (1) g.atlas_floc_id, g.functional_location_description FROM app.vw_gold_floc AS g WHERE g.functional_location = r.functional_location) AS f
    WHERE r.request_id = @request_id;

    SELECT fd.field_code, fd.section, fd.label, fd.data_type, fd.max_length, fd.unit, fd.list_kind, fd.domain_name,
           fd.parent_field_code, fd.on_create_only, fd.is_required_final, fd.prefill_source,
           CAST(v.value AS nvarchar(400)) AS value,
           CAST(CASE WHEN fd.is_required_final = 1 AND NULLIF(LTRIM(RTRIM(v.value)), N'') IS NULL THEN 1 ELSE 0 END AS bit) AS is_missing,
           v.updated_by, v.updated_at_utc
    FROM app.fn_new_record_fields() AS fd
    LEFT JOIN app.new_record_value AS v ON v.request_id = @request_id AND v.field_code = fd.field_code
    ORDER BY fd.display_order, fd.field_code;
END
