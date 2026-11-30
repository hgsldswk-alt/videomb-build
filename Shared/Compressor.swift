
import AVFoundation
import CoreVideo
import CryptoKit
import Foundation
import VideoToolbox

enum Stage: String, Sendable {
    case reading, encoding, checking, optimizing
    var title: String { L.t("stage." + rawValue) }
}

enum Compressor {
    private struct Source {
        let asset: AVURLAsset
        let video: AVAssetTrack
        let audio: AVAssetTrack?
        let facts: VideoFacts
        let nativeSize: CGSize
        let transform: CGAffineTransform
        let duration: CMTime
        let channels: Int
        let compatibleAudio: Bool
        let transfer: String?
    }

    static func checkEnvironment(_ directory: URL, needed: Int64) throws {
        try Task.checkCancellation()
        let thermal = ProcessInfo.processInfo.thermalState
        guard thermal != .serious, thermal != .critical else { throw VideoIssue.thermal }
        if let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let available = values.volumeAvailableCapacityForImportantUsage, available < needed {
            throw VideoIssue.space
        }
    }

    static func copySource(_ from: URL, to: URL) throws {
        let size = Int64(try from.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        guard size > 0 else { throw VideoIssue.invalid }
        try checkEnvironment(to.deletingLastPathComponent(), needed: size + 32_000_000)
        let files = FileManager.default
        guard files.createFile(atPath: to.path, contents: nil) else { throw VideoIssue.space }
        do {
            let input = try FileHandle(forReadingFrom: from)
            defer { try? input.close() }
            let output = try FileHandle(forWritingTo: to)
            defer { try? output.close() }
            while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
                try Task.checkCancellation()
                try output.write(contentsOf: chunk)
            }
            try Task.checkCancellation()
        } catch {
            try? files.removeItem(at: to)
            let ns = error as NSError
            if ns.domain == NSCocoaErrorDomain && ns.code == CocoaError.fileWriteOutOfSpace.rawValue { throw VideoIssue.space }
            throw error
        }
    }

    static func compress(
        _ url: URL, directory: URL, name: String, limit: SizeLimit, policy: EncodingPolicy,
        progress: @Sendable (Stage, Double) async -> Void
    ) async throws -> (VideoResult, URL) {
        await progress(.reading, 0)
        try checkEnvironment(directory, needed: 32_000_000)
        let source = try await inspect(url)
        let sourceID = try fingerprint(url)
        let sourceHDR = source.facts.range != "SDR"
        let hdr = sourceHDR && policy.preserveHDR && !policy.compatibility
        if hdr && source.transfer == nil { throw VideoIssue.hdr }
        var hevc = !policy.compatibility
        let wantedCodec = hevc ? "HEVC" : "H.264"
        let keepOriginal = url.pathExtension.lowercased() == "mp4"
            && source.facts.codec == wantedCodec && source.facts.range == (hdr ? source.facts.range : "SDR")
            && (!policy.mute || !source.facts.audio) && source.compatibleAudio && source.facts.bytes <= limit.bytes
        var retained: URL?
        var best: VideoFacts?
        var delivered = false
        defer { if !delivered, let retained { try? FileManager.default.removeItem(at: retained) } }

        if keepOriginal {
            let copy = directory.appendingPathComponent(UUID().uuidString + ".mp4")
            retained = copy
            try copySource(url, to: copy)
            await progress(.checking, 1)
            best = try await verify(copy, against: source, hdr: hdr, mute: policy.mute)
        } else {
            let rate = try RatePlan.rates(limit: limit, seconds: source.facts.duration,
                                          channels: policy.mute ? 0 : source.channels)
            var videoRate = rate.video
            var triedIncreasing = false
            for attempt in 0..<3 {
                let output = directory.appendingPathComponent(UUID().uuidString + ".mp4")
                defer { if retained != output { try? FileManager.default.removeItem(at: output) } }
                do {
                    try checkEnvironment(directory, needed: min(limit.bytes, source.facts.bytes) * 2 + 32_000_000)
                    try await encode(source, to: output, videoRate: videoRate, audioRate: rate.audio,
                                     hevc: hevc, hdr: hdr, phase: attempt == 0 ? .encoding : .optimizing,
                                     progress: progress)
                    await progress(.checking, 1)
                    let facts = try await verify(output, against: source, hdr: hdr, mute: policy.mute)
                    if shouldKeep(facts, over: best, cap: limit.bytes) {
                        if let retained { try? FileManager.default.removeItem(at: retained) }
                        retained = output
                        best = facts
                    }
                    if facts.bytes <= limit.bytes {
                        let wantsMoreDetail = facts.width < source.facts.width || facts.height < source.facts.height
                            || facts.fps + 0.5 < source.facts.fps
                        let sourceRate = Double(source.facts.bytes) * 8 / source.facts.duration
                        if !triedIncreasing && wantsMoreDetail && facts.bytes < limit.bytes * 9 / 10
                            && Double(videoRate) < sourceRate && videoRate < 80_000_000 {
                            triedIncreasing = true
                            videoRate = min(80_000_000, Int(Double(videoRate) * 1.3))
                            continue
                        }
                        break
                    }
                    if let best, best.bytes <= limit.bytes { break }
                    let reduced = RatePlan.reduce(video: videoRate, audio: rate.audio, actual: facts.bytes, cap: limit.bytes)
                    guard reduced < videoRate else { break }
                    videoRate = reduced
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    if let best, best.bytes <= limit.bytes { break }
                    if hevc && !hdr && attempt < 2 && (error as? VideoIssue) == .encode {
                        hevc = false
                        continue
                    }
                    if let issue = error as? VideoIssue, [.space, .thermal, .interrupted].contains(issue) { throw issue }
                    if best != nil { break }
                    throw error
                }
            }
        }
        try Task.checkCancellation()
        guard let retained, let best else { throw VideoIssue.verify }
        delivered = true
        return (VideoResult(id: UUID(), sourceID: sourceID, name: name, limit: limit,
                            original: source.facts, output: best, date: .now), retained)
    }

