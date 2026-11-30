import AVFoundation
import XCTest

final class EffectSampleTests: XCTestCase {
    func testEffectSamples() async throws {
        var evidence = EffectEvidence()
        for sample in EffectVideo.allCases {
            let maxBytes = sample == .long ? Int64(3_000_000) : 380_000
            let target = "≤ \(maxBytes) B, smaller than input, duration ±0.25 s, PSNR ≥ 15 dB"
            await evidence.sample(sample.rawValue, target: target, test: self) { folder, originalBytes, outputBytes in
                let original = folder.appendingPathComponent("source.mov")
                try await sample.write(original)
                let inputSize = try EffectEvidence.size(original)
                originalBytes = inputSize
                let limit = try XCTUnwrap(SizeLimit(validated: maxBytes))
                let (result, url) = try await Compressor.compress(original, directory: folder, name: sample.rawValue,
                                                                   limit: limit, policy: EncodingPolicy()) { _, _ in }
                let size = try EffectEvidence.size(url)
                outputBytes = size
                let delivered = try await EffectVideo.frame(url, at: sample.inspectionTime)
                let frameNumber = Int64((delivered.time.seconds * Double(sample.fps)).rounded())
                let sourceTime = CMTime(value: frameNumber, timescale: sample.fps)
                let before = try await EffectVideo.frame(original, at: sourceTime, exact: true).image
                let after = delivered.image
                let durationOK = abs(result.output.duration - result.original.duration) <= 0.25
                let passed = size <= maxBytes && size < inputSize && durationOK
                    && result.output.bytes == size && result.original.bytes == inputSize && result.met
                return try EffectPixels.comparison(before, after, passed: passed, minimumPSNR: 15,
                                                   detail: "\(before.width)×\(before.height) → \(after.width)×\(after.height)")
            }
        }
        try evidence.finish(self)
    }
}
