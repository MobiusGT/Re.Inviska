import AVFoundation
import CoreMedia
import Foundation

/// Remuxes compressed samples. Both input and output live in the runner's private staging directory.
public enum StreamContainerWrapper: Sendable {
    public static func targetExtension(forCodecID codecID: String, enabled: Bool) -> String? {
        guard enabled else { return nil }
        let id = codecID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch id {
        case "A_ALAC", "A_AAC": return "m4a"
        case "V_MPEG4/ISO/AVC", "V_MPEGH/ISO/HEVC": return "mp4"
        default: return id.hasPrefix("A_AAC/") && id.count > 6 ? "m4a" : nil
        }
    }

    enum Failure: LocalizedError {
        case invalid(String)
        case writerFailed

        var errorDescription: String? {
            switch self {
            case .invalid(let detail): "Invalid or unsupported \(detail)."
            case .writerFailed: "AVFoundation could not complete the passthrough container."
            }
        }
    }

    @concurrent
    static func wrap(source: URL, timestamps: URL? = nil, defaultDuration: Int64? = nil, output: URL) async throws {
        try Task.checkCancellation()
        guard !FileManager.default.fileExists(atPath: output.path) else { throw CocoaError(.fileWriteFileExists) }
        do {
            switch source.pathExtension {
            case "caf":
                try await wrapALAC(source, output: output)
            case "aac":
                try await wrapAAC(source, output: output)
            case "h264", "h265":
                try await wrapVideo(source, timestamps: timestamps, defaultDuration: defaultDuration, output: output)
            default:
                throw Failure.invalid("raw stream type")
            }
            try Task.checkCancellation()
        } catch {
            try? FileManager.default.removeItem(at: output)
            try Task.checkCancellation()
            throw error
        }
    }

    /// Hands samples to the writer from a `BlockingWork` thread, waiting there while the writer is busy.
    /// The async `SampleBufferReceiver.append` never resumes if the writer stops asking for data.
    private struct Sink {
        let writer: AVAssetWriter
        let receiver: AVAssetWriterInput.SampleBufferReceiver
        let monitor: BlockingWork.Monitor

        func append(_ sample: CMReadySampleBuffer<CMSampleBuffer.DynamicContent>) throws {
            try monitor.checkCancellation()
            // The worker is one long GCD block, so its own pool would keep the whole stream in memory.
            while try !autoreleasepool(invoking: { try receiver.appendImmediately(sample) }) {
                guard writer.status == .writing else { throw writer.error ?? Failure.writerFailed }
                try monitor.checkCancellation()
                usleep(1000)
            }
            monitor.madeProgress()
        }
    }

