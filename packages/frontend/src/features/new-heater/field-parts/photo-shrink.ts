/**
 * Shrinks a photo in the browser before upload (D-110): longest side at most 1600 px, re-encoded as JPEG (quality
 * 0.85). A phone photo of 5 to 10 MB becomes a few hundred KB, well inside what a function call carries. A picture
 * already small enough is still re-encoded, which also drops its EXIF data (camera position, device).
 */
export const MAX_SIDE = 1600;
export const JPEG_QUALITY = 0.85;

export interface ShrunkPhoto {
  /** Base64 without the "data:" prefix, as uploadPhoto takes it. */
  dataBase64: string;
  contentType: 'image/jpeg';
  sizeBytes: number;
  width: number;
  height: number;
  /** A data URL for the preview. */
  previewUrl: string;
}

/** The target size for a picture of this size: the same shape, the longest side at most `max`. */
export function fitWithin(width: number, height: number, max = MAX_SIDE): { width: number; height: number } {
  const longest = Math.max(width, height);
  if (longest <= max || longest === 0) return { width, height };
  const scale = max / longest;
  return { width: Math.round(width * scale), height: Math.round(height * scale) };
}

/** Bytes of a base64 string. */
export const base64Bytes = (b64: string): number => Math.floor((b64.length * 3) / 4) - (b64.endsWith('==') ? 2 : b64.endsWith('=') ? 1 : 0);

export async function shrinkPhoto(file: File): Promise<ShrunkPhoto> {
  if (!file.type.startsWith('image/')) throw new Error('That file is not a picture.');
  const bitmap = await createImageBitmap(file);
  try {
    const size = fitWithin(bitmap.width, bitmap.height);
    const canvas = document.createElement('canvas');
    canvas.width = size.width;
    canvas.height = size.height;
    const ctx = canvas.getContext('2d');
    if (!ctx) throw new Error('This browser cannot prepare the photo.');
    ctx.drawImage(bitmap, 0, 0, size.width, size.height);
    const previewUrl = canvas.toDataURL('image/jpeg', JPEG_QUALITY);
    const dataBase64 = previewUrl.slice(previewUrl.indexOf(',') + 1);
    return { dataBase64, contentType: 'image/jpeg', sizeBytes: base64Bytes(dataBase64), width: size.width, height: size.height, previewUrl };
  } finally {
    bitmap.close();
  }
}
