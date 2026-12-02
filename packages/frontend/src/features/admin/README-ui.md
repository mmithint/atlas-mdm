# Admin screen: UI redesign handoff

These are the Admin screen's UI and UX updates, made on `feature/amockup` from the `mig/gold-v2` Admin screen. They are UI only: the data calls, their inputs and their result shapes are unchanged.

## Take these files (UI)

| File | What changed |
|---|---|
| `admin.component.tsx` + `admin-side-nav.component.tsx` | Side panel navigation: the groups Access · Workflow · Data · System, each folding open to list its sections. The open section is in the address (`#/admin?tab=roles`). |
| `admin-ui.tsx` | Every visual building block: plain `Panel` (no grey header), `SectionHeader`, `Table`, `IconAction`, `SearchBox`, `FilterSelect`, `AdminModal` (the pop-up form), `CheckList`, `Chips`, `Metric`, `Notice`, `InfoTip`, badges. |
| `people-tab.tsx` | Section header with "Invite person" (opens a pop-up). Access requests come first, then People, with search, a status filter and row icon actions. |
| `access-tabs.tsx` | Groups: search, and members in a pop-up. Roles and Role assignments: search and filter, and New/Change open pop-ups. |
| `routes-tab.tsx` | Split into three sections: `RoutesTab` (pop-up form), `RouteCheckTab` (summary figures and a result filter) and `FieldOwnershipTab`. |
| `lists-tabs.tsx` | `DropDownsTab` split into Drop-down lists and `ClassesTab`. Read-only tag in the header. Search columns: a checklist plus an ordered list with up and down icons. |
| `audit-tools-tabs.tsx` | Admin log filters apply as you type, with pagination at the bottom. `ToolsTab` is renamed `IntegrationTab` (figures, pipeline, and Refresh in the header). |
| `../equipment/role-columns.ts` | Only `viewColumn` is used. On `mig/gold-v2` this file already exists with more in it, so keep theirs. |

## Do not take these (preview only)

- `admin-api.ts`: this version reads sample data in memory. Keep the real one from `mig/gold-v2`. The exported names, inputs and result types are the same, so the tabs compile against either.
- `../../dev-mock/admin-sample.ts`: sample data for the preview.
- `admin-api-legacy.ts`, `admin-types.ts`: the old preview Admin, kept for reference.

## Renamed or new exports used by `admin.component.tsx`

- `ToolsTab` is renamed `IntegrationTab`.
- New: `ClassesTab` (`lists-tabs.tsx`), and `RouteCheckTab` and `FieldOwnershipTab` (`routes-tab.tsx`).
- `admin.component.spec.tsx` tests the old single-row tabs. Update it to the group bar: click "Workflow", then the "Route check" tab, and so on.

## Shared pieces this relies on

All of these are already on `mig/gold-v2`:
- `@/components/ui` (`button`, `input`, `badge`, `card`)
- `@/components/states`
- `@/components/modal.component` (`size="lg"`)
- `@/hooks/use-hash-route` and `@/app/router` (`navigate`)

Theme tokens used:
- Colours: `bg-row-hover`, `bg-info` / `text-info-foreground`, `border-divider`, `bg-muted`, `text-brand-foreground`, `bg-danger-bg` / `text-danger-text`, `bg-success` / `border-success-border`.
- Icons: `icon-size-200`.
- Spacing: `px-500` / `pt-400` and so on.
- Type: `text-200`…`text-500`.

All of these exist in `mig/gold-v2`'s `global.css`.

## Renamed labels (labels only)

These follow industry-standard admin naming. Only what the screen shows changed: tab ids (`#/admin?tab=people` …), component names and API names are unchanged. Each renamed label has a `was "..."` comment in the code.

| Was | Now |
|---|---|
| Access | Users & access |
| People | Users (page title: User management) |
| Roles | Roles & permissions |
| Workflow | Approval workflow |
| Route check | Coverage check |
| Field ownership | Data ownership |
| Data | Master data settings |
| Drop-down lists | Picklists |
| Classes | Classification |
| Mandatory fields | Field rules |
| Search columns | Search layouts |
| Admin log | Audit log |
| Integration status | SAP integration |

Kept as they were: Groups, Role assignments, Approval routes, System.

## Pagination

Lists over 10 rows show a pager (Rows per page 10 / 25 / 50 / 100, the range, Previous / Next). It is client-side over the loaded rows: `usePaged` / `<Paged>` / `Pager` in `admin-ui.tsx`. A new search or filter goes back to page 1. The Audit log keeps its own server-side paging (`loadAudit` page / pageSize).

## Floating-label search and filters

New shared file (take it too): `src/components/floating-field.component.tsx` with `FloatingInput` and `FloatingSelect`, a floating-label variant of the app's input and select. Admin's `SearchBox` and `FilterSelect` use it, and `Panel` now shows its `toolbar` (search and filters) at the right of the container's title row instead of on a row below it. The Audit log's e-mail filter uses `FloatingInput` too.

## Dropdown fix (shared `global.css`)

Copy the last rule of `src/global.css` (`@supports (appearance: base-select) { select:not([hidden]):not(.hidden) { display: inline-flex; ... } }`). Without it a select with the `block` class shows its chevron on a second line, which makes the field two lines tall (seen in the Admin pop-up forms).

## Groups and Direct roles dropdowns (Users)

New file: `chip-picker.component.tsx` (`ChipPicker`, `DirectRolesPicker`, `GroupsPicker`). The Groups and Direct roles cells are now dropdowns of role chips that opens a searchable checklist; ticking a role saves at once as a role assignment for that person (`saveAssignment`, principal type USER, scope All ORCM), unticking deactivates it, and re-ticking reactivates the old one. The "Give a direct role" row button is gone. `people-tab.tsx` also loads `loadAssignments` and `loadRoles` for it.

Backend note: it relies on `getAdminPeople.directRoles` being the person's active USER assignments (so both screens agree). In the preview, `admin-api.ts` derives that from the sample assignments the same way, and `admin-sample.ts` gives Alex Kim's Admin role as an assignment.

Groups: ticking calls `setMembership(groupKey, email, true)`, unticking `false` (the same call as the Groups members pop-up). It relies on `getAdminPeople.groupKeys` being the person's active memberships; the preview's `admin-api.ts` derives it that way, and invite / update put the person in the chosen groups.

### Save changes pop-up and Profit centres

The dropdowns (Groups, Direct roles, Profit centres) only change a draft while open. Closing one with a change asks "Save changes to ...?", listing what is added and removed; Cancel discards it. `ChipPicker.onApply` gets `{ add, remove, next }`.

Profit centres: a profit centre scope belongs to a role assignment, so the cell shows the union of the scopes of the person's active direct roles (All ORCM wins), and saving sets the chosen scope on each of those assignments (`saveAssignment('UPDATE', ...)`). With no direct role it is off. If the backend should hold a per-person profit centre list instead, replace `ProfitCentresPicker`'s `apply` and `held`.
