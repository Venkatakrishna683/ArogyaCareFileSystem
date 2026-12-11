export const maxImageBytes = 5 * 1024 * 1024;
const maxPixels = 8_000_000;
const maxDimension = 4096;
const crcTable = Uint32Array.from({ length: 256 }, (_, value) => {
  for (let bit = 0; bit < 8; bit++) {
    value = (value >>> 1) ^ ((value & 1) ? 0xedb88320 : 0);
  }
  return value;
});

export class InvalidImage extends Error {}
export class OversizedImage extends InvalidImage {}
type Dimensions = { width: number; height: number };
export type DecodeImage = (bytes: Uint8Array) => Dimensions;

function requireImage(condition: unknown): asserts condition {
  if (!condition) throw new InvalidImage('Invalid or unsupported prescription image');
}

export function inspectImage(bytes: Uint8Array, mime: string): Dimensions {
  requireImage(bytes.length >= 24 && bytes.length <= maxImageBytes);
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const tag = (offset: number) => String.fromCharCode(...bytes.subarray(offset, offset + 4));

  if (mime === 'image/png') {
    requireImage(view.getBigUint64(0) === 0x89504e470d0a1a0an);
    requireImage(bytes.length >= 45 && view.getUint32(8) === 13 && tag(12) === 'IHDR');
    requireImage(view.getUint32(bytes.length - 12) === 0 && tag(bytes.length - 8) === 'IEND' &&
      view.getUint32(bytes.length - 4) === 0xae426082);
    const size = bounded(view.getUint32(16), view.getUint32(20));
    let hasPixels = false;
    for (let offset = 8; offset < bytes.length;) {
      requireImage(offset + 12 <= bytes.length);
      const length = view.getUint32(offset);
      const end = offset + 8 + length;
      requireImage(end + 4 <= bytes.length);
      const type = tag(offset + 4);
      requireImage(!['acTL', 'fcTL', 'fdAT'].includes(type));
      let crc = 0xffffffff;
      for (let i = offset + 4; i < end; i++) crc = (crc >>> 8) ^ crcTable[(crc ^ bytes[i]) & 255];
      requireImage(((~crc) >>> 0) === view.getUint32(end));
      if (type === 'IDAT') hasPixels = true;
      if (type === 'IEND') {
        requireImage(hasPixels && length === 0 && end + 4 === bytes.length);
        return size;
      }
      offset = end + 4;
    }
    throw new InvalidImage('Truncated prescription image');
  }

  if (mime === 'image/jpeg') {
    requireImage(view.getUint16(0) === 0xffd8 && view.getUint16(bytes.length - 2) === 0xffd9);
    for (let offset = 2; offset + 4 <= bytes.length;) {
      requireImage(bytes[offset++] === 0xff);
      while (bytes[offset] === 0xff) offset++;
      const marker = bytes[offset++];
      requireImage(offset + 2 <= bytes.length && marker !== 0xda && marker !== 0xd9);
      const length = view.getUint16(offset);
      requireImage(length >= 2 && offset + length <= bytes.length);
      if (marker === 0xc0 || marker === 0xc2) {
        requireImage(length >= 8);
        return bounded(view.getUint16(offset + 5), view.getUint16(offset + 3));
      }
      offset += length;
    }
  }

  if (mime === 'image/webp') {
    requireImage(tag(0) === 'RIFF' && tag(8) === 'WEBP' && view.getUint32(4, true) === bytes.length - 8);
    let canvas: Dimensions | undefined;
    let frame: Dimensions | undefined;
    for (let offset = 12; offset < bytes.length;) {
      requireImage(offset + 8 <= bytes.length);
      const length = view.getUint32(offset + 4, true);
      const start = offset + 8;
      const end = start + length + (length % 2);
      requireImage(end <= bytes.length);
      const type = tag(offset);
      requireImage(type !== 'ANIM' && type !== 'ANMF');
      if (type === 'VP8X') {
        requireImage(offset === 12 && length === 10 && !(bytes[start] & 2));
        const uint24 = (i: number) => bytes[i] + bytes[i + 1] * 256 + bytes[i + 2] * 65536;
        canvas = bounded(1 + uint24(start + 4), 1 + uint24(start + 7));
      } else if (type === 'VP8 ') {
        requireImage(!frame && length >= 10 && !(bytes[start] & 1) &&
          bytes[start + 3] === 0x9d && bytes[start + 4] === 1 && bytes[start + 5] === 0x2a);
        frame = bounded(view.getUint16(start + 6, true) & 0x3fff, view.getUint16(start + 8, true) & 0x3fff);
      } else if (type === 'VP8L') {
        requireImage(!frame && length >= 5 && bytes[start] === 0x2f);
        const bits = view.getUint32(start + 1, true);
        frame = bounded(1 + (bits & 0x3fff), 1 + ((bits >>> 14) & 0x3fff));
      }
      offset = end;
    }
    requireImage(frame && (!canvas || (canvas.width === frame.width && canvas.height === frame.height)));
    return frame;
  }
  throw new InvalidImage('Invalid or unsupported prescription image');
}

