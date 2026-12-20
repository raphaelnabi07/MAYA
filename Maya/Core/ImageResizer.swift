import UIKit

enum ImageResizer {
    static let defaultMaxDimension: CGFloat = 1280
    static let defaultCompressionQuality: CGFloat = 0.8

    /// Resizes an image so its longest side does not exceed `maxDimension` and encodes it as JPEG.
    static func resizeToJPEG(
        image: UIImage,
        maxDimension: CGFloat = defaultMaxDimension,
        compressionQuality: CGFloat = defaultCompressionQuality
    ) -> Data? {
        let resized = resizedImage(image, maxDimension: maxDimension)
        return resized.jpegData(compressionQuality: compressionQuality)
    }

    /// Resizes raw image bytes (HEIC, PNG, JPEG, etc.) to a max-1280px JPEG.
    static func resizeDataToJPEG(
        _ data: Data,
        maxDimension: CGFloat = defaultMaxDimension,
        compressionQuality: CGFloat = defaultCompressionQuality
    ) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        return resizeToJPEG(
            image: image,
            maxDimension: maxDimension,
            compressionQuality: compressionQuality
        )
    }

    static func resizedImage(_ image: UIImage, maxDimension: CGFloat = defaultMaxDimension) -> UIImage {
        let pixelWidth = image.size.width * image.scale
        let pixelHeight = image.size.height * image.scale
        let longestSide = max(pixelWidth, pixelHeight)

        guard longestSide > maxDimension, longestSide > 0 else {
            return image
        }

        let scaleFactor = maxDimension / longestSide
        let targetSize = CGSize(
            width: floor(pixelWidth * scaleFactor),
            height: floor(pixelHeight * scaleFactor)
        )

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: targetSize))
        }
    }
}
