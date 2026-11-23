import { entity, int, text, boolean, role } from '@microsoft/rayfin-core';
import { Source } from '@microsoft/rayfin-connectors';

// app.field_catalog: the fields the app shows, verifies and lets users change
// (FINAL_PLAN_2.0/09 section 2.2, version 2 since migration 0009).
// A TABLE with a real primary key (field_code). Read only (decision D-02).
// Only the columns the screens need are mapped. The target columns of version 2
// (target_table, column_name, class_rule, class_name, characteristic_name,
// change_action, domain_name, domain_parent_column) stay out of the browser: the
// request form gets its targets from getRequestFormOptions (app.fn_request_targets).
// 0009 dropped sap_object, sap_table, sap_column and gold_column; none was mapped,
// so this file did not change shape in MIG-2/MIG-3.
@role('authenticated', ['read'])
@entity()
export class FieldCatalog extends Source({
  schema: 'app',
  table: 'field_catalog',
  primaryKey: ['fieldCode'],
}) {
  @text({ column: 'field_code', max: 64 }) fieldCode!: string;
  @text({ column: 'label', optional: true, max: 100 }) label?: string;
  @text({ column: 'entity_type', optional: true, max: 10 }) entityType?: string;
  @text({ column: 'data_type', optional: true, max: 10 }) dataType?: string;
  @int({ column: 'max_length', optional: true }) maxLength?: number;
  @text({ column: 'unit', optional: true, max: 20 }) unit?: string;
  @text({ column: 'allowed_values_source', optional: true, max: 30 }) allowedValuesSource?: string;
  @boolean({ column: 'is_key_verification_field', optional: true }) isKeyVerificationField?: boolean;
  @boolean({ column: 'is_editable', optional: true }) isEditable?: boolean;
  @text({ column: 'display_group', optional: true, max: 12 }) displayGroup?: string;
  @int({ column: 'display_order', optional: true }) displayOrder?: number;
  @boolean({ column: 'is_mandatory_for_submission', optional: true }) isMandatoryForSubmission?: boolean;
  @boolean({ column: 'is_active', optional: true }) isActive?: boolean;
}