function bounded(width: number, height: number): Dimensions {
  requireImage(width > 0 && height > 0 && width <= maxDimension && height <= maxDimension &&
    width * height <= maxPixels);
  return { width, height };
}

// Allow a bounded discard near the upload limit so the Edge gateway can finish
// forwarding the request and deliver the rejection. Never decode discarded bytes.
const discardCeiling = maxImageBytes + 64 * 1024;

async function discardOversizedUpload(reader: ReadableStreamDefaultReader<Uint8Array>, remaining: number) {
  const cancel = () => { void reader.cancel().catch(() => {}); };
  const timeout = setTimeout(cancel, 10_000);
  try {
    while (remaining >= 0) {
      const { done, value } = await reader.read();
      if (done) return;
      remaining -= value.length;
    }
  } catch {
    // A disconnected client cannot finish sending the body.
  } finally {
    clearTimeout(timeout);
  }
}

export async function validateImage(response: Request | Response, decode: DecodeImage) {
  const declaredMime = response.headers.get('content-type')?.trim().toLowerCase() ?? '';
  const declaredSize = response.headers.get('content-length');
  if (!response.body) throw new InvalidImage('Missing or oversized prescription image');
  const sizeHint = Number(declaredSize);
  if (sizeHint > maxImageBytes) {
    if (response instanceof Request && sizeHint <= discardCeiling) {
      const reader = response.body.getReader();
      try {
        await discardOversizedUpload(reader, discardCeiling);
      } finally {
        void reader.cancel().catch(() => {});
        reader.releaseLock();
      }
    } else {
      void response.body.cancel().catch(() => {});
    }
    throw new OversizedImage('Prescription image exceeds 5 MiB');
  }
  const reader = response.body.getReader();
  let buffer = new Uint8Array(0);
  let size = 0;
  let timedOut = false;
  const timeout = setTimeout(() => {
    timedOut = true;
    void reader.cancel().catch(() => {});
  }, 30_000);
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      const nextSize = size + value.length;
      if (nextSize > maxImageBytes) {
        if (response instanceof Request && nextSize <= discardCeiling) {
          await discardOversizedUpload(reader, discardCeiling - nextSize);
        }
        throw new OversizedImage('Prescription image exceeds 5 MiB');
      }
      if (nextSize > buffer.length) {
        const grown = new Uint8Array(Math.min(maxImageBytes, Math.max(nextSize, buffer.length * 2)));
        grown.set(buffer.subarray(0, size));
        buffer = grown;
      }
      buffer.set(value, size);
      size = nextSize;
    }
    requireImage(!timedOut);
  } finally {
    clearTimeout(timeout);
    void reader.cancel().catch(() => {});
    reader.releaseLock();
  }
  requireImage(declaredSize === null || Number(declaredSize) === size);
  const bytes = buffer.subarray(0, size);
  requireImage(bytes.length >= 24);
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const mime = view.getBigUint64(0) === 0x89504e470d0a1a0an ? 'image/png'
    : view.getUint16(0) === 0xffd8 ? 'image/jpeg'
    : view.getUint32(0) === 0x52494646 && view.getUint32(8) === 0x57454250 ? 'image/webp'
    : null;
  requireImage(mime && mime === declaredMime);
  const expected = inspectImage(bytes, mime);
  try {
    const actual = decode(bytes);
    requireImage(actual.width === expected.width && actual.height === expected.height);
  } catch {
    throw new InvalidImage('Corrupted or truncated prescription image');
  }
  return { bytes, mime };
}