    /// Blocks its thread until the container is complete, so call it only from `BlockingWork.run`.
    private static func write(
        _ url: URL, media: AVMediaType, format: CMFormatDescription, monitor: BlockingWork.Monitor,
        appendSamples: (Sink) throws -> Void
    ) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: media == .video ? .mp4 : .m4a)
        let input = AVAssetWriterInput(mediaType: media, outputSettings: nil, sourceFormatHint: format)
        // Avoid rounding the edit list to the default 600 ticks/second, which can trim audio.
        if media == .video {
            writer.movieTimeScale = timeScale
            input.mediaTimeScale = timeScale
        } else {
            guard let rate = format.audioStreamBasicDescription?.mSampleRate,
                  let ticks = Int32(exactly: rate), ticks > 0 else { throw Failure.invalid("audio sample rate") }
            writer.movieTimeScale = ticks
        }
        guard writer.canAdd(input) else { throw Failure.writerFailed }
        let receiver = writer.inputReceiver(for: input)
        try writer.start()
        writer.startSession(atSourceTime: .zero)
        do {
            try appendSamples(Sink(writer: writer, receiver: receiver, monitor: monitor))
            try monitor.checkCancellation()
            receiver.finish()
            let finished = DispatchSemaphore(value: 0)
            writer.finishWriting { finished.signal() }
            while finished.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
                try monitor.checkCancellation()
            }
            guard writer.status == .completed else { throw writer.error ?? Failure.writerFailed }
        } catch {
            if writer.status == .writing { writer.cancelWriting() }
            throw error
        }
    }

    /// Passthrough can finish even when the sample description is unusable on playback.
    private static func verify(_ url: URL, media: AVMediaType, subtype: CMFormatDescription.MediaSubType) async throws {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: media).first,
              try await track.load(.formatDescriptions).first?.mediaSubType == subtype,
              try await asset.load(.duration).seconds > 0 else { throw Failure.writerFailed }
    }

    private static func wrapALAC(_ source: URL, output: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first,
              let format = try await track.load(.formatDescriptions).first,
              format.mediaSubType.rawValue == kAudioFormatAppleLossless else {
            throw Failure.invalid("ALAC audio in CAF")
        }
        try await BlockingWork.run { monitor in
            let reader = try AVAssetReader(asset: asset)
            let packets = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
            guard reader.canAdd(packets) else { throw Failure.invalid("CAF track") }
            reader.add(packets)
            try reader.start()
            defer { if reader.status == .reading { reader.cancelReading() } }
            try write(output, media: .audio, format: format, monitor: monitor) { sink in
                var hasAudio = false
                while let next = autoreleasepool(invoking: { packets.copyNextSampleBuffer() }) {
                    // The reader copies its data out and keeps no reference to the buffer.
                    nonisolated(unsafe) let buffer = next
                    let sample = CMReadySampleBuffer(unsafeBuffer: buffer)
                    try sink.append(sample)
                    if case .dataBuffer = sample.content { hasAudio = true }
                }
                guard reader.status == .completed, hasAudio else { throw reader.error ?? Failure.invalid("ALAC packets") }
            }
        }
        try await verify(output, media: .audio, subtype: format.mediaSubType)
    }

    // MARK: - AAC

    struct ADTSHeader: Equatable {
        let mpeg2: Bool
        let objectType: Int
        let frequencyIndex: Int
        let sampleRate: Int32
        let channelConfiguration: Int
        let headerLength: Int
        let frameLength: Int

        init(_ data: Data) throws {
            let rates: [Int32] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
            let b = Array(data.prefix(7))
            guard b.count == 7, b[0] == 0xff, b[1] & 0xf6 == 0xf0 else { throw Failure.invalid("ADTS sync word or layer") }
            mpeg2 = b[1] & 8 != 0
            headerLength = b[1] & 1 == 1 ? 7 : 9
            objectType = Int(b[2] >> 6) + 1
            frequencyIndex = Int(b[2] >> 2 & 15)
            channelConfiguration = Int(b[2] & 1) * 4 + Int(b[3] >> 6)
            frameLength = Int(b[3] & 3) * 2048 + Int(b[4]) * 8 + Int(b[5] >> 5)
            guard rates.indices.contains(frequencyIndex), channelConfiguration > 0,
                  !(mpeg2 && objectType == 4), b[6] & 3 == 0, frameLength > headerLength,
                  data.count >= headerLength else { throw Failure.invalid("ADTS frame header") }
            sampleRate = rates[frequencyIndex]
        }

        var audioSpecificConfig: Data {
            Data([UInt8(objectType << 3 | frequencyIndex >> 1),
                  UInt8((frequencyIndex & 1) << 7 | channelConfiguration << 3)])
        }

        func formatDescription() throws -> CMAudioFormatDescription {
            var asbd = AudioStreamBasicDescription()
            asbd.mSampleRate = Double(sampleRate)
            asbd.mFormatID = kAudioFormatMPEG4AAC
            asbd.mChannelsPerFrame = channelConfiguration == 7 ? 8 : UInt32(channelConfiguration)
            asbd.mFramesPerPacket = 1024
            // Apple's AAC cookie is an MPEG-4 ES_Descriptor containing DecoderSpecificInfo (ASC).
            func descriptor(_ tag: UInt8, _ body: Data) -> Data {
                Data([tag, 0x80, 0x80, 0x80, UInt8(body.count)]) + body
            }
            let decoder = Data([0x40, 0x15, 0, 0x20, 0] + Array(repeating: 0, count: 8))
            let config = descriptor(4, decoder + descriptor(5, audioSpecificConfig))
            let cookie = descriptor(3, Data([0, 0, 0]) + config + descriptor(6, Data([2])))
            return try CMAudioFormatDescription(audioStreamBasicDescription: asbd, magicCookie: cookie)
        }
    }

    private static func wrapAAC(_ source: URL, output: URL) async throws {
        try await BlockingWork.run { monitor in
            let file = try FileHandle(forReadingFrom: source)
            defer { try? file.close() }
            var pending = try file.read(upToCount: 65536) ?? Data()
            let first = try ADTSHeader(pending)
            let format = try first.formatDescription()
            try write(output, media: .audio, format: format, monitor: monitor) { sink in
                var position: Int64 = 0
                var eof = false
                while true {
                    if !eof && pending.count < 8192 {
                        if let chunk = try autoreleasepool(invoking: { try file.read(upToCount: 65536) }) {
                            pending = Data(pending) + chunk
                        } else {
                            eof = true
                        }
                    }
                    if pending.isEmpty { break }
                    let header = try ADTSHeader(pending)
                    guard header.audioSpecificConfig == first.audioSpecificConfig, pending.count >= header.frameLength else {
                        throw Failure.invalid("truncated AAC frame or changing configuration")
                    }
                    let payload = pending.prefix(header.frameLength).dropFirst(header.headerLength)
                    let packet = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0,
                                                             mDataByteSize: UInt32(payload.count))
                    let sample = CMReadySampleBuffer(
                        compressedAudioDataBuffer: CMReadOnlyDataBlockBuffer(Data(payload)),
                        formatDescription: format, presentationTimeStamp: CMTime(value: position, timescale: first.sampleRate),
                        packetDescriptions: [packet]
                    )
                    try sink.append(.init(sample))
                    position += 1024
                    pending.removeFirst(header.frameLength)
                }
            }
        }
        try await verify(output, media: .audio, subtype: .init(rawValue: kAudioFormatMPEG4AAC))
    }

    // MARK: - Video timing

    static let timeScale: Int32 = 1_000_000

    static func parseTimestamps(_ text: String) throws -> [CMTime] {
        var lines = text.split(whereSeparator: \.isNewline).makeIterator()
        guard let header = lines.next()?.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{feff}"))),
              ["# timestamp format v2", "# timecode format v2"].contains(header.lowercased()) else {
            throw Failure.invalid("timestamps_v2 header")
        }
        var times: [CMTime] = []
        while let line = lines.next() {
            let value = line.trimmingCharacters(in: .whitespaces)
            if value.isEmpty || value.first == "#" { continue }
            guard let ms = Double(value), ms.isFinite, abs(ms) < 1e12 else { throw Failure.invalid("video timestamp") }
            times.append(CMTime(value: Int64((ms * 1000).rounded()), timescale: timeScale))
        }
        guard !times.isEmpty else { throw Failure.invalid("empty timestamps_v2") }
        return times
    }
}

