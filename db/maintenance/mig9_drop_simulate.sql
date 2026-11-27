/* =====================================================================
   mig9_drop_simulate.sql       MIG-9 (decision D-92; PLAN_3.0/03 section 3.4 row D)
   Drops app.usp_gold_simulate_event: the "Simulate SAP event" card is removed from the app, and since the read cutover
   the procedure only refused. The stand-in it called (dev.usp_simulate_gold_event) goes with the dev clean-up (RB-17 C).
   Re-runnable: yes.
   ===================================================================== */
SET NOCOUNT ON;

IF CAST(SERVERPROPERTY('EngineEdition') AS int) = 11
   OR @@VERSION LIKE N'%Data Warehouse%'
   OR DB_NAME() NOT LIKE N'ATLAS[_]SQL[_]DB%'
BEGIN
    PRINT 'FAIL mig9_drop_simulate wrong editor: connected to "' + DB_NAME() + '". Nothing was changed.';
    RETURN;
END

IF OBJECT_ID(N'app.usp_gold_simulate_event', N'P') IS NOT NULL
BEGIN
    EXEC (N'DROP PROCEDURE app.usp_gold_simulate_event;');
    PRINT 'OK  mig9_drop_simulate app.usp_gold_simulate_event dropped';
END
ELSE
    PRINT 'OK  mig9_drop_simulate app.usp_gold_simulate_event was already gone';
