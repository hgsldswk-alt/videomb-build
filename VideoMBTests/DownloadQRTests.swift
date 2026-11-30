
import CoreImage
import XCTest

final class DownloadQRTests: XCTestCase {
    func testQRUsesProvidedStoreID() throws {
        XCTAssertNil(DownloadQR.url(appStoreID: "__APP_STORE_ID__"))
        XCTAssertNil(DownloadQR.url(appStoreID: "01234"))
        XCTAssertNil(DownloadQR.url(appStoreID: "1234?ref=other"))

        let url = try XCTUnwrap(DownloadQR.url(appStoreID: "1234567890"))
        XCTAssertEqual(url.absoluteString, "https://apps.apple.com/app/id1234567890")
        let qr = try XCTUnwrap(DownloadQR.image(for: url))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil,
                                                options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let feature = try XCTUnwrap(detector.features(in: CIImage(cgImage: qr)).first as? CIQRCodeFeature)
        XCTAssertEqual(feature.messageString, url.absoluteString)
    }
}
