import Compression
import Foundation

public enum GzipError: LocalizedError, Sendable {
    case truncatedHeader
    case unsupportedCompressionMethod(UInt8)
    case decompressionFailed

    public var errorDescription: String? {
        switch self {
        case .truncatedHeader:
            return "Gzip stream has a truncated or malformed header."
        case .unsupportedCompressionMethod(let method):
            return "Unsupported gzip compression method (\(method))."
        case .decompressionFailed:
            return "Failed to decompress gzip payload."
        }
    }
}

public enum GzipDecompressor: Sendable {
    public static func isGzipCompressed(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.index(after: data.startIndex)] == 0x8B
    }

    /// Decompresses RFC 1952 gzip data using Apple's `Compression` framework.
    /// If `data` does not start with gzip magic bytes (`1F 8B`), returns `data` unchanged.
    public static func decompressIfNeeded(_ data: Data) throws -> Data {
        guard isGzipCompressed(data) else {
            return data
        }
        return try decompress(data)
    }

    public static func decompress(_ data: Data) throws -> Data {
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

        let deflatePayloadCount = bytes.count - offset - 8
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

                let status = compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }

                switch status {
                case COMPRESSION_STATUS_OK:
                    continue
                case COMPRESSION_STATUS_END:
                    return
                default:
                    throw GzipError.decompressionFailed
                }
            }
        }

        return output
    }
}