// MARK: - Annex B to AVCC / HVCC

extension StreamContainerWrapper {
    struct AccessUnit {
        var bytes = Data()
        var isSync = false
        var firstSlice = Data()
        var hasSlice: Bool { !firstSlice.isEmpty }
    }

    /// Retain one unfinished NAL and picture between reads, including start codes split across chunks.
    struct AnnexB {
        let hevc: Bool
        private var pending = Data()
        private var started = false
        private var current = AccessUnit()
        private var sets: [Int: Data] = [:]
        private static let startCode = Data([0, 0, 1])
        private static let sizeLimit = 64 * 1024 * 1024

        init(hevc: Bool) { self.hevc = hevc }

        var parameterSets: [Data] {
            (hevc ? [32, 33, 34] : [7, 8]).compactMap { sets[$0] }
        }

        func formatDescription() throws -> CMVideoFormatDescription {
            guard sets.count == (hevc ? 3 : 2) else { throw Failure.invalid("video parameter sets") }
            // CoreMedia's Swift initializers call CMVideoFormatDescriptionCreateFrom{H264,HEVC}ParameterSets.
            return try hevc ? CMVideoFormatDescription(hevcParameterSets: parameterSets)
                            : CMVideoFormatDescription(h264ParameterSets: parameterSets)
        }

