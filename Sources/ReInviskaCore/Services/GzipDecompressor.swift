import Compression
import Foundation

public enum GzipError: LocalizedError, Sendable, Equatable {
    case truncatedHeader
    case unsupportedCompressionMethod(UInt8)
    case decompressionFailed
    case outputLimitExceeded(limit: Int)
    case checksumMismatch

    public var errorDescription: String? {
        switch self {
        case .truncatedHeader:
            return "Gzip stream has a truncated or malformed header."
        case .unsupportedCompressionMethod(let method):
            return "Unsupported gzip compression method (\(method))."
        case .decompressionFailed:
            return "Failed to decompress gzip payload."
        case .outputLimitExceeded(let limit):
            return "Decompressed gzip payload exceeded the maximum allowed size (\(limit) bytes)."
        case .checksumMismatch:
            return "Gzip trailer CRC32 or uncompressed length verification failed."
        }
    }
}

public enum GzipDecompressor: Sendable {
    /// Default 4 MB decompressed payload cap (well above MKVToolNix's few-KB release XML).
    public static let defaultMaxOutputBytes: Int = 4 * 1024 * 1024

    public static func isGzipCompressed(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.index(after: data.startIndex)] == 0x8B
    }

    /// Decompresses RFC 1952 gzip data using Apple's `Compression` framework.
    /// If `data` does not start with gzip magic bytes (`1F 8B`), enforces `maxOutputBytes` and returns `data` unchanged.
    public static func decompressIfNeeded(
        _ data: Data,
        maxOutputBytes: Int = defaultMaxOutputBytes
    ) throws -> Data {
        let limit = max(0, maxOutputBytes)
        guard isGzipCompressed(data) else {
            guard data.count <= limit else {
                throw GzipError.outputLimitExceeded(limit: limit)
            }
            return data
        }
        return try decompress(data, maxOutputBytes: limit)
    }

    public static func decompress(
        _ data: Data,
        maxOutputBytes: Int = defaultMaxOutputBytes
    ) throws -> Data {
        let limit = max(0, maxOutputBytes)
        let bytes = [UInt8](data)
        guard bytes.count >= 18 else {
            throw GzipError.truncatedHeader
        }
        guard bytes[0] == 0x1F, bytes[1] == 0x8B else {
            throw GzipError.truncatedHeader
        }
        guard bytes[2] == 0x08 else {
            throw GzipError.unsupportedCompressionMethod(bytes[2])
        }

        let flags = bytes[3]
        var offset = 10

        // FEXTRA
        if (flags & 0x04) != 0 {
            guard offset + 2 <= bytes.count else { throw GzipError.truncatedHeader }
            let extraLen = Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
            offset += 2 + extraLen
            guard offset <= bytes.count else { throw GzipError.truncatedHeader }
        }

        // FNAME (zero-terminated)
        if (flags & 0x08) != 0 {
            while offset < bytes.count && bytes[offset] != 0 {
                offset += 1
            }
            guard offset < bytes.count else { throw GzipError.truncatedHeader }
            offset += 1
        }

        // FCOMMENT (zero-terminated)
        if (flags & 0x10) != 0 {
            while offset < bytes.count && bytes[offset] != 0 {
                offset += 1
            }
            guard offset < bytes.count else { throw GzipError.truncatedHeader }
            offset += 1
        }

        // FHCRC
        if (flags & 0x02) != 0 {
            offset += 2
            guard offset <= bytes.count else { throw GzipError.truncatedHeader }
        }

        // Trailer is 8 bytes (CRC32 + ISIZE)
        guard offset <= bytes.count - 8 else {
            throw GzipError.truncatedHeader
        }

        let trailerStart = bytes.count - 8
        let expectedCRC32: UInt32 =
            UInt32(bytes[trailerStart])
            | (UInt32(bytes[trailerStart + 1]) << 8)
            | (UInt32(bytes[trailerStart + 2]) << 16)
            | (UInt32(bytes[trailerStart + 3]) << 24)
        let expectedISIZE: UInt32 =
            UInt32(bytes[trailerStart + 4])
            | (UInt32(bytes[trailerStart + 5]) << 8)
            | (UInt32(bytes[trailerStart + 6]) << 16)
            | (UInt32(bytes[trailerStart + 7]) << 24)

        let deflatePayloadCount = trailerStart - offset
        guard deflatePayloadCount > 0 else {
            throw GzipError.decompressionFailed
        }

        let dummy = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { dummy.deallocate() }

        var stream = compression_stream(
            dst_ptr: dummy,
            dst_size: 0,
            src_ptr: UnsafePointer(dummy),
            src_size: 0,
            state: nil
        )
        let initStatus = compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            throw GzipError.decompressionFailed
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 65_536
        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()

        try bytes.withUnsafeBufferPointer { srcBuffer in
            guard let base = srcBuffer.baseAddress else {
                throw GzipError.decompressionFailed
            }
            stream.src_ptr = base.advanced(by: offset)
            stream.src_size = deflatePayloadCount

            while true {
                stream.dst_ptr = dstBuffer
                stream.dst_size = chunkSize
                let previousSrcSize = stream.src_size

                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    guard output.count <= limit - produced else {
                        throw GzipError.outputLimitExceeded(limit: limit)
                    }
                    output.append(dstBuffer, count: produced)
                }

                switch status {
                case COMPRESSION_STATUS_OK:
                    // Prevent infinite CPU spin on truncated or malformed streams making no progress.
                    if produced == 0 && (stream.src_size == 0 || stream.src_size == previousSrcSize) {
                        throw GzipError.decompressionFailed
                    }
                    continue
                case COMPRESSION_STATUS_END:
                    return
                default:
                    throw GzipError.decompressionFailed
                }
            }
        }

        let actualISIZE = UInt32(truncatingIfNeeded: output.count)
        let actualCRC32 = crc32(output)
        guard actualISIZE == expectedISIZE && actualCRC32 == expectedCRC32 else {
            throw GzipError.checksumMismatch
        }

        return output
    }

    /// Computes the standard IEEE 802.3 CRC-32 checksum used by RFC 1952 gzip trailers.
    public static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crc32Table[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }

    private static let crc32Table: [UInt32] = {
        (0..<256).map { index -> UInt32 in
            var c = UInt32(index)
            for _ in 0..<8 {
                if (c & 1) != 0 {
                    c = 0xEDB8_8320 ^ (c >> 1)
                } else {
                    c >>= 1
                }
            }
            return c
        }
    }()
}
