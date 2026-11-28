import { Camera, ScanText, Trash2 } from 'lucide-react';
import { useState } from 'react';
import clsx from 'clsx';

import { badge, button } from '@/components/ui';
import { errorText } from '@/lib/act-answer';

import { AI_SAMPLE, PHOTO_SLOTS } from './field-model';
import { MAX_PHOTOS, toPending, type PendingPhoto } from './pending-photo';
import { shrinkPhoto } from './photo-shrink';

const sizeText = (bytes: number) => (bytes >= 1024 * 1024 ? `${(bytes / 1024 / 1024).toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`);

/**
 * Step 2, Picture Collection (FV-12): four slots, camera or file, none required (D-82). Each picture is shrunk at once
 * (photo-shrink.ts). The nameplate slots carry "Read details from photo", which opens the demo panel (FV-13).
 */
export function PhotosStep({
  photos,
  onChange,
  onUseSample,
  sampleUsed,
}: {
  photos: readonly PendingPhoto[];
  onChange: (next: PendingPhoto[]) => void;
  onUseSample: (fieldCode: string, value: string) => void;
  sampleUsed: readonly string[];
}) {
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [panelFor, setPanelFor] = useState<string | null>(null);

  const add = async (slot: string, files: FileList | null) => {
    if (!files || files.length === 0) return;
    setError(null);
    setBusy(slot);
    const added: PendingPhoto[] = [];
    try {
      for (const file of Array.from(files)) {
        if (photos.length + added.length >= MAX_PHOTOS) {
          setError(`A visit holds at most ${MAX_PHOTOS} photos.`);
          break;
        }
        added.push(toPending(slot, file, await shrinkPhoto(file), added.length));
      }
      onChange([...photos, ...added]);
    } catch (e) {
      setError(errorText(e));
    } finally {
      setBusy(null);
    }
  };

  return (
    <div className="flex flex-col gap-400">
      <p className="text-300 text-muted-foreground">Photos are optional. They are made smaller on this device before they are sent.</p>
      {error ? (
        <p role="alert" className="rounded-md border border-danger-border bg-danger-bg px-300 py-200 text-300 text-danger-text">
          {error}
        </p>
      ) : null}
      {PHOTO_SLOTS.map((s) => {
        const mine = photos.filter((p) => p.slot === s.slot);
        const inputId = `fv-photo-${s.slot}`;
        return (
          <section key={s.slot} aria-labelledby={`${inputId}-title`} className="rounded-lg border border-border bg-card">
            <div className="flex flex-wrap items-center gap-200 border-b border-border bg-muted px-400 py-200">
              <h3 id={`${inputId}-title`} className="min-w-0 flex-1 text-300 font-semibold">
                {s.label}
              </h3>
              <label htmlFor={inputId} className={clsx(button.small, 'cursor-pointer', busy === s.slot && 'pointer-events-none opacity-60')}>
                <Camera className="icon-size-300" aria-hidden />
                {busy === s.slot ? 'Preparing…' : 'Take picture'}
              </label>
              <input
                id={inputId}
                type="file"
                accept="image/*"
                capture="environment"
                multiple
                className="sr-only"
                onChange={(e) => {
                  void add(s.slot, e.target.files);
                  e.target.value = '';
                }}
              />
            </div>
            {mine.length > 0 ? (
              <ul className="grid grid-cols-2 gap-300 p-300 sm:grid-cols-3">
                {mine.map((p) => (
                  <li key={p.key} className="flex flex-col gap-100">
                    <img src={p.shrunk.previewUrl} alt={`${s.label} photo`} className="aspect-[4/3] w-full rounded-md border border-border object-cover" />
                    <div className="flex items-center gap-100 text-200 text-muted-foreground">
                      <span className="min-w-0 flex-1 truncate">{sizeText(p.shrunk.sizeBytes)}</span>
                      <button
                        type="button"
                        className={button.ghost}
                        aria-label="Remove this photo"
                        onClick={() => onChange(photos.filter((x) => x.key !== p.key))}
                      >
                        <Trash2 className="icon-size-300" aria-hidden />
                      </button>
                    </div>
                    {s.nameplate ? (
                      <button type="button" className={button.small} onClick={() => setPanelFor(p.key)}>
                        <ScanText className="icon-size-300" aria-hidden />
                        Read details from photo
                      </button>
                    ) : null}
                  </li>
                ))}
              </ul>
            ) : (
              <p className="px-400 py-300 text-200 text-muted-foreground">No picture yet.</p>
            )}
            {panelFor && mine.some((p) => p.key === panelFor) ? (
              <SamplePanel onUse={onUseSample} used={sampleUsed} onClose={() => setPanelFor(null)} />
            ) : null}
          </section>
        );
      })}
    </div>
  );
}

/** FV-13: the "read details" result, a fixed sample; nothing is used unless the person presses "Use this value". */
function SamplePanel({ onUse, used, onClose }: { onUse: (fieldCode: string, value: string) => void; used: readonly string[]; onClose: () => void }) {
  return (
    <div className="mx-300 mb-300 flex flex-col gap-200 rounded-md border border-info-border bg-info px-300 py-300 text-info-foreground">
      <div className="flex items-center gap-200">
        <span className={badge.warning}>Demo: sample result, AI not connected</span>
        <span className="flex-1" />
        <button type="button" className={button.ghost} onClick={onClose}>
          Close
        </button>
      </div>
      <ul className="flex flex-col gap-100">
        {AI_SAMPLE.map((s) => (
          <li key={s.fieldCode} className="flex flex-wrap items-center gap-200 text-300">
            <span className="w-40 shrink-0 text-muted-foreground">{s.label}</span>
            <span className="min-w-0 flex-1 font-medium">{s.value}</span>
            <button type="button" className={button.small} disabled={used.includes(s.fieldCode)} onClick={() => onUse(s.fieldCode, s.value)}>
              {used.includes(s.fieldCode) ? 'Used' : 'Use this value'}
            </button>
          </li>
        ))}
      </ul>
      <p className="text-200">"Use this value" fills the field in step 1 and marks it Correction Required. Check it there before you send.</p>
    </div>
  );
}