        mutating func consume(_ chunk: Data, final: Bool = false) throws -> [AccessUnit] {
            var units: [AccessUnit] = []
            var search = max(pending.startIndex, pending.endIndex - 2)
            pending.append(chunk)
            while let delimiter = pending.range(of: Self.startCode, in: search..<pending.endIndex) {
                let nal = pending[..<delimiter.lowerBound]
                if started {
                    try append(nal, to: &units)
                } else {
                    guard nal.allSatisfy({ $0 == 0 }) else { throw Failure.invalid("Annex B start code") }
                    started = true
                }
                pending = pending[delimiter.upperBound...]
                search = pending.startIndex
            }
            if pending.startIndex != 0 { pending = Data(pending) }
            guard pending.count <= Self.sizeLimit else { throw Failure.invalid("oversized NAL unit") }
            if final {
                guard started else { throw Failure.invalid("empty Annex B stream") }
                try append(pending, to: &units)
                if current.hasSlice { units.append(current) }
            }
            return units
        }

        private mutating func append(_ data: Data, to units: inout [AccessUnit]) throws {
            var nal = data
            while nal.last == 0 { nal.removeLast() }
            let header = hevc ? 2 : 1
            guard nal.count >= header, let first = nal.first, first & 0x80 == 0 else {
                throw Failure.invalid("NAL header")
            }
            let type = Int(hevc ? (first >> 1) & 63 : first & 31)
            let isSet = hevc ? (32...34).contains(type) : (7...8).contains(type)
            let slice = hevc ? type <= 31 : (1...5).contains(type)
            let prefix = hevc ? (type == 35 || type == 39) : (type == 9 || type == 6)
            if hevc && nal[nal.startIndex + 1] & 7 == 0 { throw Failure.invalid("HEVC temporal ID") }
            if slice && nal.count <= header { throw Failure.invalid("empty video slice") }
            // H.264 first_mb_in_slice is unsigned Exp-Golomb (zero starts with 1).
            // HEVC starts with first_slice_segment_in_pic_flag.
            let startsPicture = slice && nal[nal.startIndex + header] & 0x80 != 0
            if current.hasSlice && (isSet || prefix || startsPicture) {
                units.append(current)
                current = AccessUnit()
            }
            if isSet {
                guard nal.count <= 65535, sets[type] == nil || sets[type] == nal else {
                    throw Failure.invalid("changing or oversized video parameter set")
                }
                sets[type] = Data(nal)
                return
            }
            if slice {
                if !current.hasSlice { current.firstSlice = Data(nal.prefix(128)) }
                current.isSync = current.isSync || (hevc ? (16...21).contains(type) : type == 5)
            }
            guard current.bytes.count + nal.count <= Self.sizeLimit else { throw Failure.invalid("oversized picture") }
            withUnsafeBytes(of: UInt32(nal.count).bigEndian) { current.bytes.append(contentsOf: $0) }
            current.bytes.append(nal)
        }
    }

    struct Timeline {
        private let displaySlots: [Int]
        private let decode: [Int64]
        private let lead: Int64
        private let fallbackTicks: Double
        var needsPictureOrder: Bool { displaySlots.isEmpty }

        init(times: [CMTime], defaultDuration: Int64?) {
            // v2 usually supplies presentation order (and a final end timestamp). If timestamps
            // are already in decode order, keep their association and only sort the DTS clock.
            let ordered = zip(times, times.dropFirst()).allSatisfy { $0 <= $1 }
            let indices = ordered ? [] : times.indices.sorted { times[$0] < times[$1] }
            let origin = times.first.map { $0.value } ?? 0
            let start = indices.first.map { times[$0].value } ?? origin
            var slots = Array(repeating: 0, count: indices.count)
            var ticks: [Int64] = []
            ticks.reserveCapacity(times.count)
            for i in times.indices {
                let source = ordered ? i : indices[i]
                if !ordered { slots[source] = i }
                ticks.append(max(times[source].value - start, (ticks.last ?? -1) + 1))
            }
            displaySlots = slots
            decode = ticks
            lead = slots.indices.reduce(0) { max($0, ticks[$1] - ticks[slots[$1]]) }
            if let defaultDuration, (1000...1_000_000_000_000).contains(defaultDuration) {
                fallbackTicks = Double(defaultDuration) / 1000
            } else {
                fallbackTicks = Double(timeScale) * 1001 / 24000
            }
        }

        private func tick(_ index: Int) -> Int64 {
            if decode.indices.contains(index) { return decode[index] }
            let frames = index < 0 ? index : index - max(decode.count - 1, 0)
            let offset = Int64((Double(frames) * fallbackTicks).rounded())
            return index < 0 ? offset : (decode.last ?? 0) + offset
        }

