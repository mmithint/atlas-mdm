import { Admin } from '@/features/admin/admin.component';
import { Approvals } from '@/features/approvals/approvals.component';
import { RequestDetail } from '@/features/approvals/request-detail.component';
import { EquipmentDetail } from '@/features/equipment/equipment-detail.component';
import { EquipmentSearch } from '@/features/equipment/equipment-search.component';
import { ExportPage } from '@/features/export/export.component';
import { RuleDetail } from '@/features/rules/rule-detail.component';
import { RuleEditorScreen } from '@/features/rules/rule-editor.component';
import { RulesCatalog } from '@/features/rules/rules-catalog.component';
import { FieldView } from '@/features/field/field-view.component';
import { Home } from '@/features/home/home.component';
import { NewFieldPage } from '@/features/new-field/new-field.component';
import { NewHeaterPage } from '@/features/new-heater/new-heater.component';
import { Spikes } from '@/features/spikes/spikes.component';

import { NoAccess, NotFound, Placeholder } from './placeholder.component';
import type { CurrentRoute } from '@/hooks/use-hash-route';

/**
 * Chooses the screen for the current address. Built screens are listed here; every other
 * route in `routes.ts` shows its placeholder until its phase builds it.
 */
export function Screen({ route, canManageAdmin }: { route: CurrentRoute; canManageAdmin: boolean }) {
  const match = route.match;
  if (!match) return <NotFound path={route.path} />;

  const { route: def, params } = match;
  if (def.needsAdmin && !canManageAdmin) return <NoAccess route={def} />;

  switch (def.id) {
    case 'home':
      return <Home />;
    case 'approvals':
      return <Approvals />;
    case 'request':
      return <RequestDetail key={params['id']} idText={params['id'] ?? ''} />;
    case 'equipment':
      return <EquipmentSearch />;
    case 'equipment-detail':
      return <EquipmentDetail key={params['id']} idText={params['id'] ?? ''} />;
    case 'rules':
      return <RulesCatalog />;
    case 'rule':
      return <RuleDetail key={params['id']} idText={params['id'] ?? ''} />;
    case 'rule-new':
      return <RuleEditorScreen key="new" idText={null} />;
    case 'rule-edit':
      return <RuleEditorScreen key={params['id']} idText={params['id'] ?? ''} />;
    case 'field':
      return <FieldView />;
    case 'new-heater':
      return <NewHeaterPage key={route.query.get('request') ?? 'new'} resendText={route.query.get('request')} />;
    case 'new-field':
      return <NewFieldPage key={route.query.get('request') ?? 'new'} resendText={route.query.get('request')} />;
    case 'export':
      return <ExportPage />;
    case 'admin':
      return <Admin />;
    case 'spikes':
      return <Spikes />;
    default:
      return <Placeholder route={def} />;
  }
}
