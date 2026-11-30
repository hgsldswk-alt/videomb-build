
import XCTest

final class DomainTests: XCTestCase {
    func testDecimalMBUsesExactBytesAndLocalizedInput() {
        let en = Locale(identifier: "en_US")
        XCTAssertEqual(SizeLimit.parse("9.99", locale: en)?.bytes, 9_990_000)
        XCTAssertEqual(SizeLimit.parse("0.10", locale: en)?.bytes, 100_000)
        XCTAssertEqual(SizeLimit.parse("2000", locale: en)?.bytes, 2_000_000_000)
        XCTAssertEqual(SizeLimit.parse("０.１０", locale: en)?.bytes, 100_000)
        XCTAssertEqual(SizeLimit.parse("9,99", locale: Locale(identifier: "de_DE"))?.bytes, 9_990_000)
        for bad in ["0.09", "2000.01", "9.990", "1e2", "1.2.3", "+2", "2K", "2 000", ""] {
            XCTAssertNil(SizeLimit.parse(bad, locale: en), bad)
        }
    }

    func testBitrateCalculationAndMinimum() throws {
        let target = try XCTUnwrap(SizeLimit(validated: 10_000_000))
        let stereo = try RatePlan.rates(limit: target, seconds: 60, channels: 2)
        XCTAssertEqual(stereo.video, 1_165_333)
        XCTAssertEqual(stereo.audio, 128_000)
        XCTAssertEqual(try RatePlan.rates(limit: target, seconds: 60, channels: 1).audio, 96_000)
        XCTAssertEqual(try RatePlan.rates(limit: target, seconds: 60, channels: 0).video, 1_293_333)
        XCTAssertThrowsError(try RatePlan.rates(limit: target, seconds: 2_000, channels: 2))
        let long = try RatePlan.rates(limit: target, seconds: 600, channels: 2)
        XCTAssertEqual(long.audio, 48_000)
        XCTAssertGreaterThanOrEqual(long.video, RatePlan.minimum)
        XCTAssertEqual(try RatePlan.rates(limit: target, seconds: 300, channels: 2).audio, 64_000)
        XCTAssertEqual(try RatePlan.rates(limit: target, seconds: 120, channels: 2).audio, 128_000)
        XCTAssertThrowsError(try RatePlan.rates(limit: target, seconds: .nan, channels: 0))
    }

    func testResolutionLadderWithPortraitAndEvenDimensions() {
        for (rate, side) in [(3_000_000, 1080), (1_600_000, 720), (800_000, 540), (400_000, 480)] {
            let size = RatePlan.dimensions(width: 1080, height: 1920, fps: 30, bitrate: rate, efficient: true)
            XCTAssertEqual(size.width, side)
            XCTAssertEqual(size.height % 2, 0)
            XCTAssertGreaterThan(size.height, size.width)
        }
        let tiny = RatePlan.dimensions(width: 640, height: 360, fps: 60, bitrate: 40_000, efficient: false)
        XCTAssertEqual(tiny.height, 360)
        XCTAssertLessThan(tiny.fps, 60)
    }

    func testOversizeRetryTightensRemainingVideoBudget() {
        XCTAssertEqual(RatePlan.reduce(video: 1_000_000, audio: 128_000, actual: 12_000_000, cap: 10_000_000), 774_400)
        XCTAssertEqual(RatePlan.reduce(video: 64_000, audio: 128_000, actual: 20_000_000, cap: 10_000_000), RatePlan.minimum)
    }

    func testRuleCodeRejectsUnexpectedOrOversizedInput() {
        XCTAssertEqual(SizeLimit.decode("MBVIDEO1:9990000")?.code, "MBVIDEO1:9990000")
        XCTAssertNotNil(SizeLimit.decode("MBVIDEO1:100000"))
        XCTAssertNotNil(SizeLimit.decode("MBVIDEO1:2000000000"))
        for bad in ["MBVIDEO0:100000", "MBVIDEO1:0990000", "MBVIDEO1:90000", "MBVIDEO1:100001",
                    "MBVIDEO1:2000010000", "MBVIDEO1:-100000", "MBVIDEO1:１０００００", "MBVIDEO1:100000\n",
                    "MBVIDEO1:" + String(repeating: "1", count: 60)] {
            XCTAssertNil(SizeLimit.decode(bad), bad)
        }
    }

    func testResultUsesUnroundedBytes() {
        XCTAssertTrue(result(actual: 9_999_999).met)
        XCTAssertTrue(result(actual: 10_000_000).met)
        XCTAssertFalse(result(actual: 10_000_001).met)
    }

    func testMilestonesAreIdempotentAndDeduplicateBySource() {
        var ledger = ExportLedger()
        let one = result(id: "a", original: 1_009_000_000, actual: 9_000_000)
        XCTAssertEqual(ledger.record(one), [1_000_000_000])
        XCTAssertEqual(ledger.record(one), [])
        XCTAssertEqual(ledger.total, 1_000_000_000)
        XCTAssertEqual(ledger.record(result(id: "a", original: 1_009_000_000, actual: 8_000_000)), [])
        XCTAssertEqual(ledger.total, 1_001_000_000)
        XCTAssertEqual(ledger.record(result(id: "b", original: 26_000_000_000, actual: 9_000_000)),
                       [5_000_000_000, 10_000_000_000, 25_000_000_000])
        XCTAssertEqual(ledger.record(result(id: "b", original: 26_000_000_000, actual: 9_000_000)), [])
    }

    func testReviewRequiresFiveDistinctExportsThreeDaysAndNinetyDayGap() {
        var ledger = ExportLedger()
        let start = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let dates = (0...2).map { start.addingTimeInterval(Double($0) * 86_400) }
        for index in 0..<5 {
            _ = ledger.record(result(id: "source-\(index)", actual: 9_000_000), now: dates[min(index / 2, 2)])
            XCTAssertEqual(ledger.mayReview(version: "1", now: dates[2]), index == 4)
        }
        ledger.reviewDate = dates[2]
        ledger.reviewVersion = "1"
        XCTAssertFalse(ledger.mayReview(version: "2", now: dates[2]))
        XCTAssertFalse(ledger.mayReview(version: "1", now: dates[2].addingTimeInterval(90 * 86_400)))
        XCTAssertTrue(ledger.mayReview(version: "2", now: dates[2].addingTimeInterval(90 * 86_400)))
    }

    func testCompressionContributesUseDaysWithoutCountingAsExport() {
        var ledger = ExportLedger()
        let today = Date(timeIntervalSinceReferenceDate: 1_000_000)
        ledger.recordUse(now: today.addingTimeInterval(-2 * 86_400))
        ledger.recordUse(now: today.addingTimeInterval(-86_400))
        ledger.recordUse(now: today)
        XCTAssertFalse(ledger.mayReview(version: "1", now: today))
        for index in 0..<5 {
            _ = ledger.record(result(id: "source-\(index)", actual: 9_000_000), now: today)
        }
        XCTAssertTrue(ledger.mayReview(version: "1", now: today))
    }

    private func result(id: String = "a", original: Int64 = 35_000_000, actual: Int64) -> VideoResult {
        let before = VideoFacts(bytes: original, width: 1920, height: 1080, fps: 30, duration: 4,
                                codec: "H.264", range: "SDR", audio: false)
        let after = VideoFacts(bytes: actual, width: 1920, height: 1080, fps: 30, duration: 4,
                               codec: "HEVC", range: "SDR", audio: false)
        return VideoResult(id: UUID(), sourceID: id, name: "Fixture", limit: SizeLimit(validated: 10_000_000)!,
                           original: before, output: after, date: .now)
    }
}
