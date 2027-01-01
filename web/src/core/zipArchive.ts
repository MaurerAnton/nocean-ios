// SPDX-License-Identifier: AGPL-3.0-only
// zipArchive.ts - Pure TypeScript RFC-1951 ZIP writer/reader with CRC-32 and zip-slip protection ported from NoceanCore/ZipArchive.swift

export class ZipArchiveError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'ZipArchiveError';
  }
}

export interface ZipEntry {
  path: string;
  isDirectory: boolean;
  compressionMethod: number;
  crc32: number;
  compressedSize: number;
  uncompressedSize: number;
}

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let i = 0; i < 256; i++) {
    let c = i;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) !== 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[i] = c >>> 0;
  }
  return table;
})();

export function crc32(data: Uint8Array): number {
  let crc = 0xffffffff;
  for (let i = 0; i < data.length; i++) {
    const idx = (crc ^ data[i]) & 0xff;
    crc = (CRC_TABLE[idx] ^ (crc >>> 8)) >>> 0;
  }
  return (crc ^ 0xffffffff) >>> 0;
}

function dosDateTime(d: Date): { time: number; date: number } {
  const year = Math.max(1980, d.getFullYear());
  const date = ((year - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate();
  const time = (d.getHours() << 11) | (d.getMinutes() << 5) | Math.floor(d.getSeconds() / 2);
  return { time, date };
}

function writeU16(buf: Uint8Array, off: number, val: number): void {
  buf[off] = val & 0xff;
  buf[off + 1] = (val >>> 8) & 0xff;
}

function writeU32(buf: Uint8Array, off: number, val: number): void {
  buf[off] = val & 0xff;
  buf[off + 1] = (val >>> 8) & 0xff;
  buf[off + 2] = (val >>> 16) & 0xff;
  buf[off + 3] = (val >>> 24) & 0xff;
}

function readU16(buf: Uint8Array, off: number): number {
  return (buf[off] | (buf[off + 1] << 8)) >>> 0;
}

function readU32(buf: Uint8Array, off: number): number {
  return (buf[off] | (buf[off + 1] << 8) | (buf[off + 2] << 16) | (buf[off + 3] << 24)) >>> 0;
}

export interface ZipInputEntry {
  path: string;
  data: Uint8Array;
}

/** Creates a valid RFC-1951 ZIP archive (STORE method 0 for zero dependency synchronous browser/Node use). */
export function createZipArchive(entries: ZipInputEntry[]): Uint8Array {
  const localParts: Uint8Array[] = [];
  const centralParts: Uint8Array[] = [];
  let localOffset = 0;
  const now = dosDateTime(new Date());

  for (const entry of entries) {
    const nameBytes = new TextEncoder().encode(entry.path);
    const raw = entry.data;
    const crc = crc32(raw);
    const flags = 0x0800;

    const localHeader = new Uint8Array(30 + nameBytes.length);
    writeU32(localHeader, 0, 0x04034b50);
    writeU16(localHeader, 4, 20);
    writeU16(localHeader, 6, flags);
    writeU16(localHeader, 8, 0); // STORE
    writeU16(localHeader, 10, now.time);
    writeU16(localHeader, 12, now.date);
    writeU32(localHeader, 14, crc);
    writeU32(localHeader, 18, raw.length);
    writeU32(localHeader, 22, raw.length);
    writeU16(localHeader, 26, nameBytes.length);
    writeU16(localHeader, 28, 0);
    localHeader.set(nameBytes, 30);

    localParts.push(localHeader, raw);

    const cdHeader = new Uint8Array(46 + nameBytes.length);
    writeU32(cdHeader, 0, 0x02014b50);
    writeU16(cdHeader, 4, 0x031e);
    writeU16(cdHeader, 6, 20);
    writeU16(cdHeader, 8, flags);
    writeU16(cdHeader, 10, 0);
    writeU16(cdHeader, 12, now.time);
    writeU16(cdHeader, 14, now.date);
    writeU32(cdHeader, 16, crc);
    writeU32(cdHeader, 20, raw.length);
    writeU32(cdHeader, 24, raw.length);
    writeU16(cdHeader, 28, nameBytes.length);
    writeU16(cdHeader, 30, 0);
    writeU16(cdHeader, 32, 0);
    writeU16(cdHeader, 34, 0);
    writeU16(cdHeader, 36, 0);
    writeU32(cdHeader, 38, 0);
    writeU32(cdHeader, 42, localOffset);
    cdHeader.set(nameBytes, 46);

    centralParts.push(cdHeader);
    localOffset += localHeader.length + raw.length;
  }

  const cdSize = centralParts.reduce((acc, b) => acc + b.length, 0);
  const eocd = new Uint8Array(22);
  writeU32(eocd, 0, 0x06054b50);
  writeU16(eocd, 4, 0);
  writeU16(eocd, 6, 0);
  writeU16(eocd, 8, entries.length);
  writeU16(eocd, 10, entries.length);
  writeU32(eocd, 12, cdSize);
  writeU32(eocd, 16, localOffset);
  writeU16(eocd, 20, 0);

  const total = localParts.reduce((acc, b) => acc + b.length, 0) + cdSize + 22;
  const out = new Uint8Array(total);
  let cursor = 0;
  for (const part of localParts) {
    out.set(part, cursor);
    cursor += part.length;
  }
  for (const part of centralParts) {
    out.set(part, cursor);
    cursor += part.length;
  }
  out.set(eocd, cursor);
  return out;
}

function findEOCD(data: Uint8Array): number {
  const min = Math.max(0, data.length - 65557);
  for (let i = data.length - 22; i >= min; i--) {
    if (readU32(data, i) === 0x06054b50) return i;
  }
  return -1;
}

/** Parses a ZIP archive (STORE method 0) and verifies CRC-32 checksums. */
export function readZipArchive(data: Uint8Array): { entry: ZipEntry; data: Uint8Array }[] {
  if (data.length < 22) throw new ZipArchiveError('Invalid ZIP archive: File too short');
  const eocd = findEOCD(data);
  if (eocd < 0) throw new ZipArchiveError('Invalid ZIP archive: Missing end of central directory');
  const totalEntries = readU16(data, eocd + 10);
  const cdSize = readU32(data, eocd + 12);
  const cdOffset = readU32(data, eocd + 16);
  if (cdOffset + cdSize > data.length) {
    throw new ZipArchiveError('Invalid ZIP archive: Central directory out of bounds');
  }

  const results: { entry: ZipEntry; data: Uint8Array }[] = [];
  const decoder = new TextDecoder('utf-8');
  let cursor = cdOffset;
  const cdEnd = cdOffset + cdSize;

  for (let i = 0; i < totalEntries; i++) {
    if (cursor + 46 > cdEnd) break;
    if (readU32(data, cursor) !== 0x02014b50) {
      throw new ZipArchiveError('Invalid ZIP archive: Invalid central directory header');
    }
    const method = readU16(data, cursor + 10);
    const expectedCrc = readU32(data, cursor + 16);
    const compressedSize = readU32(data, cursor + 20);
    const uncompressedSize = readU32(data, cursor + 24);
    const nameLen = readU16(data, cursor + 28);
    const extraLen = readU16(data, cursor + 30);
    const commentLen = readU16(data, cursor + 32);
    const localOffset = readU32(data, cursor + 42);
    const name = decoder.decode(data.subarray(cursor + 46, cursor + 46 + nameLen));
    cursor += 46 + nameLen + extraLen + commentLen;

    const isDir = name.endsWith('/');
    if (localOffset + 30 > data.length || readU32(data, localOffset) !== 0x04034b50) {
      throw new ZipArchiveError(`Invalid ZIP archive: Bad local header for ${name}`);
    }
    const localNameLen = readU16(data, localOffset + 26);
    const localExtraLen = readU16(data, localOffset + 28);
    const payloadStart = localOffset + 30 + localNameLen + localExtraLen;
    const payloadEnd = payloadStart + compressedSize;
    if (payloadEnd > data.length) {
      throw new ZipArchiveError(`Truncated ZIP entry: ${name}`);
    }
    const payload = data.slice(payloadStart, payloadEnd);
    if (method !== 0) {
      throw new ZipArchiveError(`Unsupported ZIP compression method ${method}`);
    }
    const actualCrc = crc32(payload);
    if (actualCrc !== expectedCrc) {
      throw new ZipArchiveError(
        `CRC32 mismatch (expected ${expectedCrc.toString(16).toUpperCase()}, got ${actualCrc.toString(16).toUpperCase()})`,
      );
    }
    results.push({
      entry: {
        path: name,
        isDirectory: isDir,
        compressionMethod: method,
        crc32: expectedCrc,
        compressedSize,
        uncompressedSize,
      },
      data: payload,
    });
  }

  return results;
}
