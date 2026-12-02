import type { ReactNode } from 'react';

import { Admin } from '@/features/admin/admin.component';
import { Approvals } from '@/features/approvals/approvals.component';
import { RequestDetail } from '@/features/approvals/request-detail.component';
import { EquipmentDetail } from '@/features/equipment/equipment-detail.component';
import { EquipmentSearch } from '@/features/equipment/equipment-search.component';
import { FieldVerify } from '@/features/field-verify/field-verify.component';
import { ExportPage } from '@/features/export/export.component';
import { NewHeaterPage } from '@/features/new-heater/new-heater.component';
import { NewFieldPage } from '@/features/new-field/new-field.component';
import { AssistantPage } from '@/features/assistant/assistant-dock';
import { Home } from '@/features/home/home.component';
import { RulePage } from '@/features/rules/rule-page.component';
import { RulesCatalog } from '@/features/rules/rules-catalog.component';
import { Spikes } from '@/features/spikes/spikes.component';

import { NoAccess, NotFound, Placeholder } from './placeholder.component';
import { PREVIEW_MODE } from './preview';
import { isBuilt, type ScreenId } from './routes';
import type { CurrentRoute } from '@/hooks/use-hash-route';

/**
 * Pages a later phase builds, shown on sample data in the demo build only (`npm run dev:mock`,
 * FINAL PLAN/11 APP-D). Each entry is the real screen component; its phase moves it into the switch below
 * when it calls real functions. A page not listed here shows its placeholder, in the demo too.
 */
const PREVIEW_SCREENS: Partial<Record<ScreenId, (params: Record<string, string>, query: URLSearchParams) => ReactNode>> = {
  // S-1 Home (APP-8): My work from getRequestQueue; Data quality and Pipeline from dev-mock/demo-home.ts
  home: () => <Home />,
  // S-9 Rules (APP-5 catalogue and run, APP-6 editor): sample data from dev-mock/demo-rules.ts
  rules: () => <RulesCatalog />,
  rule: (params) => <RulePage key={params['id']} ruleId={params['id'] ?? ''} />,
  // S-6 Field view (APP-7): the four-step verification on sample data (features/field-verify/config.ts)
  field: () => <FieldVerify />,
  // S-13 Admin (APP-9), admins only (the route check above still applies): sample data from dev-mock/demo-admin.ts
  admin: () => <Admin />,
  // S-11 EVOLVE export (APP-9b), admins only: sample data from features/export/export-api.ts
  export: () => <ExportPage />,
  // EquipmentIQ, full page (the same conversation as the panel): sample assistant from dev-mock/demo-assistant.ts
  assistant: () => <AssistantPage />,
  // S-8 New field request (APP-12): sample data from features/new-field/new-field-api.ts; ?request=<id> opens a returned one
  // S-7 New heater request (APP-7b): sample data from features/new-heater/new-heater-api.ts; ?request=<id> opens a returned one
  'new-heater': (_params, query) => <NewHeaterPage key={query.get('request') ?? 'new'} resendText={query.get('request')} />,
  'new-field': (_params, query) => <NewFieldPage key={query.get('request') ?? 'new'} resendText={query.get('request')} />,
};

/**
 * Chooses the screen for the current address. Built screens are listed here; every other
 * route in `routes.ts` shows its placeholder until its phase builds it.
 */
export function Screen({
  route,
  canManageAdmin,
  preview = PREVIEW_MODE,
}: {
  route: CurrentRoute;
  canManageAdmin: boolean;
  /** Replaced in tests; true only under `npm run dev:mock`. */
  preview?: boolean;
}) {
  const match = route.match;
  if (!match) return <NotFound path={route.path} />;

  const { route: def, params } = match;
  if (def.needsAdmin && !canManageAdmin) return <NoAccess route={def} />;

  if (preview && !isBuilt(def)) {
    const make = PREVIEW_SCREENS[def.id];
    if (make) return make(params, route.query);
  }

  switch (def.id) {
    case 'approvals':
      return <Approvals />;
    case 'request':
      return <RequestDetail key={params['id']} idText={params['id'] ?? ''} />;
    case 'equipment':
      return <EquipmentSearch />;
    case 'equipment-detail':
      return <EquipmentDetail key={params['id']} idText={params['id'] ?? ''} />;
    case 'spikes':
      return <Spikes />;
    default:
      return <Placeholder route={def} />;
  }
}
