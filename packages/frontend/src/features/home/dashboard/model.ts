/** PROTOTYPE. The Home dashboard's computed takeaways: the 2027 projection and the request-flow bottleneck. */
import { TARGET, futureMonth } from './sample-data';

export function goalProjection(months: { pct: number }[], gain: number) {
  const now = months[months.length - 1]!.pct;
  const need = Math.ceil(Math.max(0, TARGET - now) / Math.max(gain, 0.01));
  const dec2027 = Math.min(100, +(now + gain * 12).toFixed(0));
  return { now, reachIndex: need - 1, onTrack: need <= 12, dec2027 };
}

export const goalTakeaway = (months: { pct: number }[], gain: number) => {
  const p = goalProjection(months, gain);
  return p.onTrack ? `On track: ${TARGET}% by ${futureMonth(Math.max(0, p.reachIndex))}` : `Behind: projected ${p.dec2027}% by Dec 2027`;
};

export function bottleneckOf(waiting: Record<string, number>): string | null {
  const top = Object.entries(waiting).filter(([k]) => k !== 'Returned').sort((a, b) => b[1] - a[1])[0];
  return top && top[1] > 0 ? top[0] : null;
}
