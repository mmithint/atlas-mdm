/**
 * The pins and cluster bubbles, as plain DOM (map markers live outside React). Every pin has the same shape; the
 * colour is the verification band and is always paired with a corner mark (! under 50%, half disc 50–99%, check at
 * 100%) and an accessible name, so colour is never the only signal.
 */
import { BANDS, type Band, type Glyph } from './map-model';

const SVG = 'xmlns="http://www.w3.org/2000/svg" aria-hidden="true" focusable="false"';

/** 24-unit glyphs drawn in white inside the pin. */
const GLYPHS: Record<Glyph, string> = {
  heater:
    '<path d="M12 3c.6 2.6 3.8 4.3 3.8 8.3A3.8 3.8 0 0 1 8.2 11.6c0-1.3.6-2.3 1.5-3 .2 1.2.9 2 1.8 2.3C11 8 11.4 5.2 12 3Z" fill="currentColor"/><path d="M7 15.5a5 5 0 0 0 10 0" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>',
  vessel: '<rect x="8" y="3.5" width="8" height="17" rx="4" fill="none" stroke="currentColor" stroke-width="2.2"/><path d="M8 12h8" stroke="currentColor" stroke-width="2"/>',
  reboiler:
    '<rect x="3.5" y="7.5" width="17" height="9" rx="4.5" fill="none" stroke="currentColor" stroke-width="2.2"/><path d="M7 12c1.2-1.4 2.4-1.4 3.6 0s2.4 1.4 3.6 0 2.4-1.4 3 0" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/>',
};

const MARKS: Record<Band, string> = {
  low: '<path d="M8 4.2v4.6" stroke="currentColor" stroke-width="2" stroke-linecap="round"/><circle cx="8" cy="11.6" r="1.2" fill="currentColor"/>',
  part: '<path d="M8 3.5a4.5 4.5 0 0 1 0 9Z" fill="currentColor"/><circle cx="8" cy="8" r="4.5" fill="none" stroke="currentColor" stroke-width="1.5"/>',
  done: '<path d="M4.6 8.3l2.2 2.2 4.6-4.8" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/>',
};

export const glyphSvg = (glyph: Glyph, size = 14): string => `<svg ${SVG} width="${size}" height="${size}" viewBox="0 0 24 24">${GLYPHS[glyph]}</svg>`;

/** The inner markup of one pin: a teardrop in the band's colour, the class glyph, and the band's corner mark. */
export function pinMarkup(band: Band, glyph: Glyph): string {
  return `<svg ${SVG} class="pin-body" width="30" height="38" viewBox="0 0 30 38"><path d="M15 37C15 37 2 23.6 2 14.5a13 13 0 0 1 26 0C28 23.6 15 37 15 37Z" fill="var(${BANDS[band].token})" stroke="#fff" stroke-width="2"/></svg>
<span class="pin-glyph">${glyphSvg(glyph)}</span>
<span class="pin-mark pin-mark-${band}"><svg ${SVG} width="12" height="12" viewBox="0 0 16 16">${MARKS[band]}</svg></span>`;
}

/** A cluster: the count inside a ring split by verification band, so a cluster still says how well verified it is. */
export function clusterMarkup(counts: Record<Band, number>): string {
  const total = counts.low + counts.part + counts.done;
  const size = total >= 25 ? 52 : total >= 10 ? 44 : 38;
  const r = size / 2 - 4;
  const c = 2 * Math.PI * r;
  let offset = 0;
  const arcs = (['low', 'part', 'done'] as const)
    .filter((b) => counts[b] > 0)
    .map((b) => {
      const len = (counts[b] / total) * c;
      const arc = `<circle r="${r}" cx="${size / 2}" cy="${size / 2}" fill="none" stroke="var(${BANDS[b].token})" stroke-width="5" stroke-dasharray="${len} ${c - len}" stroke-dashoffset="${-offset}" transform="rotate(-90 ${size / 2} ${size / 2})"/>`;
      offset += len;
      return arc;
    })
    .join('');
  return `<svg ${SVG} width="${size}" height="${size}" viewBox="0 0 ${size} ${size}"><circle r="${size / 2 - 1}" cx="${size / 2}" cy="${size / 2}" fill="#fff"/>${arcs}</svg><span class="cluster-count">${total}</span>`;
}

export const clusterName = (counts: Record<Band, number>): string => {
  const total = counts.low + counts.part + counts.done;
  return `${total} heaters: ${counts.low} under 50% verified, ${counts.part} 50 to 99%, ${counts.done} fully verified. Select to zoom in.`;
};
