import { describe, expect, it } from 'vitest';

import { fitView, flightAt, landRings, planFlight, project, rFromZoom, unproject, zoomAround, type Size } from './globe-engine';

const s: Size = { w: 800, h: 600 };

describe('globe engine', () => {
  it('projects the centre to the middle of the screen and back', () => {
    const v = { lon: -103.7, lat: 32.2, r: rFromZoom(12) };
    const [x, y, f] = project(v, s, -103.7, 32.2);
    expect([x, y]).toEqual([400, 300]);
    expect(f).toBeCloseTo(1);
    const [px, py] = project(v, s, -103.69, 32.21);
    const back = unproject(v, s, px, py)!;
    expect(back[0]).toBeCloseTo(-103.69, 6);
    expect(back[1]).toBeCloseTo(32.21, 6);
  });

  it('hides the far side of the globe', () => {
    const v = { lon: 0, lat: 0, r: 200 };
    expect(project(v, s, 180, 0)[2]).toBeLessThan(0);
    expect(unproject(v, s, 0, 0)).toBeNull();
  });

  it('fits a set of points on screen', () => {
    const pts: [number, number][] = [
      [-103.8, 32.1],
      [-103.6, 32.3],
    ];
    const v = fitView(s, pts)!;
    for (const [lon, lat] of pts) {
      const [x, y, f] = project(v, s, lon, lat);
      expect(f).toBeGreaterThan(0);
      expect(x).toBeGreaterThanOrEqual(0);
      expect(x).toBeLessThanOrEqual(s.w);
      expect(y).toBeGreaterThanOrEqual(0);
      expect(y).toBeLessThanOrEqual(s.h);
    }
  });

  it('keeps the place under the cursor still while zooming', () => {
    const v = { lon: -103.7, lat: 32.2, r: rFromZoom(10) };
    const before = unproject(v, s, 600, 200)!;
    const after = unproject(zoomAround(v, s, 2, 600, 200), s, 600, 200)!;
    expect(after[0]).toBeCloseTo(before[0], 2);
    expect(after[1]).toBeCloseTo(before[1], 2);
  });

  it('flies from start to end, pulling back in the middle of a long hop', () => {
    const from = { lon: 0, lat: 20, r: rFromZoom(12) };
    const to = { lon: -103.7, lat: 32.2, r: rFromZoom(12) };
    const f = planFlight(s, from, to, 0, false);
    expect(f.duration).toBeGreaterThan(0);
    expect(flightAt(f, 0).view.lon).toBeCloseTo(0);
    expect(flightAt(f, f.duration / 2).view.r).toBeLessThan(from.r);
    const end = flightAt(f, f.duration);
    expect(end.done).toBe(true);
    expect(end.view.lon).toBeCloseTo(-103.7);
  });

  it('cuts straight to the end with reduced motion', () => {
    const f = planFlight(s, { lon: 0, lat: 0, r: 300 }, { lon: 10, lat: 10, r: 900 }, 0, true);
    expect(f.duration).toBe(0);
    expect(flightAt(f, 0)).toEqual({ view: { lon: 10, lat: 10, r: 900 }, done: true });
  });

  it('decodes a quantised TopoJSON land object', () => {
    const rings = landRings({
      transform: { scale: [1, 1], translate: [0, 0] },
      arcs: [
        [
          [0, 0],
          [10, 0],
          [0, 10],
          [-10, -10],
        ],
      ],
      objects: { land: { type: 'GeometryCollection', geometries: [{ type: 'Polygon', arcs: [[0]] }] } },
    });
    expect(rings).toEqual([
      [
        [0, 0],
        [10, 0],
        [10, 10],
        [0, 0],
      ],
    ]);
  });
});
