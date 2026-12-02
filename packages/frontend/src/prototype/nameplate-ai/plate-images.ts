/**
 * PROTOTYPE. Synthetic nameplate "photos", drawn as SVG: a brushed-metal plate riveted to a painted heater shell.
 * Values are stamped where mock-results.json puts their boxes (1200 × 800 image; boxes in % of it), so the boxes
 * land on the text. "glare" adds a hot spot that washes out the design temperature. No real names or IDs.
 */

const W = 1200;
const H = 800;
const VALUE_X = 560;
const CHAR = 20.4; // Courier New at 34 px: 0.6 em per character

const ROWS: readonly { label: string; value: string; y: number }[] = [
  { label: 'MANUFACTURER', value: 'DEMO THERMAL INC.', y: 262 },
  { label: 'MODEL NO.', value: 'SYN-MODEL-1B', y: 322 },
  { label: 'SERIAL NO.', value: 'SYN-SN-0004-A', y: 382 },
  { label: 'TAG NO.', value: 'SYN-TAG-0004', y: 442 },
  { label: 'HEAT DUTY', value: '2.5 MMBTU/HR', y: 502 },
  { label: 'DESIGN PRESS.', value: '150 PSIG', y: 562 },
  { label: 'DESIGN TEMP.', value: '650 °F', y: 622 },
];

const background = `
  <defs>
    <linearGradient id="shell" x1="0" y1="0" x2="0" y2="1">
      <stop offset="0" stop-color="#4a525a"/>
      <stop offset="0.55" stop-color="#363c43"/>
      <stop offset="1" stop-color="#262a2f"/>
    </linearGradient>
    <filter id="grain" x="0" y="0" width="100%" height="100%">
      <feTurbulence type="fractalNoise" baseFrequency="0.9" numOctaves="2" seed="3"/>
      <feColorMatrix values="0 0 0 0 0.5  0 0 0 0 0.5  0 0 0 0 0.5  0 0 0 0.09 0"/>
      <feComposite in2="SourceGraphic" operator="in"/>
    </filter>
    <linearGradient id="metal" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0" stop-color="#e9ecef"/>
      <stop offset="0.35" stop-color="#c9ced3"/>
      <stop offset="0.6" stop-color="#dde1e5"/>
      <stop offset="1" stop-color="#b4bac1"/>
    </linearGradient>
    <filter id="brushed" x="0" y="0" width="100%" height="100%">
      <feTurbulence type="fractalNoise" baseFrequency="0.002 0.85" numOctaves="2" seed="8"/>
      <feColorMatrix values="0 0 0 0 0.35  0 0 0 0 0.37  0 0 0 0 0.4  0 0 0 0.22 0"/>
      <feComposite in2="SourceGraphic" operator="in"/>
    </filter>
    <radialGradient id="rivet" cx="0.35" cy="0.35" r="0.7">
      <stop offset="0" stop-color="#f8f9fa"/>
      <stop offset="0.5" stop-color="#9aa1a8"/>
      <stop offset="1" stop-color="#5b6168"/>
    </radialGradient>
    <filter id="shadow" x="-10%" y="-10%" width="120%" height="130%">
      <feDropShadow dx="0" dy="10" stdDeviation="12" flood-color="#000" flood-opacity="0.45"/>
    </filter>
    <radialGradient id="hot" cx="0.5" cy="0.5" r="0.5">
      <stop offset="0" stop-color="#fff" stop-opacity="0.98"/>
      <stop offset="0.45" stop-color="#fff" stop-opacity="0.85"/>
      <stop offset="1" stop-color="#fff" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="sheen" x1="0" y1="0" x2="1" y2="1">
      <stop offset="0.35" stop-color="#fff" stop-opacity="0"/>
      <stop offset="0.6" stop-color="#fff" stop-opacity="0.35"/>
      <stop offset="0.8" stop-color="#fff" stop-opacity="0"/>
    </linearGradient>
  </defs>
  <rect width="${W}" height="${H}" fill="url(#shell)"/>
  <rect width="${W}" height="${H}" fill="#fff" filter="url(#grain)"/>
  <rect x="0" y="40" width="${W}" height="14" fill="#2a2f34" opacity="0.6"/>
  <rect x="0" y="746" width="${W}" height="14" fill="#2a2f34" opacity="0.6"/>`;

