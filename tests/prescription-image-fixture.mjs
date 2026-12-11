import { crc32 } from 'node:zlib';

// Add a valid ancillary PNG chunk so the fixture keeps its original pixel data.
export function pngAtSize(png, size) {
  const chunk = Buffer.alloc(size - png.length, 0x61);
  chunk.writeUInt32BE(chunk.length - 12, 0);
  chunk.write('tEXt', 4);
  chunk.write('Comment\0', 8);
  chunk.writeUInt32BE(crc32(chunk.subarray(4, -4)), chunk.length - 4);
  return Buffer.concat([png.subarray(0, -12), chunk, png.subarray(-12)]);
}