    private static func shouldKeep(_ next: VideoFacts, over old: VideoFacts?, cap: Int64) -> Bool {
        guard let old else { return true }
        if next.bytes <= cap {
            if old.bytes > cap { return true }
            let nextPixels = next.width * next.height
            let oldPixels = old.width * old.height
            if nextPixels != oldPixels { return nextPixels > oldPixels }
            if next.fps != old.fps { return next.fps > old.fps }
            return next.bytes > old.bytes
        }
        return old.bytes > cap && next.bytes < old.bytes
    }

    private static func fingerprint(_ url: URL) throws -> String {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func inspect(_ url: URL) async throws -> Source {
        let asset = AVURLAsset(url: url)
        do {
            if try await asset.load(.hasProtectedContent) { throw VideoIssue.protected }
            guard try await asset.load(.isReadable),
                  let track = try await asset.loadTracks(withMediaType: .video).first else { throw VideoIssue.invalid }
            let audio = try await asset.loadTracks(withMediaType: .audio).first
            let (native, transform, fps, formats) = try await track.load(.naturalSize, .preferredTransform, .nominalFrameRate, .formatDescriptions)
            let duration = try await asset.load(.duration)
            let extent = CGRect(origin: .zero, size: native).applying(transform).standardized
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard duration.seconds.isFinite, duration.seconds > 0, size > 0,
                  extent.width.isFinite, extent.height.isFinite, extent.width >= 2, extent.height >= 2,
                  extent.width < 32_768, extent.height < 32_768, let format = formats.first else { throw VideoIssue.invalid }
            let subtype = CMFormatDescriptionGetMediaSubType(format)
            let codec = subtype == kCMVideoCodecType_HEVC || subtype == 0x64766865 || subtype == 0x64766831
                ? "HEVC" : (subtype == kCMVideoCodecType_H264 ? "H.264" : "Other")
            let transfer = CMFormatDescriptionGetExtension(format, extensionKey: kCMFormatDescriptionExtension_TransferFunction) as? String
            let hasHDR = track.hasMediaCharacteristic(.containsHDRVideo)
            let range: String
            if transfer == AVVideoTransferFunction_ITU_R_2100_HLG { range = "HLG" }
            else if transfer == AVVideoTransferFunction_SMPTE_ST_2084_PQ { range = "PQ" }
            else { range = hasHDR ? "HDR" : "SDR" }
            var channels = 0
            var compatibleAudio = audio == nil
            if let audio, let description = try await audio.load(.formatDescriptions).first,
               let stream = CMAudioFormatDescriptionGetStreamBasicDescription(description) {
                channels = Int(stream.pointee.mChannelsPerFrame)
                compatibleAudio = stream.pointee.mFormatID == kAudioFormatMPEG4AAC
            }
            let facts = VideoFacts(bytes: Int64(size), width: Int(extent.width.rounded()), height: Int(extent.height.rounded()),
                                   fps: fps.isFinite && fps > 0 ? Double(fps) : 30, duration: duration.seconds,
                                   codec: codec, range: range, audio: audio != nil)
            return Source(asset: asset, video: track, audio: audio, facts: facts, nativeSize: native,
                          transform: transform, duration: duration, channels: audio == nil ? 0 : max(1, channels),
                          compatibleAudio: compatibleAudio, transfer: ["HLG", "PQ"].contains(range) ? transfer : nil)
        } catch let issue as VideoIssue { throw issue }
        catch {
            try Task.checkCancellation()
            throw VideoIssue.invalid
        }
    }

    private static func verify(_ url: URL, against original: Source, hdr: Bool, mute: Bool) async throws -> VideoFacts {
        try Task.checkCancellation()
        let result: Source
        do { result = try await inspect(url) } catch { try Task.checkCancellation(); throw VideoIssue.verify }
        guard abs(result.facts.duration - original.facts.duration) <= max(0.25, 2 / result.facts.fps),
              result.facts.audio == (original.facts.audio && !mute) else { throw VideoIssue.verify }
        if !mute, let audio = result.audio, let originalAudio = original.audio {
            let before = try await originalAudio.load(.timeRange).duration.seconds
            let after = try await audio.load(.timeRange).duration.seconds
            guard abs(before - after) <= 0.25 else { throw VideoIssue.verify }
        }
        guard result.compatibleAudio else { throw VideoIssue.verify }
        if hdr {
            guard result.facts.codec == "HEVC", result.transfer == original.transfer else { throw VideoIssue.hdr }
        } else if result.facts.range != "SDR" {
            throw VideoIssue.hdr
        }
        let reader = try AVAssetReader(asset: result.asset)
        let format = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let output = AVAssetReaderTrackOutput(track: result.video, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: format])
        guard reader.canAdd(output) else { throw VideoIssue.verify }
        reader.add(output)
        defer { reader.cancelReading() }
        guard reader.startReading(), output.copyNextSampleBuffer()?.imageBuffer != nil else { throw VideoIssue.verify }
        return result.facts
    }