        func timing(at index: Int, displayIndex: Int? = nil) -> CMSampleTimingInfo {
            func time(_ value: Int64) -> CMTime { CMTime(value: value, timescale: timeScale) }
            let position = displayIndex ?? (index < displaySlots.count ? displaySlots[index] : index)
            let pts = tick(position)
            // Start decoding early enough for future references. Keep the session anchored at PTS zero.
            let dts = displayIndex == nil ? tick(index) - lead : tick(index - PictureQueue.depth)
            return CMSampleTimingInfo(duration: time(tick(position + 1) - tick(position)),
                                      presentationTimeStamp: time(pts), decodeTimeStamp: time(dts))
        }
    }

    private static func wrapVideo(_ source: URL, timestamps: URL?, defaultDuration: Int64?, output: URL) async throws {
        let subtype = try await BlockingWork.run { monitor in
            let times = try timestamps.map { try parseTimestamps(String(contentsOf: $0, encoding: .utf8)) } ?? []
            let file = try FileHandle(forReadingFrom: source)
            defer { try? file.close() }
            var parser = AnnexB(hevc: source.pathExtension == "h265")
            var eof = false
            func readUnits() throws -> [AccessUnit] {
                try monitor.checkCancellation()
                let chunk = try autoreleasepool { try file.read(upToCount: 1 << 20) } ?? Data()
                eof = chunk.isEmpty
                monitor.madeProgress()
                return try parser.consume(chunk, final: eof)
            }
            var units: [AccessUnit] = []
            while units.isEmpty && !eof { units = try readUnits() }
            guard !units.isEmpty else { throw Failure.invalid("video without slices") }
            let format = try parser.formatDescription()
            let timeline = Timeline(times: times, defaultDuration: defaultDuration)
            var queue = try PictureQueue(hevc: parser.hevc, sets: parser.parameterSets, reorder: timeline.needsPictureOrder)
            try write(output, media: .video, format: format, monitor: monitor) { sink in
                var index = 0
                while true {
                    for (unit, position) in try queue.process(units, final: eof) {
                        var attributes = CMSampleBuffer.SampleAttachments()
                        attributes.isNotSync = !unit.isSync
                        let sample = CMReadySampleBuffer(
                            dataBuffer: CMReadOnlyDataBlockBuffer(unit.bytes), formatDescription: format,
                            sampleProperties: [.init(size: unit.bytes.count, timing: timeline.timing(at: index, displayIndex: position),
                                                     attachments: attributes)]
                        )
                        try sink.append(.init(sample))
                        index += 1
                    }
                    if eof { break }
                    units = try readUnits()
                }
            }
            return format.mediaSubType
        }
        try await verify(output, media: .video, subtype: subtype)
    }
}

// MARK: - Picture order for presentation-sorted mkvextract timestamps

extension StreamContainerWrapper {
    /// Read just the RBSP fields needed to locate pic_order_cnt_lsb, skipping emulation prevention bytes.
    private struct Bits {
        var bytes: [UInt8] = []
        var offset = 0

        init(_ data: Data, header: Int) {
            var zeros = 0
            for byte in data.dropFirst(header) {
                if zeros == 2 && byte == 3 { zeros = 0; continue }
                bytes.append(byte)
                zeros = byte == 0 ? zeros + 1 : 0
            }
        }

        mutating func read(_ count: Int = 1) throws -> Int {
            guard count <= 32, offset + count <= bytes.count * 8 else { throw Failure.invalid("video bit field") }
            var value = 0
            for _ in 0..<count {
                value = value * 2 + Int((bytes[offset / 8] >> (7 - offset % 8)) & 1)
                offset += 1
            }
            return value
        }

        mutating func ue() throws -> Int {
            var zeros = 0
            while try read() == 0 {
                zeros += 1
                if zeros > 30 { throw Failure.invalid("Exp-Golomb code") }
            }
            return try (1 << zeros) - 1 + read(zeros)
        }

        mutating func signed() throws -> Int {
            let code = try ue()
            return code.isMultiple(of: 2) ? -code / 2 : (code + 1) / 2
        }
    }

