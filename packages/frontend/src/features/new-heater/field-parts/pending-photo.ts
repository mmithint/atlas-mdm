import type { ShrunkPhoto } from './photo-shrink';

/** A photo taken for the visit, kept in the browser until the visit is sent (D-110). */
export interface PendingPhoto {
  key: string;
  slot: string;
  fileName: string;
  capturedAtUtc: string;
  shrunk: ShrunkPhoto;
  status: 'ready' | 'uploading' | 'done' | 'failed';
  error: string | null;
  fileId: number | null;
}

export const MAX_PHOTOS = 20;

/** A picked and shrunk file as a photo of the visit; its time is the file's own (the camera's), else now. */
export function toPending(slot: string, file: File, shrunk: ShrunkPhoto, index: number): PendingPhoto {
  const now = Date.now();
  return {
    key: `${slot}-${now}-${index}`,
    slot,
    fileName: file.name || `${slot.toLowerCase()}.jpg`,
    capturedAtUtc: new Date(file.lastModified || now).toISOString(),
    shrunk,
    status: 'ready',
    error: null,
    fileId: null,
  };
}
