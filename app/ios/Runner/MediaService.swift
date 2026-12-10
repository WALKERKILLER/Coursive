import AVFoundation
import ImageIO
import UniformTypeIdentifiers

// AVFoundation may block inside a synchronous read. Poll the owning Go
// request independently so cancellation can also interrupt a blocked reader.
final class MediaCancellation {
    private let cancelled: () -> Bool
    init(_ cancelled: @escaping () -> Bool) { self.cancelled = cancelled }

    func check() throws {
        if cancelled() { throw NativeFailure.invalid("媒体操作已取消") }
    }

    func watch(_ cancel: @escaping () -> Void) throws -> DispatchSourceTimer {
        try check()
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now(), repeating: .milliseconds(100))
        timer.setEventHandler { [self] in
            if cancelled() { timer.cancel(); cancel() }
        }
        timer.resume()
        return timer
    }
}

enum MediaService {
    static func duration(_ asset: AVURLAsset, requireVideo: Bool, cancel: MediaCancellation? = nil) throws -> Double {
        let timer = try cancel?.watch { asset.cancelLoading() }
        defer { timer?.cancel() }
        let seconds = CMTimeGetSeconds(asset.duration)
        guard seconds.isFinite, seconds > 0,
              !requireVideo || !asset.tracks(withMediaType: .video).isEmpty else {
            throw NativeFailure.invalid("媒体时长无效或没有所需轨道")
        }
        return seconds
    }

    static func frame(_ asset: AVURLAsset, at second: Double, to url: URL, cancel: MediaCancellation? = nil) throws {
        let generator = AVAssetImageGenerator(asset: asset)
        let timer = try cancel?.watch { generator.cancelAllCGImageGeneration(); asset.cancelLoading() }
        defer { timer?.cancel() }
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 640, height: 640)
        generator.requestedTimeToleranceAfter = .zero
        let ready = DispatchSemaphore(value: 0)
        var generated: CGImage?
        var failure: Error?
        generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: CMTime(seconds: second, preferredTimescale: 600))]) { _, image, _, _, error in
            generated = image
            failure = error
            ready.signal()
        }
        while ready.wait(timeout: .now() + .milliseconds(100)) == .timedOut { try cancel?.check() }
        guard let image = generated else { throw failure ?? NativeFailure.invalid("帧图像读取失败") }
        try cancel?.check()
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw NativeFailure.invalid("无法创建帧图像")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw NativeFailure.invalid("帧图像生成失败") }
    }

    static func audio(_ asset: AVURLAsset, start: Double, end: Double, to url: URL, cancel: MediaCancellation? = nil) throws {
        let assetTimer = try cancel?.watch { asset.cancelLoading() }
        defer { assetTimer?.cancel() }
        guard let track = asset.tracks(withMediaType: .audio).first else { throw NativeFailure.invalid("素材没有音轨") }
        let length = try duration(asset, requireVideo: false)
        let last = end > 0 ? min(end, length) : length
        guard start >= 0, last > start else { throw NativeFailure.invalid("音频选区无效") }
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 16000),
                                       duration: CMTime(seconds: last - start, preferredTimescale: 16000))
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 16000.0, AVNumberOfChannelsKey: 1]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        guard reader.canAdd(output) else { throw NativeFailure.invalid("无法读取音轨") }
        reader.add(output)
        let readerTimer = try cancel?.watch { reader.cancelReading() }
        defer { readerTimer?.cancel(); reader.cancelReading() }
        guard reader.startReading() else { throw reader.error ?? NativeFailure.invalid("音轨读取失败") }
        // Write the reader's already converted PCM frames as a mono RIFF/WAVE stream.
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw NativeFailure.invalid("无法写入音频") }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.write(contentsOf: Data(repeating: 0, count: 44))
        var size = 0
        while let sample = output.copyNextSampleBuffer() {
            try cancel?.check()
            guard let buffer = CMSampleBufferGetDataBuffer(sample) else { throw NativeFailure.invalid("音频数据缺失") }
            let count = CMBlockBufferGetDataLength(buffer)
            guard count > 0, count < 16 << 20, size + count <= Int(UInt32.max) - 36 else { throw NativeFailure.limit }
            var bytes = Data(count: count)
            let status = bytes.withUnsafeMutableBytes {
                CMBlockBufferCopyDataBytes(buffer, atOffset: 0, dataLength: count, destination: $0.baseAddress!)
            }
            guard status == kCMBlockBufferNoErr else { throw NativeFailure.invalid("音频样本读取失败") }
            try file.write(contentsOf: bytes)
            size += count
        }
        guard reader.status == .completed, size > 0 else { throw reader.error ?? NativeFailure.invalid("没有可用的音频样本") }
        var header = Data()
        func ascii(_ text: String) { header.append(contentsOf: text.utf8) }
        func number<T: FixedWidthInteger>(_ v: T) {
            withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) }
        }
        ascii("RIFF")
        number(UInt32(size + 36))
        ascii("WAVEfmt ")
        number(UInt32(16))
        number(UInt16(1))
        number(UInt16(1))
        number(UInt32(16000))
        number(UInt32(32000))
        number(UInt16(2))
        number(UInt16(16))
        ascii("data")
        number(UInt32(size))
        try file.seek(toOffset: 0)
        try file.write(contentsOf: header)
    }
}