    /// H.264 pic_order_cnt_type 1 derives POC from frame_num and the SPS reference cycle.
    private struct ReferenceCycle {
        let fixedDelta: Bool
        let nonReferenceOffset: Int
        let bottomOffset: Int
        let hasBottomDelta: Bool
        var offsets = [0]
        var previousFrame = 0
        var frameBase = 0

        init(sps: inout Bits, pps: Data) throws {
            fixedDelta = try sps.read() == 1
            nonReferenceOffset = try sps.signed()
            bottomOffset = try sps.signed()
            let count = try sps.ue()
            guard count <= 255 else { throw Failure.invalid("H.264 reference cycle") }
            for index in 0..<count {
                offsets.append(try offsets[index] + sps.signed())
            }
            var bits = Bits(pps, header: 1)
            _ = try bits.ue()
            _ = try bits.ue()
            bits.offset += 1
            hasBottomDelta = try bits.read() == 1
        }

        mutating func number(
            frame: Int, width: Int, idr: Bool, reference: Bool, bottomField: Bool?, bits: inout Bits
        ) throws -> Int {
            if idr { frameBase = 0 }
            else if previousFrame > frame { frameBase += 1 << width }
            previousFrame = frame
            let absolute = max(0, frameBase + frame - (reference ? 0 : 1))
            let count = offsets.count - 1
            var expected = reference ? 0 : nonReferenceOffset
            if count > 0 {
                let (cycles, overflow) = (absolute / count).multipliedReportingOverflow(by: offsets[count])
                guard !overflow, (-Int.max / 2...Int.max / 2).contains(cycles) else {
                    throw Failure.invalid("H.264 picture order")
                }
                expected += cycles + offsets[absolute % count]
            }
            let top = try fixedDelta ? expected : expected + bits.signed()
            if let bottomField { return bottomField ? top + bottomOffset : top }
            let delta = try !fixedDelta && hasBottomDelta ? bits.signed() : 0
            return min(top, top + bottomOffset + delta)
        }
    }

    struct PictureOrder {
        private let hevc: Bool
        private var cycle: ReferenceCycle?
        var needsReordering: Bool { pocBits > 0 || cycle != nil }
        private var pocBits = 0
        private var frameBits = 0
        private var separatePlanes = false
        private var fields = false
        private var outputFlag = false
        private var extraBits = 0
        private var previous = 0

        init(hevc: Bool, sets: [Data]) throws {
            self.hevc = hevc
            guard sets.count == (hevc ? 3 : 2) else { throw Failure.invalid("video parameter sets") }
            var sps = Bits(sets[hevc ? 1 : 0], header: hevc ? 2 : 1)
            if hevc {
                // profile_tier_level: general profile and level, then optional sublayer profiles.
                _ = try sps.read(4)
                let layers = try sps.read(3)
                sps.offset += 1 + 96
                var skip = 0
                for _ in 0..<layers {
                    skip += try sps.read() * 88 + sps.read() * 8
                }
                sps.offset += skip + (layers == 0 ? 0 : 2 * (8 - layers))
                _ = try sps.ue()
                if try sps.ue() == 3 { separatePlanes = try sps.read() == 1 }
                _ = try sps.ue()
                _ = try sps.ue()
                if try sps.read() == 1 { for _ in 0..<4 { _ = try sps.ue() } }
                _ = try sps.ue()
                _ = try sps.ue()
                pocBits = try sps.ue() + 4
                var pps = Bits(sets[2], header: 2)
                _ = try pps.ue()
                _ = try pps.ue()
                pps.offset += 1
                outputFlag = try pps.read() == 1
                extraBits = try pps.read(3)
            } else {
                let profile = try sps.read(8)
                sps.offset += 16
                _ = try sps.ue()
                if [100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135].contains(profile) {
                    let chroma = try sps.ue()
                    if chroma == 3 { separatePlanes = try sps.read() == 1 }
                    _ = try sps.ue()
                    _ = try sps.ue()
                    sps.offset += 1
                    if try sps.read() == 1 {
                        for i in 0..<(chroma == 3 ? 12 : 8) where try sps.read() == 1 {
                            var scale = 8
                            for _ in 0..<(i < 6 ? 16 : 64) {
                                scale = try (scale + sps.signed()) & 255
                                if scale == 0 { break }
                            }
                        }
                    }
                }
                frameBits = try sps.ue() + 4
                switch try sps.ue() {
                case 0: pocBits = try sps.ue() + 4
                case 1: cycle = try ReferenceCycle(sps: &sps, pps: sets[1])
                case 2: return // Decode order is presentation order.
                default: throw Failure.invalid("H.264 picture order type")
                }
                _ = try sps.ue()
                sps.offset += 1
                _ = try sps.ue()
                _ = try sps.ue()
                fields = try sps.read() == 0
            }
            guard pocBits <= 16, frameBits <= 16 else { throw Failure.invalid("picture order width") }
        }

