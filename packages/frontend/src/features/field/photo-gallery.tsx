import { ImageOff } from 'lucide-react';
import { useState } from 'react';

import { Modal } from '@/components/modal.component';
import { ErrorState, LoadingState } from '@/components/states';
import { badge } from '@/components/ui';
import { formatUtc } from '@/lib/format';

import { loadPhotos, loadPhotoUrl, type PhotoRow } from './field-api';
import { PHOTO_SLOTS } from './field-model';
import { useKeyedLoad } from './use-keyed-load';

const slotLabel = (slot: string | null) => PHOTO_SLOTS.find((s) => s.slot === slot)?.label ?? 'Photo';

/**
 * The photos of one heater or of one request (FV-16, POC-APP-20; D-110). Each picture is read through getPhoto when it
 * is shown; the browser never gets a storage address.
 */
export function PhotoGallery({ atlasEquipmentId, requestId, emptyText }: { atlasEquipmentId?: number; requestId?: number; emptyText: string }) {
  const [attempt, setAttempt] = useState(0);
  const [open, setOpen] = useState<PhotoRow | null>(null);
  const list = useKeyedLoad(JSON.stringify([atlasEquipmentId ?? 0, requestId ?? 0, attempt]), () => loadPhotos({ atlasEquipmentId, requestId }));

  if (list.status === 'loading' || list.status === 'idle') return <LoadingState rows={2} label="Loading photos" />;
  if (list.status === 'error') return <ErrorState message={list.message} onRetry={() => setAttempt((n) => n + 1)} />;
  if (list.data.length === 0) {
    return (
      <p className="flex flex-wrap items-center gap-200 text-300">
        <span className={badge.warning}>No photo</span>
        <span className="text-muted-foreground">{emptyText}</span>
      </p>
    );
  }
  return (
    <>
      <ul className="grid grid-cols-2 gap-300 sm:grid-cols-3 lg:grid-cols-4">
        {list.data.map((p) => (
          <li key={p.fileId} className="flex flex-col gap-100">
            <button type="button" className="overflow-hidden rounded-md border border-border focus-visible:outline-2 focus-visible:outline-ring" onClick={() => setOpen(p)}>
              <Thumb fileId={p.fileId} alt={`${slotLabel(p.photoSlot)} photo`} />
            </button>
            <span className="text-200 font-medium">{slotLabel(p.photoSlot)}</span>
            <span className="text-200 text-muted-foreground">{formatUtc(p.capturedAtUtc ?? p.uploadedAtUtc)}</span>
          </li>
        ))}
      </ul>
      {open ? (
        <Modal title={slotLabel(open.photoSlot)} onClose={() => setOpen(null)} size="lg">
          <Thumb fileId={open.fileId} alt={`${slotLabel(open.photoSlot)} photo, large`} large />
          <p className="mt-200 text-200 text-muted-foreground">
            {open.fileName} · taken {formatUtc(open.capturedAtUtc ?? open.uploadedAtUtc)}
            {open.uploadedBy ? ` · sent by ${open.uploadedBy}` : ''}
          </p>
        </Modal>
      ) : null}
    </>
  );
}

function Thumb({ fileId, alt, large = false }: { fileId: number; alt: string; large?: boolean }) {
  const img = useKeyedLoad(String(fileId), () => loadPhotoUrl(fileId));
  if (img.status === 'ready') {
    return <img src={img.data} alt={alt} className={large ? 'max-h-[70vh] w-full object-contain' : 'aspect-[4/3] w-full object-cover'} />;
  }
  return (
    <div className="flex aspect-[4/3] w-full items-center justify-center bg-muted text-muted-foreground" role={img.status === 'error' ? 'img' : 'status'} aria-label={img.status === 'error' ? 'Photo could not be read' : 'Loading photo'}>
      {img.status === 'error' ? <ImageOff className="icon-size-400" aria-hidden /> : null}
    </div>
  );
}
