
import AVFoundation
import XCTest

final class CompressorTests: XCTestCase {
    func testLocalTranscodePreservesSourceAndVerifiesOutput() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("source.mp4")
        try await FixtureVideo.write(to: original, variant: 31)
        let originalData = try Data(contentsOf: original)
        let target = try XCTUnwrap(SizeLimit(validated: 10_000_000))
        let (result, output) = try await Compressor.compress(
            original, directory: directory, name: original.lastPathComponent, limit: target, policy: EncodingPolicy()
        ) { _, _ in }
        XCTAssertNotEqual(output, original)
        XCTAssertEqual(try Data(contentsOf: original), originalData)
        XCTAssertEqual(result.original.bytes, Int64(originalData.count))
        XCTAssertEqual(result.output.bytes, Int64(try Data(contentsOf: output).count))
        XCTAssertTrue(["HEVC", "H.264"].contains(result.output.codec))
        XCTAssertLessThanOrEqual(result.output.bytes, target.bytes)
        XCTAssertEqual(result.output.duration, result.original.duration, accuracy: 0.25)
    }

    func testCompatibleSourceIsCopiedByteForByte() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("source.mp4")
        try await FixtureVideo.write(to: original, variant: 32)
        let (_, copy) = try await Compressor.compress(
            original, directory: directory, name: "Source", limit: .standard, policy: EncodingPolicy(compatibility: true)
        ) { _, _ in }
        XCTAssertNotEqual(copy, original)
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: original))
    }

    func testInvalidInputDoesNotCreateAnOutput() async throws {
        let directory = try folder()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = directory.appendingPathComponent("bad.mp4")
        try Data([1, 2, 3]).write(to: original)
        do {
            _ = try await Compressor.compress(original, directory: directory, name: "Bad", limit: .standard,
                                              policy: EncodingPolicy()) { _, _ in }
            XCTFail("Invalid input accepted")
        } catch VideoIssue.invalid {
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["bad.mp4"])
        }
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