        mutating func number(_ slice: Data) throws -> Int {
            guard slice.count > (hevc ? 2 : 1), needsReordering else { throw Failure.invalid("video slice") }
            var bits = Bits(slice, header: hevc ? 2 : 1)
            let type = hevc ? Int(slice[0] >> 1 & 63) : Int(slice[0] & 31)
            let reference: Bool
            if hevc {
                if type == 19 || type == 20 { previous = 0; return 0 }
                bits.offset += (16...23).contains(type) ? 2 : 1
                _ = try bits.ue()
                bits.offset += extraBits
                _ = try bits.ue()
                if outputFlag { bits.offset += 1 }
                if separatePlanes { bits.offset += 2 }
                reference = slice[1] & 7 == 1 && !(6...9).contains(type) && !(type <= 5 && type.isMultiple(of: 2))
            } else {
                _ = try bits.ue()
                _ = try bits.ue()
                _ = try bits.ue()
                if separatePlanes { bits.offset += 2 }
                let frame = try bits.read(frameBits)
                var bottomField: Bool?
                if fields, try bits.read() == 1 { bottomField = try bits.read() == 1 }
                if type == 5 { previous = 0; _ = try bits.ue() }
                reference = slice[0] & 0x60 != 0
                if let poc = try cycle?.number(frame: frame, width: frameBits, idr: type == 5,
                                               reference: reference, bottomField: bottomField, bits: &bits) {
                    return poc
                }
            }
            let lsb = try bits.read(pocBits)
            let modulus = 1 << pocBits
            let low = previous & (modulus - 1)
            var value = previous - low + lsb
            if low - lsb >= modulus / 2 { value += modulus }
            if lsb - low > modulus / 2 { value -= modulus }
            if reference { previous = value }
            return value
        }
    }

    /// Assign the next presentation slot to the lowest POC within the codecs' 16-picture reorder
    /// window. Emit only in original decode order. A CRA may be followed by leading pictures.
    private struct PictureQueue {
        static let depth = 16
        var order: PictureOrder?
        private var pending: [(unit: AccessUnit, poc: Int, position: Int?)] = []
        private var next = 0

        init(hevc: Bool, sets: [Data], reorder: Bool) throws {
            if reorder {
                let parsed = try PictureOrder(hevc: hevc, sets: sets)
                if parsed.needsReordering { order = parsed }
            }
        }

        mutating func process(_ units: [AccessUnit], final: Bool) throws -> [(AccessUnit, Int?)] {
            guard var order else { return units.map { ($0, nil) } }
            var ready: [(AccessUnit, Int?)] = []
            for unit in units {
                if unit.isSync { drain(into: &ready, all: true) }
                pending.append((unit, try order.number(unit.firstSlice), nil))
                drain(into: &ready, all: false)
                guard pending.count <= 2 * Self.depth,
                      pending.reduce(0, { $0 + $1.unit.bytes.count }) <= 256 * 1024 * 1024 else {
                    throw Failure.invalid("excessive video reorder window")
                }
            }
            if final { drain(into: &ready, all: true) }
            self.order = order
            return ready
        }

        private mutating func drain(into ready: inout [(AccessUnit, Int?)], all: Bool) {
            while true {
                let waiting = pending.indices.filter { pending[$0].position == nil }
                guard all || waiting.count > Self.depth,
                      let i = waiting.min(by: { pending[$0].poc < pending[$1].poc }) else { return }
                pending[i].position = next
                next += 1
                while let first = pending.first, let position = first.position {
                    ready.append((first.unit, position))
                    pending.removeFirst()
                }
            }
        }
    }
}
