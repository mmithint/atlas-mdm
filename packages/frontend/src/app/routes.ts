/**
 * Every screen of the app, in one table (FINAL PLAN/03 section 2.1).
 *
 * Screens that are not built yet still have a route, so the menu, the links between
 * screens and the profile-aware gating exist from the start; they show a short
 * "built in APP-n" page (app/placeholder). `builtIn` names the phase that fills them.
 *
 * Addresses use the hash (`#/equipment/12?field=tag`): a static host needs no server
 * fallback for them, and a link can be pasted into a message.
 */

export type ScreenId =
  | 'home'
  | 'approvals'
  | 'request'
  | 'equipment'
  | 'equipment-detail'
  | 'field'
  | 'new-heater'
  | 'new-field'
  | 'rule'
  | 'rule-new'
  | 'rule-edit'
  | 'rules'
  | 'measures'
  | 'export'
  | 'notifications'
  | 'admin'
  | 'spikes';

export interface RouteDef {
  id: ScreenId;
  /** Screen code from the plan (S-1 ... S-13); the spike page has none. */
  screen: string | null;
  title: string;
  /** What the screen is for, in a plain sentence (shown on placeholders). */
  summary: string;
  /** Path pattern; `:name` matches one segment. More specific patterns come first. */
  pattern: string;
  /** Shown in the menu. */
  inMenu: boolean;
  /** Only people with the admin right see it in the menu and may open it. */
  needsAdmin: boolean;
  /** The phase that builds the screen. */
  builtIn: string;
}

/** Phases whose screens exist; every other route shows a placeholder (and a "soon" mark in the menu). */
export const BUILT_PHASES: readonly string[] = ['APP-2', 'APP-4', 'APP-5', 'APP-6', 'APP-7a', 'APP-9a', 'APP-8', 'APP-9b'];

export const isBuilt = (route: RouteDef): boolean => BUILT_PHASES.includes(route.builtIn);

export const ROUTES: readonly RouteDef[] = [
  {
    id: 'home',
    screen: 'S-1',
    title: 'Home',
    summary: 'What waits for you, how clean the heater data is, and how requests are moving.',
    pattern: '/',
    inMenu: true,
    needsAdmin: false,
    builtIn: 'APP-8',
  },
  {
    id: 'approvals',
    screen: 'S-2',
    title: 'Approvals',
    summary: 'The change requests waiting for you, by stage; approve, reject or return them.',
    pattern: '/approvals',
    inMenu: true,
    needsAdmin: false,
    builtIn: 'APP-4',
  },
  {
    id: 'request',
    screen: 'S-3',
    title: 'Request',
    summary: 'One change request: values, approval checks, evidence, history and routing.',
    pattern: '/requests/:id',
    inMenu: false,
    needsAdmin: false,
    builtIn: 'APP-4',
  },
  {
    id: 'equipment',
    screen: 'S-4',
    title: 'Equipment',
    summary: 'Find a heater by tag, serial number, equipment number, FLOC, manufacturer, class or profit centre.',
    pattern: '/equipment',
    inMenu: true,
    needsAdmin: false,
    builtIn: 'APP-2',
  },
  {
    id: 'equipment-detail',
    screen: 'S-5',
    title: 'Heater',
    summary: 'Everything about one heater: its golden record, who owns each field, and what is still to come.',
    pattern: '/equipment/:id',
    inMenu: false,
    needsAdmin: false,
    builtIn: 'APP-2',
  },
  {
    id: 'field',
    screen: 'S-6',
    title: 'Field view',
    summary: 'Find a heater on site, mark each field verified or correct it, add a photo.',
    pattern: '/field',
    inMenu: true,
    needsAdmin: false,
    builtIn: 'APP-7a',
  },
  {
    id: 'new-heater',
    screen: 'S-7',
    title: 'New heater',
    summary: 'Ask for a heater that is missing from the master data.',
    pattern: '/new-heater',
    inMenu: false,
    needsAdmin: false,
    builtIn: 'APP-7b',
  },
  {
    id: 'new-field',
    screen: 'S-8',
    title: 'New field request',
    summary: 'Ask for a field (characteristic) that SAP does not have yet.',
    pattern: '/new-field',
    inMenu: false,
    needsAdmin: false,
    builtIn: 'APP-12',
  },
  {
    id: 'rule-new',
    screen: 'S-9',
    title: 'New rule',
    summary: 'Write a new business rule: its query, what it applies to, how it routes, its test objects.',
    pattern: '/rules/new',
    inMenu: false,
    needsAdmin: false,
    builtIn: 'APP-6',
  },
  {
    id: 'rule-edit',
    screen: 'S-9',
    title: 'Edit rule',
    summary: 'Change a rule as a new draft version, test it and preview the requests it would create.',
    pattern: '/rules/:id/edit',
    inMenu: false,
    needsAdmin: false,
    builtIn: 'APP-6',
  },
  {
    id: 'rule',
    screen: 'S-9',
    title: 'Rule',
    summary: 'One business rule: what it checks, its query, its versions, its runs and what it found.',
    pattern: '/rules/:id',
    inMenu: false,
    needsAdmin: false,
    builtIn: 'APP-5',
  },
  {
    id: 'rules',
    screen: 'S-9',
    title: 'Rules',
    summary: 'The business rules that check heater data: catalogue, editor, test, preview, publish.',
    pattern: '/rules',
    inMenu: true,
    needsAdmin: false,
    builtIn: 'APP-5',
  },
  {
    id: 'measures',
    screen: 'S-10',
    title: 'Verification',
    summary: 'How far each heater and business unit is verified, toward the 75% target.',
    pattern: '/measures',
    inMenu: true,
    needsAdmin: false,
    builtIn: 'APP-9',
  },
  {
    id: 'export',
    screen: 'S-11',
    title: 'EVOLVE export',
    summary: 'The nightly files for the SAP loader: each batch, its lines, held lines and why, and the approved changes waiting for a file.',
    pattern: '/export',
    inMenu: true,
    needsAdmin: true,
    builtIn: 'APP-9b',
  },
  {
    id: 'notifications',
    screen: 'S-12',
    title: 'Notifications',
    summary: 'What happened to your requests, and which topics you follow.',
    pattern: '/notifications',
    inMenu: true,
    needsAdmin: false,
    builtIn: 'APP-8',
  },
  {
    id: 'admin',
    screen: 'S-13',
    title: 'Admin',
    summary: 'People and roles, approval routes, drop-down values, mandatory fields, the route check.',
    pattern: '/admin',
    inMenu: true,
    needsAdmin: true,
    builtIn: 'APP-9a',
  },
  {
    id: 'spikes',
    screen: null,
    title: 'Spikes',
    summary: 'Technical checks from the build phase, kept for admins outside the menu. The daily tools are in Admin, Tools.',
    pattern: '/spikes',
    inMenu: false,
    needsAdmin: false,
    builtIn: 'APP-0 (temporary)',
  },
];

