import UIKit
import XCTest
@testable import Maya

final class ImageResizerTests: XCTestCase {
    func testResizesLargeImageToMax1280PreservingAspectRatio() {
        let largeImage = makeTestImage(size: CGSize(width: 2560, height: 1920))
        guard let jpegData = ImageResizer.resizeToJPEG(image: largeImage) else {
            return XCTFail("Expected JPEG data")
        }
        guard let decoded = UIImage(data: jpegData) else {
            return XCTFail("Expected decodable UIImage")
        }

        let pixelW = decoded.size.width * decoded.scale
        let pixelH = decoded.size.height * decoded.scale
        XCTAssertEqual(pixelW, 1280, accuracy: 2)
        XCTAssertEqual(pixelH, 960, accuracy: 2)
    }

    func testDoesNotUpscaleSmallImage() {
        let smallImage = makeTestImage(size: CGSize(width: 640, height: 480))
        guard let jpegData = ImageResizer.resizeToJPEG(image: smallImage) else {
            return XCTFail("Expected JPEG data")
        }
        guard let decoded = UIImage(data: jpegData) else {
            return XCTFail("Expected decodable UIImage")
        }

        let pixelW = decoded.size.width * decoded.scale
        let pixelH = decoded.size.height * decoded.scale
        XCTAssertEqual(pixelW, 640, accuracy: 2)
        XCTAssertEqual(pixelH, 480, accuracy: 2)
    }

    @MainActor
    func testSilentWAVGeneratorBuildsValidHeaderAndLength() {
        let wav = AudioSessionManager.makeSilentWAVData(durationSeconds: 1.0, sampleRate: 8000)
        XCTAssertEqual(String(data: wav.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav[8..<12], encoding: .ascii), "WAVE")
        // 44-byte WAV header + 8000 samples * 2 bytes/sample = 16044 bytes
        XCTAssertEqual(wav.count, 16044)
    }

    private func makeTestImage(size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { context in
            UIColor.cyan.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}
