import AVFoundation
import CoreMedia
import Foundation
@testable import ReInviskaCore
import Testing

@Suite(.timeLimit(.minutes(1)))
struct StreamContainerWrapperTests {
    typealias Wrapper = StreamContainerWrapper

    @Test(arguments: ["A_AAC", "A_AAC/MPEG4/LC", "A_AAC/MPEG2/LC/SBR", "A_ALAC",
                      "V_MPEG4/ISO/AVC", "V_MPEGH/ISO/HEVC", "A_FLAC", "A_OPUS", "A_TRUEHD",
                      "A_DTS", "V_AV1", "V_VP9", "S_HDMV/PGS", "S_TEXT/ASS", "A_AAC/", "A_AACX"])
    func mapping(_ id: String) {
        #expect(Wrapper.targetExtension(forCodecID: id, enabled: false) == nil)
        let audio = ["A_AAC", "A_AAC/MPEG4/LC", "A_AAC/MPEG2/LC/SBR", "A_ALAC"]
        let video = ["V_MPEG4/ISO/AVC", "V_MPEGH/ISO/HEVC"]
        let expected = audio.contains(id) ? "m4a" : video.contains(id) ? "mp4" : nil
        #expect(Wrapper.targetExtension(forCodecID: id, enabled: true) == expected)
    }

    @Test func fractionalFallbackDoesNotAccumulateRoundingError() {
        let timeline = Wrapper.Timeline(times: [], defaultDuration: nil)
        #expect(timeline.timing(at: 24).presentationTimeStamp.value == 1_001_000)
        #expect(timeline.timing(at: 0).duration.value == 41_708)
    }

    @Test func reorderedTimestamps() throws {
        let times = try Wrapper.parseTimestamps("\u{feff}# timestamp format v2\r\n0\r\n83.417\r\n41.70833\r\n")
        #expect(times.map(\.value) == [0, 83417, 41708])
        let timeline = Wrapper.Timeline(times: times, defaultDuration: 50_000_000)
        let frames = (0...4).map { timeline.timing(at: $0) }
        #expect(frames.map(\.presentationTimeStamp.value) == [0, 83417, 41708, 133417, 183417])
        #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.decodeTimeStamp < $1.decodeTimeStamp })
        #expect(frames.allSatisfy { $0.decodeTimeStamp <= $0.presentationTimeStamp })
    }

    @Test(arguments: ["", "12.5", "# timestamp format v1\n12", "# timestamp format v2\n",
                      "# timestamp format v2\n0\nbroken", "# timestamp format v2\nnan", "# timestamp format v2\n1e300"])
    func rejectsBadTimes(_ text: String) {
        #expect(throws: Wrapper.Failure.self) { try Wrapper.parseTimestamps(text) }
    }

    // One AAC-LC stereo silence packet, 48 kHz, 13 bytes including the ADTS header.
    static let aac = Data([0xff, 0xf1, 0x4c, 0x80, 1, 0xbf, 0xfc, 0x21, 0x10, 4, 0x60, 0x8c, 0x1c])

    @Test func adts() throws {
        let stereo = try Wrapper.ADTSHeader(Self.aac)
        #expect(!stereo.mpeg2 && stereo.objectType == 2)
        #expect(stereo.sampleRate == 48000 && stereo.channelConfiguration == 2)
        #expect(stereo.frameLength == 13 && stereo.headerLength == 7)
        #expect(stereo.audioSpecificConfig == Data([0x11, 0x90]))
        let crc = try Wrapper.ADTSHeader(Data([0xff, 0xf8, 0x50, 0x40, 1, 0xff, 0xfc, 0, 0]))
        #expect(crc.mpeg2 && crc.sampleRate == 44100 && crc.channelConfiguration == 1)
        #expect(crc.headerLength == 9 && crc.frameLength == 15)
        #expect(throws: Wrapper.Failure.self) { try Wrapper.ADTSHeader(Data(repeating: 0, count: 7)) }
        #expect(throws: Wrapper.Failure.self) { try Wrapper.ADTSHeader(Self.aac.prefix(6)) }
    }

