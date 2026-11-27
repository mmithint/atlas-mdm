/* =====================================================================
   app.usp_rule_save_draft      MIG-7 / APP-6 (FINAL_PLAN_2.0/03 section 4.5; V-23; AC-1, AC-9); function saveRuleDraft
                                Tests: db/tests/t_rule_wrappers.sql
   Single statement per file; CREATE OR ALTER, safe to run again.
   Needs: app.fn_rule_rights, app.fn_rules_source, app.security_group, app.group_membership, and the save procedure
   app.fn_rules_source names (dev.usp_rules_save_draft until gate G3, then the data engineer's).

   The app's checks, then the engine's save (the rules procedures trust their caller, DA-25):
     50270  not registered, or no role with can_request_edit_business_rules (and not an admin)
     50271  not a member of the rule's owner group (a new rule: of the owner group named), and not an admin (V-23)
     50272  @is_new = 1 but the rule id exists (AC-1: the id is fixed after the first save; pick another)
     50273  @is_new = 0 but there is no such rule
     50274  the owner group or the resolution group is not a security group of the app
     50277  the data engineer's engine is never called inside an open transaction (as 50185)
   The engine's own refusals (50731 to 50735 in the stand-in) come back unchanged.
   MIG-9: the engine is called with HIS parameters only (handoff v0.3 5.3; PLAN_3.0/03 section 4.5): no @emit_result.
   @fixtures_json in his shape (DA-57): [{"entity_type", "atlas_entity_id", "expected_outcome": VIOLATES | PASSES, "note"}].
   Result: ONE row (rule_id, rule_version, status) when @emit_result = 1; always the OUTPUT parameters.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_rule_save_draft
    @actor_email      nvarchar(256),
    @is_new           bit,
    @rule_id          nvarchar(64),
    @rule_name        nvarchar(200),
    @description      nvarchar(2000),
    @entity_type      nvarchar(10),
    @severity         nvarchar(5),
    @request_mode     nvarchar(14),
    @query_text       nvarchar(max),
    @owner_group      nvarchar(64),
    @resolution_group nvarchar(64)   = NULL,
    @classes_json     nvarchar(4000),
    @change_reason    nvarchar(400),
    @fixtures_json    nvarchar(4000) = NULL,
    @emit_result      bit            = 1,
    @o_rule_version   int            = NULL OUTPUT,
    @o_status         nvarchar(10)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @by nvarchar(256) = LOWER(LTRIM(RTRIM(@actor_email)));
    DECLARE @id nvarchar(64) = UPPER(LTRIM(RTRIM(@rule_id)));
    DECLARE @owner nvarchar(64) = NULLIF(LTRIM(RTRIM(@owner_group)), N''), @res nvarchar(64) = NULLIF(LTRIM(RTRIM(@resolution_group)), N'');
    DECLARE @exists bit, @admin bit, @edit bit, @in_owner bit, @reg bit;
    SELECT @exists = r.rule_exists, @admin = r.is_admin, @edit = r.can_edit_rules, @in_owner = r.in_owner_group, @reg = r.is_registered
    FROM app.fn_rule_rights(@by, @id) AS r;

    IF ISNULL(@reg, 0) = 0 OR (ISNULL(@edit, 0) = 0 AND ISNULL(@admin, 0) = 0)
        THROW 50270, N'Only a person whose role may edit business rules can save a rule.', 1;
    IF ISNULL(@is_new, 0) = 1 AND @exists = 1
        THROW 50272, N'A rule with that id exists already: choose another id, or open the rule to change it.', 1;
    IF ISNULL(@is_new, 0) = 0 AND @exists = 0
        THROW 50273, N'There is no rule with that id.', 1;
    IF @owner IS NULL OR NOT EXISTS (SELECT 1 FROM app.security_group AS g WHERE g.group_key = @owner AND g.is_active = 1)
       OR (@res IS NOT NULL AND NOT EXISTS (SELECT 1 FROM app.security_group AS g WHERE g.group_key = @res AND g.is_active = 1))
        THROW 50274, N'The owner group and the resolution group must be groups of the app (Admin > groups).', 1;
    IF @admin = 0
       AND (   (@exists = 1 AND @in_owner = 0)
            OR NOT EXISTS (SELECT 1 FROM app.group_membership AS m WHERE m.is_active = 1 AND m.user_email = @by AND m.group_key = @owner))
        THROW 50271, N'Only a member of the rule''s owner group (or an admin) may edit it; the owner group must be one of yours.', 1;

    DECLARE @proc nvarchar(128), @src nvarchar(5);
    SELECT @proc = s.save_procedure, @src = s.rules_source FROM app.fn_rules_source() AS s;
    IF @src = N'RULES' AND @@TRANCOUNT > 0
        THROW 50277, N'The rules engine is never called inside an open transaction.', 1;

    DECLARE @ver int, @status nvarchar(10);
    EXEC @proc @rule_id = @id, @rule_name = @rule_name, @description = @description, @entity_type = @entity_type,
               @severity = @severity, @request_mode = @request_mode, @query_text = @query_text, @owner_group = @owner,
               @resolution_group = @res, @classes_json = @classes_json, @fixtures_json = @fixtures_json,
               @change_reason = @change_reason, @actor = @by, @o_rule_version = @ver OUTPUT, @o_status = @status OUTPUT;

    SELECT @o_rule_version = @ver, @o_status = @status;
    IF @emit_result = 1
        SELECT @id AS rule_id, @ver AS rule_version, @status AS status;
END
