
import Foundation

struct SizeLimit: Codable, Equatable, Hashable, Sendable {
    static let range: ClosedRange<Int64> = 100_000...2_000_000_000
    static let presets: [Int64] = [10_000_000, 25_000_000, 16_000_000, 50_000_000, 100_000_000]
    static let batchLimit = 50
    static let standard = SizeLimit(bytes: 25_000_000)

    let bytes: Int64

    init?(validated bytes: Int64) {
        guard Self.range.contains(bytes), bytes.isMultiple(of: 10_000) else { return nil }
        self.bytes = bytes
    }

    private init(bytes: Int64) { self.bytes = bytes }

    static func parse(_ input: String, locale: Locale = .current) -> SizeLimit? {
        var normalized = ""
        var decimal = false
        var digits = 0
        let separator = locale.decimalSeparator ?? "."
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard input.count <= 16 else { return nil }
        for character in input {
            if String(character) == separator || character == "." {
                guard !decimal else { return nil }
                decimal = true
                normalized += "."
            } else {
                guard character.unicodeScalars.count == 1,
                      character.unicodeScalars.first?.properties.numericType == .decimal,
                      let digit = character.wholeNumberValue else { return nil }
                if decimal { digits += 1 }
                normalized += String(digit)
            }
        }
        guard digits <= 2, let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")),
              value >= Decimal(1) / 10, value <= 2000 else { return nil }
        return SizeLimit(validated: NSDecimalNumber(decimal: value * 1_000_000).int64Value)
    }

    var code: String { "MBVIDEO1:\(bytes)" }

    static func decode(_ code: String) -> SizeLimit? {
        guard code.utf8.count <= 64, code.hasPrefix("MBVIDEO1:") else { return nil }
        let payload = code.dropFirst(9)
        guard payload.first != "0", !payload.isEmpty,
              payload.utf8.allSatisfy({ (48...57).contains($0) }),
              let bytes = Int64(payload) else { return nil }
        return SizeLimit(validated: bytes)
    }

    var value: Decimal { Decimal(bytes) / 1_000_000 }
    var label: String { value.formatted(.number.grouping(.never).precision(.fractionLength(0...2))) + " MB" }

    static func display(_ bytes: Int64) -> String {
        (Decimal(bytes) / 1_000_000).formatted(.number.precision(.fractionLength(2))) + " MB"
    }
}

enum VideoIssue: String, Error, Codable, Sendable {
    case cloud, invalid, protected, space, thermal, budget, encode, verify, interrupted, photos, hdr, cancelled
    var message: String { L.t("issue." + rawValue) }
}

struct EncodingPolicy: Codable, Equatable, Sendable {
    var compatibility = false
    var preserveHDR = false
    var mute = false
}

struct RatePlan: Equatable {
    static let minimum = 32_000

    static func rates(limit: SizeLimit, seconds: Double, channels: Int) throws -> (video: Int, audio: Int) {
        guard seconds.isFinite, seconds > 0 else { throw VideoIssue.invalid }
        let total = Double(limit.bytes) * 0.97 * 8 / seconds
        let tiers = channels == 0 ? [0] : (channels == 1 ? [96_000, 64_000, 48_000] : [128_000, 96_000, 64_000, 48_000])
        let audio = tiers.first { Double($0) <= total / 4 } ?? tiers[tiers.count - 1]
        let budget = total - Double(audio)
        guard budget >= Double(minimum) else { throw VideoIssue.budget }
        return (Int(min(budget, 80_000_000)), audio)
    }

    static func dimensions(width: Int, height: Int, fps: Double, bitrate: Int, efficient: Bool) -> (width: Int, height: Int, fps: Int) {
        let sourceShortSide = min(width, height)
        let inputFPS = Int(min(120, max(1, fps)).rounded())
        let threshold = efficient ? 0.032 : 0.045
        let candidates = [1080, 720, 540, 480].filter { $0 < sourceShortSide }
        let caps = [min(sourceShortSide, 1080)] + candidates.filter { $0 < 1080 }
        for cap in caps {
            let scale = min(Double(cap) / Double(max(1, sourceShortSide)), 1920 / Double(max(1, width, height)))
            let w = max(2, Int(Double(width) * scale) / 2 * 2)
            let h = max(2, Int(Double(height) * scale) / 2 * 2)
            if Double(bitrate) >= Double(w * h) * Double(inputFPS) * threshold {
                return (w, h, inputFPS)
            }
            if cap == caps.last {
                let affordableFPS = Double(bitrate) / (Double(w * h) * threshold)
                return (w, h, min(inputFPS, max(12, Int(affordableFPS))))
            }
        }
        return (2, 2, inputFPS)
    }

    static func reduce(video: Int, audio: Int, actual: Int64, cap: Int64) -> Int {
        let ratio = Double(cap) / Double(max(1, actual))
        return max(minimum, Int((Double(video + audio) * ratio * 0.96) - Double(audio)))
    }
}

struct VideoFacts: Codable, Sendable {
    let bytes: Int64
    let width: Int
    let height: Int
    let fps: Double
    let duration: Double
    let codec: String
    let range: String
    let audio: Bool
}

struct VideoResult: Identifiable, Codable, Sendable {
    let id: UUID
    let sourceID: String
    let name: String
    let limit: SizeLimit
    let original: VideoFacts
    let output: VideoFacts
    let date: Date
    var groupID: UUID?
    var available: Bool = true

    var met: Bool { output.bytes <= limit.bytes }
    var saved: Int64 { max(0, original.bytes - output.bytes) }
}

struct ExportLedger: Codable {
    static let thresholds: [Int64] = [1_000_000_000, 5_000_000_000, 10_000_000_000, 25_000_000_000]
    private(set) var differences: [String: Int64] = [:]
    private(set) var days: Set<Date> = []
    private(set) var reached: Set<Int64> = []
    var reviewVersion: String?
    var reviewDate: Date?
    var reviewPending = false
    var total: Int64 { differences.values.reduce(0, +) }

    mutating func recordUse(now: Date = .now, calendar: Calendar = .current) {
        days.insert(calendar.startOfDay(for: now))
    }

    mutating func record(_ result: VideoResult, now: Date = .now, calendar: Calendar = .current) -> [Int64] {
        guard result.met else { return [] }
        recordUse(now: now, calendar: calendar)
        differences[result.sourceID] = max(differences[result.sourceID] ?? 0, result.saved)
        let total = total
        let new = Self.thresholds.filter { total >= $0 && !reached.contains($0) }
        reached.formUnion(new)
        reviewPending = true
        return new
    }

    func mayReview(version: String, now: Date = .now) -> Bool {
        reviewPending && days.count >= 3 && differences.count >= 5 && reviewVersion != version
            && (reviewDate.map { now.timeIntervalSince($0) >= 90 * 86_400 } ?? true)
    }
}