    @Test(arguments: [false, true])
    func annexB(_ hevc: Bool) throws {
        let sets: [[UInt8]] = hevc ? [[64, 1], [66, 1], [68, 1]] : [[0x67, 1], [0x68, 2]]
        let key: [UInt8] = hevc ? [38, 1, 0x80] : [0x65, 0x80]
        let extra: [UInt8] = hevc ? [38, 1, 0x40] : [0x65, 0x40]
        let delta: [UInt8] = hevc ? [2, 1, 0x80] : [0x41, 0x80]
        var parser = Wrapper.AnnexB(hevc: hevc)
        var data = Data()
        for nal in sets + [key, extra] { data += Data([0, 0, 0, 1] + nal) }
        data += Data([0, 0, 1] + delta)
        var frames: [Wrapper.AccessUnit] = []
        for byte in data { frames += try parser.consume(Data([byte])) }
        frames += try parser.consume(Data(), final: true)
        #expect(parser.parameterSets == sets.map { Data($0) })
        #expect(frames.map(\.isSync) == [true, false])
        func sized(_ nal: [UInt8]) -> Data { Data([0, 0, 0, UInt8(nal.count)] + nal) }
        #expect(frames.map(\.bytes) == [sized(key) + sized(extra), sized(delta)])
    }

    @Test func avcReferenceCycle() throws {
        // Main profile SPS with POC type 1, +4 per reference and −2 for a non-reference B picture.
        let sets = [Data([0x67, 77, 0, 30, 212, 180, 33, 132, 8, 200]), Data([0x68, 200])]
        var order = try Wrapper.PictureOrder(hevc: false, sets: sets)
        let slices = [Data([0x65, 184, 96]), Data([0x41, 227]), Data([0x01, 169, 64]), Data([0x41, 229])]
        let numbers = try slices.map { try order.number($0) }
        #expect(numbers == [0, 4, 2, 8])
    }

    @Test(arguments: 16...21) func hevcIRAP(_ type: Int) throws {
        var parser = Wrapper.AnnexB(hevc: true)
        let frames = try parser.consume(Data([0, 0, 1, UInt8(type * 2), 1, 128]), final: true)
        #expect(frames.first?.isSync == true)
    }

