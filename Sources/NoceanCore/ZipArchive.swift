// SPDX-License-Identifier: AGPL-3.0-only

import Foundation
import zlib

public enum ZipArchiveError: Error, LocalizedError, Equatable {
    case invalidArchive(String)
    case unsupportedCompression(UInt16)
    case decompressionFailed
    case compressionFailed
    case crcMismatch(expected: UInt32, actual: UInt32)
    case truncatedEntry(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): return "Invalid ZIP archive: \(detail)"
        case .unsupportedCompression(let method): return "Unsupported ZIP compression method \(method)"
        case .decompressionFailed: return "Failed to decompress ZIP entry"
        case .compressionFailed: return "Failed to compress ZIP entry"
        case .crcMismatch(let expected, let actual):
            return String(format: "CRC32 mismatch (expected %08X, got %08X)", expected, actual)
        case .truncatedEntry(let name): return "Truncated ZIP entry: \(name)"
        }
    }
}

/// A single entry read from a ZIP archive.
public struct ZipEntry: Equatable, Sendable {
    public let path: String
    public let isDirectory: Bool
    public let compressionMethod: UInt16
    public let crc32: UInt32
    public let compressedSize: UInt32
    public let uncompressedSize: UInt32

    public init(
        path: String,
        isDirectory: Bool = false,
        compressionMethod: UInt16 = 8,
        crc32: UInt32 = 0,
        compressedSize: UInt32 = 0,
        uncompressedSize: UInt32 = 0
    ) {
        self.path = path
        self.isDirectory = isDirectory
        self.compressionMethod = compressionMethod
        self.crc32 = crc32
        self.compressedSize = compressedSize
        self.uncompressedSize = uncompressedSize
    }
}

/// Pure-Swift CRC-32 (IEEE 802.3 polynomial 0xEDB88320) and RFC-1951 ZIP archive reader/writer.
/// Uses Apple's system `zlib` (`libz`) for raw DEFLATE/INFLATE with zero third-party dependencies.
public enum ZipArchive {

    // MARK: - CRC32

