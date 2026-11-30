
import AVFoundation
import CoreVideo
import Foundation

enum FixtureVideo {
    static func write(to url: URL, variant: Int) async throws {
        try? FileManager.default.removeItem(at: url)
        let width = 640
        let height = 360
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        defer { if writer.status == .writing { writer.cancelWriting() } }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 2_000_000]
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height
        ])
        guard writer.canAdd(input) else { throw VideoIssue.encode }
        writer.add(input)
        guard writer.startWriting() else { throw VideoIssue.encode }
        writer.startSession(atSourceTime: .zero)
        let start = Date.now
        for frame in 0..<72 {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, Date.now.timeIntervalSince(start) < 120 else {
                    print("FixtureVideo stalled: status=\(writer.status.rawValue) error=\(String(describing: writer.error))")
                    throw VideoIssue.encode
                }
                try await Task.sleep(for: .milliseconds(8))
            }
            try Task.checkCancellation()
            try autoreleasepool {
                var buffer: CVPixelBuffer?
                guard let pool = adaptor.pixelBufferPool,
                      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess,
                      let buffer else { throw VideoIssue.encode }
                CVPixelBufferLockBaseAddress(buffer, [])
                if let address = CVPixelBufferGetBaseAddress(buffer) {
                    let stride = CVPixelBufferGetBytesPerRow(buffer)
                    for y in 0..<height {
                        let row = address.advanced(by: y * stride).assumingMemoryBound(to: UInt32.self)
                        for x in 0..<width {
                            let a = (x + frame * 3 + variant * 29) % 256
                            let b = (y * 2 + frame + variant * 41) % 256
                            row[x] = 0xff00_0000 | UInt32(a << 16) | UInt32(b << 8) | UInt32((a + b) / 2)
                        }
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer, [])
                guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 24)) else {
                    throw VideoIssue.encode
                }
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: 3, preferredTimescale: 600))
        await writer.finishWriting()
        guard writer.status == .completed else { throw VideoIssue.encode }
    }
}