export interface RouteMatch {
  route: RouteDef;
  params: Record<string, string>;
}

const splitPath = (path: string): string[] => path.split('/').filter((s) => s.length > 0);

/** Matches a path such as `/equipment/12` against the table; null when nothing fits. */
export function matchRoute(path: string): RouteMatch | null {
  const segments = splitPath(path);
  for (const route of ROUTES) {
    const pattern = splitPath(route.pattern);
    if (pattern.length !== segments.length) continue;
    const params: Record<string, string> = {};
    let fits = true;
    pattern.forEach((part, i) => {
      const actual = segments[i] ?? '';
      if (part.startsWith(':')) {
        try {
          params[part.slice(1)] = decodeURIComponent(actual);
        } catch {
          fits = false;
        }
      } else if (part !== actual) {
        fits = false;
      }
    });
    if (fits) return { route, params };
  }
  return null;
}

/** The menu entries a person may see. */
export function menuRoutes(canManageAdmin: boolean): RouteDef[] {
  return ROUTES.filter((r) => r.inMenu && (!r.needsAdmin || canManageAdmin));
}

export function routeById(id: ScreenId): RouteDef {
  const found = ROUTES.find((r) => r.id === id);
  if (!found) throw new Error(`Unknown route ${id}`);
  return found;
}

/**
 * A page reached from another one sits under it: the breadcrumb lists the whole chain, and the menu highlights the
 * first link of it (a heater's page lights up "Equipment", a rule's editor lights up "Rules").
 */
export const PARENT_SCREEN: Partial<Record<ScreenId, ScreenId>> = {
  request: 'approvals',
  'equipment-detail': 'equipment',
  'new-heater': 'equipment',
  'new-field': 'equipment',
  rule: 'rules',
  'rule-new': 'rules',
  'rule-edit': 'rule',
};

/**
 * Screens that use the whole width of the page area, so they grow when the menu folds to a strip: lists and wide tables.
 * Every other screen keeps a readable maximum width.
 */
export const FULL_WIDTH_SCREENS: ReadonlySet<ScreenId> = new Set<ScreenId>(['home', 'equipment', 'equipment-detail', 'approvals', 'request', 'field']);

/** A screen's ancestors from the top down, ending with the screen itself. */
function lineage(id: ScreenId): RouteDef[] {
  const chain: RouteDef[] = [];
  for (let next: ScreenId | undefined = id; next !== undefined; next = PARENT_SCREEN[next]) chain.unshift(routeById(next));
  return chain;
}

/** The menu entry that stands for a screen: the screen itself, or the top of the chain it hangs under. */
export const menuScreenOf = (id: ScreenId): ScreenId => lineage(id)[0]?.id ?? id;

/**
 * The address a pattern stands for, with its `:name` parts filled from the current page's parameters
 * (`/rules/:id` with `{ id: 'a b' }` gives `/rules/a%20b`). Null when a parameter is missing.
 */
export function pathFor(pattern: string, params: Record<string, string>): string | null {
  const parts: string[] = [];
  for (const part of splitPath(pattern)) {
    if (!part.startsWith(':')) {
      parts.push(part);
      continue;
    }
    const value = params[part.slice(1)];
    if (value === undefined) return null;
    parts.push(encodeURIComponent(value));
  }
  return `/${parts.join('/')}`;
}

/** One step of the breadcrumb; `path` is null when the step cannot be linked to. */
export interface Crumb {
  route: RouteDef;
  path: string | null;
}

/** The way to a screen from Home: Home, each parent the screen hangs under, then the screen itself. */
export function breadcrumbOf(id: ScreenId, params: Record<string, string> = {}): Crumb[] {
  const chain = lineage(id);
  const steps = id === 'home' ? chain : [routeById('home'), ...chain];
  return steps.map((route) => ({ route, path: pathFor(route.pattern, params) }));
}
