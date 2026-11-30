/* =====================================================================
   app.fn_characteristic_class_list   APP-12 New field request (PLAN_3.0/11 section 7 NFR-01; decision D-124)
   Single statement per file; CREATE OR ALTER, safe to run again. Tests: db/tests/t_characteristic_request.sql

   SAP's class list for one object type, the only classes a new field may name (D-124, strict): the distinct currently
   valid classes of app.vw_ref_class_characteristic_def with class type 002 (EQUIPMENT) or 003 (FLOC), as the data
   engineer's handoff section 12 says ("Class of an equipment or FLOC"). Classes without characteristics are not in that
   table (gap G22); when his ref.class exists (DA-53), only this function changes.
   Input: @object_type EQUIPMENT or FLOC (anything else gives no row). Output: class_code, class_description. Reads only.
   ===================================================================== */
CREATE OR ALTER FUNCTION app.fn_characteristic_class_list
(
    @object_type nvarchar(10)
)
RETURNS TABLE
AS
RETURN
(
    SELECT CAST(d.class AS nvarchar(20)) AS class_code,
           CAST(MAX(d.class_description) AS nvarchar(40)) AS class_description
    FROM app.vw_ref_class_characteristic_def AS d
    WHERE d.class_type = CASE UPPER(@object_type) WHEN N'EQUIPMENT' THEN N'002' WHEN N'FLOC' THEN N'003' END
      AND d.is_currently_valid = 1
      AND LEN(d.class) <= 18
    GROUP BY d.class
);