    private static func composition(for source: Source, size: CGSize, fps: Int, hdr: Bool) -> AVMutableVideoComposition {
        let composition = AVMutableVideoComposition()
        composition.renderSize = size
        composition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(fps))
        composition.colorPrimaries = hdr ? AVVideoColorPrimaries_ITU_R_2020 : AVVideoColorPrimaries_ITU_R_709_2
        composition.colorTransferFunction = hdr ? source.transfer : AVVideoTransferFunction_ITU_R_709_2
        composition.colorYCbCrMatrix = hdr ? AVVideoYCbCrMatrix_ITU_R_2020 : AVVideoYCbCrMatrix_ITU_R_709_2

        let bounds = CGRect(origin: .zero, size: source.nativeSize).applying(source.transform).standardized
        let scale = min(size.width / bounds.width, size.height / bounds.height)
        let translate = CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)
        let center = CGAffineTransform(translationX: (size.width - bounds.width * scale) / 2,
                                       y: (size.height - bounds.height * scale) / 2)
        let transform = source.transform.concatenating(translate)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(center)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: source.video)
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: source.duration)
        instruction.layerInstructions = [layer]
        composition.instructions = [instruction]
        return composition
    }

    private static func encode(
        _ source: Source, to url: URL, videoRate: Int, audioRate: Int, hevc: Bool, hdr: Bool, phase: Stage,
        progress: @Sendable (Stage, Double) async -> Void
    ) async throws {
        let plan = RatePlan.dimensions(width: source.facts.width, height: source.facts.height,
                                       fps: source.facts.fps, bitrate: videoRate, efficient: hevc)
        let size = CGSize(width: plan.width, height: plan.height)
        let composition = composition(for: source, size: size, fps: plan.fps, hdr: hdr)
        let pixel = hdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        let reader = try AVAssetReader(asset: source.asset)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: [source.video], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixel])
        videoOutput.videoComposition = composition
        videoOutput.alwaysCopiesSampleData = false

        var tuning: [String: Any] = [AVVideoAverageBitRateKey: videoRate, AVVideoExpectedSourceFrameRateKey: plan.fps]
        if hdr { tuning[AVVideoProfileLevelKey] = kVTProfileLevel_HEVC_Main10_AutoLevel }
        let colors: [String: Any] = [
            AVVideoColorPrimariesKey: composition.colorPrimaries ?? AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: composition.colorTransferFunction ?? AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: composition.colorYCbCrMatrix ?? AVVideoYCbCrMatrix_ITU_R_709_2
        ]
        let settings: [String: Any] = [AVVideoCodecKey: hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
                                       AVVideoWidthKey: plan.width, AVVideoHeightKey: plan.height,
                                       AVVideoCompressionPropertiesKey: tuning, AVVideoColorPropertiesKey: colors]
        guard writer.canApply(outputSettings: settings, forMediaType: .video) else {
            throw hdr ? VideoIssue.hdr : VideoIssue.encode
        }
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        guard reader.canAdd(videoOutput), writer.canAdd(videoInput) else { throw VideoIssue.encode }
        reader.add(videoOutput)
        writer.add(videoInput)
        var streams = [(output: videoOutput as AVAssetReaderOutput, input: videoInput)]
        if let audio = source.audio, audioRate > 0 {
            let channels = min(2, source.channels)
            let pcm: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
                                      AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsFloatKey: false,
                                      AVLinearPCMIsNonInterleaved: false,
                                      AVSampleRateKey: 48_000, AVNumberOfChannelsKey: channels]
            let aac: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                                      AVEncoderBitRateKey: audioRate, AVNumberOfChannelsKey: channels]
            let output = AVAssetReaderTrackOutput(track: audio, outputSettings: pcm)
            output.alwaysCopiesSampleData = false
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: aac)
            guard reader.canAdd(output), writer.canAdd(input) else { throw VideoIssue.encode }
            reader.add(output)
            writer.add(input)
            streams.append((output, input))
        }

        defer {
            if reader.status == .reading { reader.cancelReading() }
            if writer.status == .writing { writer.cancelWriting() }
        }
        guard writer.startWriting(), reader.startReading() else { throw classify(reader.error ?? writer.error) }
        writer.startSession(atSourceTime: .zero)
        var ended = Set<Int>()
        var last = -1.0
        var lastActivity = Date.now
        await progress(phase, 0)
        while ended.count < streams.count {
            try Task.checkCancellation()
            guard writer.status == .writing, reader.status != .failed else { throw classify(reader.error ?? writer.error) }
            var didWork = false
            for index in streams.indices where !ended.contains(index) && streams[index].input.isReadyForMoreMediaData {
                let stream = streams[index]
                let seconds: Double? = try autoreleasepool {
                    guard let sample = stream.output.copyNextSampleBuffer() else { return nil }
                    guard stream.input.append(sample) else { throw classify(writer.error) }
                    return sample.presentationTimeStamp.seconds
                }
                didWork = true
                if let seconds {
                    if index == 0, seconds - last >= 0.2 {
                        try checkEnvironment(url.deletingLastPathComponent(), needed: 16_000_000)
                        last = seconds
                        await progress(phase, min(1, max(0, seconds / source.facts.duration)))
                    }
                } else {
                    guard reader.status != .failed, reader.status != .cancelled else { throw classify(reader.error) }
                    stream.input.markAsFinished()
                    ended.insert(index)
                }
            }
            if didWork { lastActivity = .now }
            else {
                guard Date.now.timeIntervalSince(lastActivity) < 30 else { throw VideoIssue.interrupted }
                try await Task.sleep(for: .milliseconds(8))
            }
        }
        writer.endSession(atSourceTime: source.duration)
        await writer.finishWriting()
        try Task.checkCancellation()
        guard writer.status == .completed else { throw classify(writer.error) }
    }

    private static func classify(_ error: Error?) -> VideoIssue {
        guard let error else { return .encode }
        let ns = error as NSError
        if ns.domain == AVFoundationErrorDomain {
            if ns.code == AVError.Code.diskFull.rawValue { return .space }
            if ns.code == AVError.Code.mediaServicesWereReset.rawValue { return .interrupted }
        }
        return .encode
    }
}
