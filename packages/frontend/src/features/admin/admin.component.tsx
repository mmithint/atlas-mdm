import { useState } from 'react';

import { AssignmentsTab, GroupsTab, RolesTab } from './access-tabs';
import { AuditTab, ToolsTab } from './audit-tools-tabs';
import { DropDownsTab, MandatoryFieldsTab, SearchColumnsTab } from './lists-tabs';
import { PeopleTab } from './people-tab';
import { RoutesTab } from './routes-tab';

type AdminTabId = 'people' | 'groups' | 'assignments' | 'roles' | 'routes' | 'dropdowns' | 'mandatory' | 'search' | 'audit' | 'tools';

const ADMIN_TABS: readonly { id: AdminTabId; label: string }[] = [
  { id: 'people', label: 'People' },
  { id: 'groups', label: 'Groups' },
  { id: 'assignments', label: 'Role assignments' },
  { id: 'roles', label: 'Roles' },
  { id: 'routes', label: 'Approval routes' },
  { id: 'dropdowns', label: 'Drop-down values' },
  { id: 'mandatory', label: 'Mandatory fields' },
  { id: 'search', label: 'Search columns' },
  { id: 'audit', label: 'Admin log' },
  { id: 'tools', label: 'Tools' },
];

/**
 * S-13 Admin (APP-9a; PLAN_3.0/11 section 5). Only admins reach it (the route needs the admin right, and every function
 * behind it checks the right again on the server). One tab at a time is mounted, so a tab loads when it is opened.
 */
export function Admin({ initialTab = 'people' }: { initialTab?: AdminTabId }) {
  const [tab, setTab] = useState<AdminTabId>(initialTab);
  const [assignFor, setAssignFor] = useState<string | null>(null);

  const giveRole = (email: string) => {
    setAssignFor(email);
    setTab('assignments');
  };

  return (
    <div className="space-y-400">
      <div role="tablist" aria-label="Admin sections" className="flex flex-wrap gap-100 border-b border-border">
        {ADMIN_TABS.map((t) => (
          <button
            key={t.id}
            type="button"
            role="tab"
            id={`admin-tab-${t.id}`}
            aria-selected={tab === t.id}
            aria-controls="admin-panel"
            onClick={() => {
              setTab(t.id);
              if (t.id !== 'assignments') setAssignFor(null);
            }}
            className={`-mb-px border-b-2 px-300 py-200 text-300 transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring ${
              tab === t.id ? 'border-ring font-medium text-foreground' : 'border-transparent text-muted-foreground hover:text-foreground'
            }`}
          >
            {t.label}
          </button>
        ))}
      </div>
      <div id="admin-panel" role="tabpanel" aria-labelledby={`admin-tab-${tab}`}>
        {tab === 'people' ? <PeopleTab onGiveRole={giveRole} /> : null}
        {tab === 'groups' ? <GroupsTab /> : null}
        {tab === 'assignments' ? <AssignmentsTab key={assignFor ?? 'all'} forPerson={assignFor} /> : null}
        {tab === 'roles' ? <RolesTab /> : null}
        {tab === 'routes' ? <RoutesTab /> : null}
        {tab === 'dropdowns' ? <DropDownsTab /> : null}
        {tab === 'mandatory' ? <MandatoryFieldsTab /> : null}
        {tab === 'search' ? <SearchColumnsTab /> : null}
        {tab === 'audit' ? <AuditTab /> : null}
        {tab === 'tools' ? <ToolsTab /> : null}
      </div>
    </div>
  );
}