const engraved = (x: number, y: number, text: string, size: number, opts: { anchor?: string; spacing?: number; family?: string; weight?: number; length?: number; opacity?: number } = {}) => {
  const { anchor = 'start', spacing = 0, family = 'Arial Narrow, Arial, sans-serif', weight = 700, length, opacity = 1 } = opts;
  const fit = length ? ` textLength="${length}" lengthAdjust="spacingAndGlyphs"` : '';
  const common = `x="${x}" font-family="${family}" font-size="${size}" font-weight="${weight}" letter-spacing="${spacing}" text-anchor="${anchor}"${fit}`;
  return `<text ${common} y="${y + 1.5}" fill="#ffffff" opacity="${0.55 * opacity}">${text}</text><text ${common} y="${y}" fill="#2b3036" opacity="${opacity}">${text}</text>`;
};

function plate(glare: boolean): string {
  const rows = ROWS.map((r) => {
    const faded = glare && r.label === 'DESIGN TEMP.';
    return (
      engraved(160, r.y, r.label, 25, { spacing: 2.5 }) +
      engraved(VALUE_X, r.y, r.value, 34, { family: 'Courier New, monospace', weight: 700, length: r.value.length * CHAR, opacity: faded ? 0.28 : 1 })
    );
  }).join('');
  const rivets = [
    [142, 132],
    [1058, 132],
    [142, 668],
    [1058, 668],
  ]
    .map(([x, y]) => `<circle cx="${x}" cy="${y}" r="12" fill="url(#rivet)" stroke="#6b7178" stroke-width="1"/>`)
    .join('');
  return `
  <g filter="url(#shadow)">
    <rect x="110" y="100" width="980" height="600" rx="18" fill="url(#metal)"/>
  </g>
  <rect x="110" y="100" width="980" height="600" rx="18" fill="#fff" filter="url(#brushed)"/>
  <rect x="122" y="112" width="956" height="576" rx="12" fill="none" stroke="#8d949b" stroke-width="2" opacity="0.7"/>
  ${rivets}
  ${engraved(600, 165, 'SYN THERMAL SYSTEMS', 30, { anchor: 'middle', spacing: 7 })}
  ${engraved(600, 198, 'FIRED HEATER · PRESSURE VESSEL · SAMPLE PLATE', 17, { anchor: 'middle', spacing: 3, weight: 600 })}
  <line x1="160" y1="216" x2="1040" y2="216" stroke="#7d848b" stroke-width="2" opacity="0.7"/>
  ${rows}
  <line x1="160" y1="646" x2="1040" y2="646" stroke="#7d848b" stroke-width="2" opacity="0.5"/>
  ${engraved(600, 676, 'YEAR BUILT 2014 · SYNTHETIC DEMO DATA', 17, { anchor: 'middle', spacing: 3, weight: 600 })}
  ${glare ? `<rect x="110" y="100" width="980" height="600" rx="18" fill="url(#sheen)"/><ellipse cx="660" cy="606" rx="250" ry="80" fill="url(#hot)"/>` : ''}`;
}

const pipe = `
  <rect x="0" y="300" width="${W}" height="210" fill="#59616a"/>
  <rect x="0" y="300" width="${W}" height="40" fill="#717a83" opacity="0.7"/>
  <rect x="0" y="470" width="${W}" height="40" fill="#2f353b" opacity="0.7"/>
  <rect x="520" y="280" width="60" height="250" rx="6" fill="#4c535b"/>
  <circle cx="550" cy="300" r="9" fill="url(#rivet)"/><circle cx="550" cy="510" r="9" fill="url(#rivet)"/>`;

const svg = (body: string) => `data:image/svg+xml;charset=utf-8,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${W} ${H}" width="${W}" height="${H}">${background}${body}</svg>`)}`;

export const PLATE_IMAGES = {
  clean: svg(plate(false)),
  glare: svg(plate(true)),
  /** A shell with no plate on it: what "No plate found" reads. */
  noPlate: svg(pipe),
} as const;

export type PlateImage = keyof typeof PLATE_IMAGES;