    private func workspace() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        return dir
    }

    static func makeALAC(_ url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2, AVEncoderBitDepthHintKey: 16
        ])
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192))
        buffer.frameLength = 8192
        let channels = try #require(buffer.floatChannelData)
        for channel in 0..<2 { channels[channel].update(repeating: 0, count: 8192) }
        try file.write(from: buffer)
        file.close()
    }

    /// Reads a whole track on a private thread. `AVAssetReaderOutput.Provider.next()` would block a cooperative one.
    private static func read<Value: Sendable>(
        _ url: URL, _ media: AVMediaType, settings: [String: any Sendable]? = nil,
        _ transform: @escaping @Sendable (CMSampleBuffer) -> Value?
    ) async throws -> [Value] {
        let asset = AVURLAsset(url: url)
        let track = try #require(try await asset.loadTracks(withMediaType: media).first)
        return try await BlockingWork.run { monitor in
            let reader = try AVAssetReader(asset: asset)
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            reader.add(output)
            try reader.start()
            var values: [Value] = []
            while let sample = output.copyNextSampleBuffer() {
                try monitor.checkCancellation()
                if let value = transform(sample) { values.append(value) }
            }
            guard reader.status == .completed else { throw reader.error ?? CocoaError(.fileReadUnknown) }
            return values
        }
    }

    private static func decodedAudioFrames(_ url: URL) async throws -> Int {
        try await read(url, .audio, settings: [AVFormatIDKey: kAudioFormatLinearPCM]) { $0.numSamples }.reduce(0, +)
    }

    @Test(arguments: ["caf", "aac"])
    func playableAudio(_ ext: String) async throws {
        let dir = try workspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("raw.\(ext)")
        let output = dir.appendingPathComponent("audio.m4a")
        if ext == "caf" { try await BlockingWork.run { _ in try Self.makeALAC(source) } }
        else { try (Self.aac + Self.aac + Self.aac).write(to: source) }
        try await Wrapper.wrap(source: source, output: output)
        let asset = AVURLAsset(url: output)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let track = try #require(tracks.first)
        let formats = try await track.load(.formatDescriptions)
        #expect(formats.first?.mediaSubType.rawValue == (ext == "caf" ? kAudioFormatAppleLossless : kAudioFormatMPEG4AAC))
        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 0)
        #expect(try await Self.decodedAudioFrames(output) == (ext == "caf" ? 8192 : 3072))
    }

    /// One blocking reader per core used to freeze the process, which hung the 3-core CI runner.
    @Test func moreWrapsThanCoresFinish() async throws {
        let dir = try workspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("raw.caf")
        try await BlockingWork.run { _ in try Self.makeALAC(source) }
        try await withThrowingTaskGroup(of: Int.self) { group in
            for index in 0..<ProcessInfo.processInfo.activeProcessorCount + 2 {
                group.addTask {
                    let output = dir.appendingPathComponent("\(index).m4a")
                    try await Wrapper.wrap(source: source, output: output)
                    return try await Self.decodedAudioFrames(output)
                }
            }
            for try await frames in group { #expect(frames == 8192) }
        }
    }

    @Test func cancellationLeavesNoOutput() async throws {
        let dir = try workspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("raw.aac")
        let output = dir.appendingPathComponent("cancelled.m4a")
        var audio = Data()
        for _ in 0..<10000 { audio += Self.aac }
        try audio.write(to: source)
        let work = Task { try await Wrapper.wrap(source: source, output: output) }
        defer { work.cancel() }
        // Cancel after AVAssetWriter has opened its staged file.
        for _ in 0..<1000 {
            if FileManager.default.fileExists(atPath: output.path) { break }
            try await Task.sleep(for: .milliseconds(1))
        }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    @Test func failedWriteRemovesPartialContainer() async throws {
        let dir = try workspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("raw.aac")
        let output = dir.appendingPathComponent("failed.m4a")
        try (Self.aac + Self.aac.prefix(9)).write(to: source)
        await #expect(throws: Wrapper.Failure.self) {
            try await Wrapper.wrap(source: source, output: output)
        }
        #expect(!FileManager.default.fileExists(atPath: output.path))
    }

    // Generated with AVAssetWriter from nine 128×128 gray frames, 25 fps. Decode order 0,4,2,1,3,8,6,5,7.
    static func video(hevc: Bool) throws -> Data {
        let avc = """
        AAAAASdkAAusVlDBHgh0AAAAASjuPLAAAAABBgUtR1ZK3FxMQz+U78URPNFDqAEAAAMAAQMAAAMAAQIAAhv/CwAAAwAAAwAASWYM
        A5E/AYAAAAABJbggH4AuS/yC5A7RhK/sfni016gAiUbJ8f5PfPgYAeVIR2e++IjUAScik7jUXFYBOnzWopEwE8tQI4RSSa1B0UEQ
        7l5VMFiYYiDLTSAAAAABIeEQX/73Px/Pn1hcipof7M+CgPs5tdOYOj+32dVgwCiNI6n8aubwAAAAASGogoS/SUsFXouvcT5+wWQA
        AAABAajBiv/y6Vt5N4VpvlGmKRNnkwIAAAABAajDiv/y6Vt5N4VpvlGmKRNnkwIAAAABIeMhoi///H6rUc2tNqPZza3lCHbSXtX3
        qN1hw02AC8wN3gVIfhAAAAABIakGhf/zEh92aaGmdhm7miFup9cp9OjBLEvBRMn0KUyD9TtiT0sRBrGb3Ckc5SPVxvD9h4nf3N2A
        2leQAAAAAQGpRYm/3EVjwrRkb9Fxudy5YAAAAAEBqUeJv2IeNgHrJyQk/5uw
        """
        let hevcData = """
        AAAAAUABDAH//wFgAAADALAAAAMAAAMAHhXAkAAAAAFCAQEBYAAAAwCwAAADAAADAB6gFCAgcI+IFe5FlRAAAAABRAHALLwUyQAA
        AAFOAQUyR1ZK3FxMQz+U78URPNFDqAEAAAMAAQMAAAMAAQIAAOEACwAAAwAAAwAASXoMA5E/AQ3/////gAAAAAEoAa8xC2Oa6IXo
        f/ClrbmJhr//51FP/Lel/hYdIzqReUG6u5m8FwL4Sa+2V80ER/uFbRCgAAAAAQIB0AQpL5CEpmjmDQdCGJ7P8dbwmqH1fYpyPDcg
        ukPPaLKAKDoCzyVgAAAAAQIB4AiSq+kIqoCTJp4AkDABMiAB88AAAAABAgHgBJ+j6YiqgJLBKgDG0AF+oAKMwAAAAAECAeAM1pvp
        iELMgJLBKgEQmthJScJ+G5gd+sgB/nSiUrEX4Sam9+pgA3p2wkpOE/36m9+xAAAAAQIB0AgpL8hVUnDkyTeCYMIRxB8Bgp0pZ81w
        mvCLZj/6JHEVSCeY6WvFSCI2HNccRS5kr/2yuIqkb7tBFeMsKleCQYhbAld/2yuIqkFUx0teMcAAAAABAgHgGJKr7IVEYQCp/hYn
        1g5xDGX5xVAV2Gvf5KoVHWreOfE/hHP0MXnm9fv52SMUD59JTn3hd+EoAuDwMSVQqOtMVc+J/yAAAAABAgHgFJ+j6YhK3ICOjy1/
        1W2m5eXVoGQ0IF1z8r2Yzh3drKmAcbQtmn3olBVEYwS94FwtXWuqbYSthdWl+QAAAAECAeAc1pvpiNfwksEqARCa2CTLq4sB/nSi
        A3chMwN6dsEneFyI
        """
        return try #require(Data(base64Encoded: hevc ? hevcData : avc, options: .ignoreUnknownCharacters))
    }

    @Test(arguments: [false, true])
    func playableVideo(_ hevc: Bool) async throws {
        let dir = try workspace()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent(hevc ? "raw.h265" : "raw.h264")
        let output = dir.appendingPathComponent("video.mp4")
        let times = dir.appendingPathComponent("times.txt")
        try Self.video(hevc: hevc).write(to: source)
        try "# timestamp format v2\n0\n160\n80\n40\n120\n320\n240\n200\n280".write(to: times, atomically: true, encoding: .utf8)
        try await Wrapper.wrap(source: source, timestamps: times, defaultDuration: 40_000_000, output: output)
        try await Self.checkVideo(output)
    }

    static func checkVideo(_ url: URL) async throws {
        let pts = try await read(url, .video) { sample in
            sample.dataBuffer.map { _ in Int((sample.presentationTimeStamp.seconds * 1000).rounded()) }
        }
        #expect(pts.map { $0 - (pts.first ?? 0) } == [0, 160, 80, 40, 120, 320, 240, 200, 280])
        let duration = try await AVURLAsset(url: url).load(.duration)
        #expect(abs(duration.seconds - 0.36) < 0.0001)
        let bgra = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        let displayed = try await read(url, .video, settings: bgra) { frame in
            frame.imageBuffer.map { _ in Int((frame.presentationTimeStamp.seconds * 1000).rounded()) }
        }
        #expect(displayed == Array(stride(from: 0, to: 360, by: 40)))
    }
}

