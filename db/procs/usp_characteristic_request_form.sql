/* =====================================================================
   app.usp_characteristic_request_form   APP-12 New field request: the class picker (PLAN_3.0/11 section 7 NFR-01; D-124)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_characteristic_request.sql

   Input : @object_type EQUIPMENT or FLOC.
   Output: one result set, SAP's class list for that object type (app.fn_characteristic_class_list): class_code,
           class_description, ordered by code. An unknown object type gives no row (the function's input check refuses it
           first). Reads only.
   ===================================================================== */
CREATE OR ALTER PROCEDURE app.usp_characteristic_request_form
    @object_type nvarchar(10)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT c.class_code, c.class_description
    FROM app.fn_characteristic_class_list(@object_type) AS c
    ORDER BY c.class_code;
END