    private static let crcTable: [UInt32] = {
        var table = [UInt32](repeating: 0, count: 256)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            table[i] = c
        }
        return table
    }()

    public static func crc32(of data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    // MARK: - Writing

    /// Compresses a list of `(path, data)` entries into a valid RFC-1951 ZIP archive.
    public static func createArchive(entries: [(path: String, data: Data)]) throws -> Data {
        var archive = Data()
        var centralDirectory = Data()

        for entry in entries {
            try autoreleasepool {
                let nameData = Data(entry.path.utf8)
                let rawData = entry.data
                let crc = crc32(of: rawData)
                let compressed = try rawCompress(rawData)

                let payload: Data
                let method: UInt16
                if !compressed.isEmpty && compressed.count < rawData.count {
                    payload = compressed
                    method = 8
                } else {
                    payload = rawData
                    method = 0
                }

                let localOffset = UInt32(archive.count)
                let dosTimeDate = dosDateTime(for: Date())
                let flags: UInt16 = 0x0800 // UTF-8 filename encoding

                // Local file header
                archive.appendLE(UInt32(0x04034B50))
                archive.appendLE(UInt16(20))          // version needed to extract (2.0)
                archive.appendLE(flags)
                archive.appendLE(method)
                archive.appendLE(dosTimeDate.time)
                archive.appendLE(dosTimeDate.date)
                archive.appendLE(crc)
                archive.appendLE(UInt32(payload.count))
                archive.appendLE(UInt32(rawData.count))
                archive.appendLE(UInt16(nameData.count))
                archive.appendLE(UInt16(0))           // extra field length
                archive.append(nameData)
                archive.append(payload)

                // Central directory header
                centralDirectory.appendLE(UInt32(0x02014B50))
                centralDirectory.appendLE(UInt16(0x031E)) // version made by (Unix, 3.0)
                centralDirectory.appendLE(UInt16(20))    // version needed
                centralDirectory.appendLE(flags)
                centralDirectory.appendLE(method)
                centralDirectory.appendLE(dosTimeDate.time)
                centralDirectory.appendLE(dosTimeDate.date)
                centralDirectory.appendLE(crc)
                centralDirectory.appendLE(UInt32(payload.count))
                centralDirectory.appendLE(UInt32(rawData.count))
                centralDirectory.appendLE(UInt16(nameData.count))
                centralDirectory.appendLE(UInt16(0))     // extra length
                centralDirectory.appendLE(UInt16(0))     // comment length
                centralDirectory.appendLE(UInt16(0))     // disk number start
                centralDirectory.appendLE(UInt16(0))     // internal attrs
                centralDirectory.appendLE(UInt32(0))     // external attrs
                centralDirectory.appendLE(localOffset)
                centralDirectory.append(nameData)
            }
        }

        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(centralDirectory.count)
        archive.append(centralDirectory)

        // End of central directory record
        archive.appendLE(UInt32(0x06054B50))
        archive.appendLE(UInt16(0))                  // disk number
        archive.appendLE(UInt16(0))                  // central dir start disk
        archive.appendLE(UInt16(entries.count))      // entries on this disk
        archive.appendLE(UInt16(entries.count))      // total entries
        archive.appendLE(cdSize)
        archive.appendLE(cdOffset)
        archive.appendLE(UInt16(0))                  // comment length
        return archive
    }

    // MARK: - Reading

    /// Parses a ZIP archive and returns all entries with their decompressed payloads in archive order.
    public static func readArchive(_ data: Data) throws -> [(entry: ZipEntry, data: Data)] {
        guard data.count >= 22 else {
            throw ZipArchiveError.invalidArchive("File too short")
        }
        guard let eocdOffset = findEndOfCentralDirectory(in: data) else {
            throw ZipArchiveError.invalidArchive("Missing end of central directory")
        }

        let totalEntries = Int(data.readLE16(at: eocdOffset + 10))
        let cdSize = Int(data.readLE32(at: eocdOffset + 12))
        let cdOffset = Int(data.readLE32(at: eocdOffset + 16))

        if cdOffset == 0xFFFFFFFF || cdSize == 0xFFFFFFFF || totalEntries == 0xFFFF {
            // ZIP64 fallback: scan local headers sequentially if present.
            return try scanLocalHeaders(in: data)
        }

        guard cdOffset >= 0, cdSize >= 0, cdOffset + cdSize <= data.count else {
            return try scanLocalHeaders(in: data)
        }

        var results: [(ZipEntry, Data)] = []
        results.reserveCapacity(totalEntries)
        var cursor = cdOffset
        let cdEnd = cdOffset + cdSize

        for _ in 0..<totalEntries {
            guard cursor + 46 <= cdEnd else { break }
            let sig = data.readLE32(at: cursor)
            guard sig == 0x02014B50 else {
                throw ZipArchiveError.invalidArchive("Invalid central directory header")
            }
            let method = data.readLE16(at: cursor + 10)
            let crc = data.readLE32(at: cursor + 16)
            let compSize = Int(data.readLE32(at: cursor + 20))
            let uncompSize = Int(data.readLE32(at: cursor + 24))
            let nameLen = Int(data.readLE16(at: cursor + 28))
            let extraLen = Int(data.readLE16(at: cursor + 30))
            let commentLen = Int(data.readLE16(at: cursor + 32))
            let localOffset = Int(data.readLE32(at: cursor + 42))
            let nameStart = cursor + 46
            guard nameStart + nameLen <= data.count else {
                throw ZipArchiveError.invalidArchive("Truncated central directory filename")
            }
            let nameData = data.subdata(in: nameStart..<(nameStart + nameLen))
            let name = String(decoding: nameData, as: UTF8.self)
            cursor = nameStart + nameLen + extraLen + commentLen

            let isDir = name.hasSuffix("/")
            if isDir {
                let entry = ZipEntry(
                    path: name,
                    isDirectory: true,
                    compressionMethod: method,
                    crc32: crc,
                    compressedSize: UInt32(compSize),
                    uncompressedSize: UInt32(uncompSize)
                )
                results.append((entry, Data()))
                continue
            }

            // Read local header to find exact payload start.
            guard localOffset >= 0, localOffset + 30 <= data.count else {
                throw ZipArchiveError.truncatedEntry(name)
            }
            guard data.readLE32(at: localOffset) == 0x04034B50 else {
                throw ZipArchiveError.invalidArchive("Invalid local header for \(name)")
            }
            let localNameLen = Int(data.readLE16(at: localOffset + 26))
            let localExtraLen = Int(data.readLE16(at: localOffset + 28))
            let payloadStart = localOffset + 30 + localNameLen + localExtraLen
            guard payloadStart + compSize <= data.count else {
                throw ZipArchiveError.truncatedEntry(name)
            }
            let compressedPayload = data.subdata(in: payloadStart..<(payloadStart + compSize))
            let uncompressed: Data
            switch method {
            case 0:
                uncompressed = compressedPayload
            case 8:
                uncompressed = try rawDecompress(compressedPayload)
            default:
                throw ZipArchiveError.unsupportedCompression(method)
            }
            if uncompSize != Int.max && uncompressed.count != uncompSize {
                throw ZipArchiveError.truncatedEntry(name)
            }
            let actualCRC = crc32(of: uncompressed)
            if actualCRC != crc {
                throw ZipArchiveError.crcMismatch(expected: crc, actual: actualCRC)
            }
            let entry = ZipEntry(
                path: name,
                isDirectory: false,
                compressionMethod: method,
                crc32: crc,
                compressedSize: UInt32(compSize),
                uncompressedSize: UInt32(uncompSize)
            )
            results.append((entry, uncompressed))
        }
        return results
    }

    private static func scanLocalHeaders(in data: Data) throws -> [(entry: ZipEntry, data: Data)] {
        var cursor = 0
        var results: [(ZipEntry, Data)] = []
        while cursor + 30 <= data.count {
            let sig = data.readLE32(at: cursor)
            if sig != 0x04034B50 {
                break
            }
            let flags = data.readLE16(at: cursor + 6)
            let method = data.readLE16(at: cursor + 8)
            let crc = data.readLE32(at: cursor + 14)
            let compSize = Int(data.readLE32(at: cursor + 18))
            let uncompSize = Int(data.readLE32(at: cursor + 22))
            let nameLen = Int(data.readLE16(at: cursor + 26))
            let extraLen = Int(data.readLE16(at: cursor + 28))
            let nameStart = cursor + 30
            guard nameStart + nameLen <= data.count else {
                throw ZipArchiveError.invalidArchive("Truncated local filename")
            }
            let name = String(decoding: data.subdata(in: nameStart..<(nameStart + nameLen)), as: UTF8.self)
            let payloadStart = nameStart + nameLen + extraLen
            if (flags & 0x0008) != 0 {
                // Data descriptor follows stream; use central directory reader instead.
                throw ZipArchiveError.invalidArchive("Data descriptor stream requires central directory")
            }
            guard payloadStart + compSize <= data.count else {
                throw ZipArchiveError.truncatedEntry(name)
            }
            let compressed = data.subdata(in: payloadStart..<(payloadStart + compSize))
            let uncompressed: Data
            switch method {
            case 0: uncompressed = compressed
            case 8: uncompressed = try rawDecompress(compressed)
            default: throw ZipArchiveError.unsupportedCompression(method)
            }
            if crc != 0 {
                let actual = crc32(of: uncompressed)
                if actual != crc {
                    throw ZipArchiveError.crcMismatch(expected: crc, actual: actual)
                }
            }
            let entry = ZipEntry(
                path: name,
                isDirectory: name.hasSuffix("/"),
                compressionMethod: method,
                crc32: crc,
                compressedSize: UInt32(compSize),
                uncompressedSize: UInt32(uncompSize)
            )
            results.append((entry, uncompressed))
            cursor = payloadStart + compSize
        }
        return results
    }

    private static func findEndOfCentralDirectory(in data: Data) -> Int? {
        let minOffset = max(0, data.count - 22 - 65535)
        var offset = data.count - 22
        while offset >= minOffset {
            if data.readLE32(at: offset) == 0x06054B50 {
                return offset
            }
            offset -= 1
        }
        return nil
    }

    // MARK: - Raw DEFLATE / INFLATE via zlib

    public static func rawCompress(_ input: Data) throws -> Data {
        if input.isEmpty { return Data() }
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            -MAX_WBITS,
            8,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { throw ZipArchiveError.compressionFailed }
        defer { deflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)

        let status: Int32 = input.withUnsafeBytes { rawIn in
            guard let baseIn = rawIn.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer(mutating: baseIn)
            stream.avail_in = uInt(input.count)

            while true {
                var rc: Int32 = Z_OK
                let produced: Int = outBuffer.withUnsafeMutableBytes { rawOut in
                    guard let baseOut = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                    stream.next_out = baseOut
                    stream.avail_out = uInt(chunkSize)
                    rc = deflate(&stream, Z_FINISH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(contentsOf: outBuffer[0..<produced])
                }
                if rc == Z_STREAM_END {
                    break
                }
                if rc != Z_OK && rc != Z_BUF_ERROR {
                    return rc
                }
                if stream.avail_out != 0 {
                    break
                }
            }
            return Z_OK
        }

        guard status == Z_OK else { throw ZipArchiveError.compressionFailed }
        return output
    }

    public static func rawDecompress(_ input: Data) throws -> Data {
        if input.isEmpty { return Data() }
        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            -MAX_WBITS,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else { throw ZipArchiveError.decompressionFailed }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 16_384
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)

        var finalStatus: Int32 = Z_OK
        let runStatus: Int32 = input.withUnsafeBytes { rawIn in
            guard let baseIn = rawIn.bindMemory(to: Bytef.self).baseAddress else { return Z_DATA_ERROR }
            stream.next_in = UnsafeMutablePointer(mutating: baseIn)
            stream.avail_in = uInt(input.count)

            while true {
                var rc: Int32 = Z_OK
                let produced: Int = outBuffer.withUnsafeMutableBytes { rawOut in
                    guard let baseOut = rawOut.bindMemory(to: Bytef.self).baseAddress else { return 0 }
                    stream.next_out = baseOut
                    stream.avail_out = uInt(chunkSize)
                    rc = inflate(&stream, Z_NO_FLUSH)
                    return chunkSize - Int(stream.avail_out)
                }
                if produced > 0 {
                    output.append(contentsOf: outBuffer[0..<produced])
                }
                if rc == Z_STREAM_END {
                    finalStatus = Z_OK
                    break
                }
                if rc != Z_OK && rc != Z_BUF_ERROR {
                    finalStatus = rc
                    return rc
                }
                if rc == Z_BUF_ERROR && produced == 0 {
                    finalStatus = Z_DATA_ERROR
                    return Z_DATA_ERROR
                }
                if stream.avail_out != 0 && stream.avail_in == 0 {
                    finalStatus = Z_DATA_ERROR
                    return Z_DATA_ERROR
                }
            }
            return Z_OK
        }

        guard runStatus == Z_OK, finalStatus == Z_OK else {
            throw ZipArchiveError.decompressionFailed
        }
        return output
    }

    private static func dosDateTime(for date: Date) -> (time: UInt16, date: UInt16) {
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(2107, c.year ?? 2026)) - 1980
        let month = max(1, min(12, c.month ?? 1))
        let day = max(1, min(31, c.day ?? 1))
        let hour = max(0, min(23, c.hour ?? 0))
        let minute = max(0, min(59, c.minute ?? 0))
        let second = max(0, min(59, c.second ?? 0))
        let dosTime = UInt16((hour << 11) | (minute << 5) | (second / 2))
        let dosDate = UInt16((year << 9) | (month << 5) | day)
        return (dosTime, dosDate)
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    mutating func appendLE(_ value: UInt32) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    func readLE16(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        let start = startIndex + offset
        let b0 = UInt16(self[start])
        let b1 = UInt16(self[start + 1])
        return b0 | (b1 << 8)
    }

    func readLE32(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        let start = startIndex + offset
        let b0 = UInt32(self[start])
        let b1 = UInt32(self[start + 1])
        let b2 = UInt32(self[start + 2])
        let b3 = UInt32(self[start + 3])
        return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
    }
}