@Suite(.timeLimit(.minutes(1)))
struct BlockingWorkTests {
    @Test func blockedCallsLeaveTheCooperativePoolFree() async throws {
        let gate = DispatchSemaphore(value: 0)
        let count = ProcessInfo.processInfo.activeProcessorCount + 2
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<count {
                group.addTask { try await BlockingWork.run { _ in gate.wait() } }
            }
            // Needs a cooperative thread while every call above is blocked.
            group.addTask { for _ in 0..<count { gate.signal() } }
            try await group.waitForAll()
        }
    }

    @Test func cancellationReturnsFromAStuckCall() async {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let (started, signal) = AsyncStream.makeStream(of: Void.self)
        let work = Task {
            try await BlockingWork.run(cancellationGrace: 0.01) { _ in
                signal.finish()
                gate.wait()
            }
        }
        for await _ in started {}
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
    }

    @Test func stalledCallFails() async {
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        await #expect(throws: BlockingWork.Failure.stalled) {
            try await BlockingWork.run(stallTimeout: 0.01) { _ in gate.wait() }
        }
    }

    @Test func progressPostponesTheStallDeadline() {
        let monitor = BlockingWork.Monitor()
        let first = monitor.stallDeadline(after: 60)
        usleep(1000)
        monitor.madeProgress()
        #expect(monitor.stallDeadline(after: 60) > first)
    }
}
