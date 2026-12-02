import { Database, GitBranch, ServerCog, Users } from 'lucide-react';
import { useState, type ReactNode } from 'react';

import { navigate } from '@/app/router';
import { useHashRoute } from '@/hooks/use-hash-route';

import { SideNav } from './admin-side-nav.component';
import { AssignmentsTab, GroupsTab, RolesTab } from './access-tabs';
import { AuditTab, IntegrationTab } from './audit-tools-tabs';
import { ClassesTab, DropDownsTab, MandatoryFieldsTab, SearchColumnsTab } from './lists-tabs';
import { PeopleTab } from './people-tab';
import { FieldOwnershipTab, RouteCheckTab, RoutesTab } from './routes-tab';

type GroupId = 'access' | 'workflow' | 'data' | 'system';
type TabId = 'people' | 'groups' | 'roles' | 'assignments' | 'routes' | 'route-check' | 'ownership' | 'dropdowns' | 'classes' | 'mandatory' | 'search' | 'audit' | 'integration';

/**
 * LABELS RENAMED to industry-standard admin naming (Entra, Google Workspace, Atlassian, SAP MDG). Only the visible
 * labels and section titles changed; every `id` (and so `#/admin?tab=...`), component and API name is as before.
 * "Approval routes" and "Groups" / "Role assignments" / "System" were kept. Each renamed label notes its old name.
 *
 * The Admin sections, grouped the way admin consoles usually are: who can do what (Access), how requests are
 * approved (Workflow), the reference data the forms use (Data), and the log and integrations (System).
 */
const GROUPS: readonly { id: GroupId; label: string; icon: ReactNode; tabs: readonly { id: TabId; label: string }[] }[] = [
  {
    id: 'access',
    label: 'Users & access', // was 'Access'
    icon: <Users aria-hidden="true" className="icon-size-200" />,
    tabs: [
      { id: 'people', label: 'Users' } /* was 'People' */,
      { id: 'groups', label: 'Groups' },
      { id: 'roles', label: 'Roles & permissions' } /* was 'Roles' */,
      { id: 'assignments', label: 'Role assignments' },
    ],
  },
  {
    id: 'workflow',
    label: 'Approval workflow', // was 'Workflow'
    icon: <GitBranch aria-hidden="true" className="icon-size-200" />,
    tabs: [
      { id: 'routes', label: 'Approval routes' },
      { id: 'route-check', label: 'Coverage check' } /* was 'Route check' */,
      { id: 'ownership', label: 'Data ownership' } /* was 'Field ownership' */,
    ],
  },
  {
    id: 'data',
    label: 'Master data settings', // was 'Data'
    icon: <Database aria-hidden="true" className="icon-size-200" />,
    tabs: [
      { id: 'dropdowns', label: 'Picklists' } /* was 'Drop-down lists' */,
      { id: 'classes', label: 'Classification' } /* was 'Classes' */,
      { id: 'mandatory', label: 'Field rules' } /* was 'Mandatory fields' */,
      { id: 'search', label: 'Search layouts' } /* was 'Search columns' */,
    ],
  },
  {
    id: 'system',
    label: 'System',
    icon: <ServerCog aria-hidden="true" className="icon-size-200" />,
    tabs: [
      { id: 'audit', label: 'Audit log' } /* was 'Admin log' */,
      { id: 'integration', label: 'SAP integration' } /* was 'Integration status' */,
    ],
  },
];

const NAV = GROUPS.map((g) => ({ id: g.id, label: g.label, icon: g.icon, items: g.tabs }));

const groupOf = (tab: TabId): GroupId => GROUPS.find((g) => g.tabs.some((t) => t.id === tab))?.id ?? 'access';
const isTab = (value: string | null): value is TabId => GROUPS.some((g) => g.tabs.some((t) => t.id === value));

/**
 * S-13 Admin (APP-9a; PLAN_3.0/11 section 5). Only admins reach it (the route needs the admin right, and every function
 * behind it checks the right again on the server). A side panel lists the groups and their sections; the open
 * section is in the address (`#/admin?tab=roles`), so a reload or a shared link opens the same place. One section is
 * mounted at a time, so a section loads when it is opened.
 */
export function Admin({ initialTab = 'people' }: { initialTab?: TabId }) {
  const query = useHashRoute().query.get('tab');
  const tab: TabId = isTab(query) ? query : initialTab;
  const group = GROUPS.find((g) => g.id === groupOf(tab)) ?? GROUPS[0];
  const [assignFor, setAssignFor] = useState<string | null>(null);

  const open = (next: TabId) => {
    if (next !== 'assignments') setAssignFor(null);
    navigate('/admin', { tab: next }, { replace: true });
  };
  const giveRole = (email: string) => {
    setAssignFor(email);
    navigate('/admin', { tab: 'assignments' }, { replace: true });
  };

  return (
    <div className="space-y-400">
      {/* The page title, as on the other screens (Equipment, Approvals). */}
      <header className="shrink-0">
        <h1 className="text-600 font-semibold">Admin</h1>
      </header>
      <div className="grid items-start gap-500 lg:grid-cols-[15rem_minmax(0,1fr)]">
        <SideNav groups={NAV} active={tab} onChange={open} label="Admin sections" />
        <div id="admin-panel" aria-label={`${group.label}: ${group.tabs.find((t) => t.id === tab)?.label ?? ''}`} className="min-w-0 space-y-400">
          {tab === 'people' ? <PeopleTab onGiveRole={giveRole} /> : null}
          {tab === 'groups' ? <GroupsTab /> : null}
          {tab === 'roles' ? <RolesTab /> : null}
          {tab === 'assignments' ? <AssignmentsTab key={assignFor ?? 'all'} forPerson={assignFor} /> : null}
          {tab === 'routes' ? <RoutesTab /> : null}
          {tab === 'route-check' ? <RouteCheckTab /> : null}
          {tab === 'ownership' ? <FieldOwnershipTab /> : null}
          {tab === 'dropdowns' ? <DropDownsTab /> : null}
          {tab === 'classes' ? <ClassesTab /> : null}
          {tab === 'mandatory' ? <MandatoryFieldsTab /> : null}
          {tab === 'search' ? <SearchColumnsTab /> : null}
          {tab === 'audit' ? <AuditTab /> : null}
          {tab === 'integration' ? <IntegrationTab /> : null}
        </div>
      </div>
    </div>
  );
}
