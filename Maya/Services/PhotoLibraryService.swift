import Foundation
import Photos

enum PhotoLibraryError: LocalizedError {
    case permissionDenied
    case noPhotosFound
    case failedToLoadImage
    case failedToSaveImage

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "L'accès à la photothèque est refusé. Autorise Maya dans les Réglages iOS."
        case .noPhotosFound:
            return "Aucune photo n'a été trouvée dans ta galerie."
        case .failedToLoadImage:
            return "Impossible de lire la dernière photo de ta galerie."
        case .failedToSaveImage:
            return "Impossible d'enregistrer la photo dans ta galerie."
        }
    }
}

protocol PhotoLibraryProviding: Sendable {
    func fetchLatestPhotoJPEG() async throws -> Data
    func savePhotoToLibrary(_ jpegData: Data) async throws
}

final class PhotoLibraryService: PhotoLibraryProviding, @unchecked Sendable {
    func fetchLatestPhotoJPEG() async throws -> Data {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryError.permissionDenied
        }

        let fetchOptions = PHFetchOptions()
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = 1

        let result = PHAsset.fetchAssets(with: .image, options: fetchOptions)
        guard let latestAsset = result.firstObject else {
            throw PhotoLibraryError.noPhotosFound
        }

        let rawData: Data = try await withCheckedThrowingContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.version = .current

            PHImageManager.default().requestImageDataAndOrientation(for: latestAsset, options: options) { data, _, _, _ in
                if let data {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: PhotoLibraryError.failedToLoadImage)
                }
            }
        }

        guard let resizedJPEG = ImageResizer.resizeDataToJPEG(rawData) else {
            throw PhotoLibraryError.failedToLoadImage
        }
        return resizedJPEG
    }

    func savePhotoToLibrary(_ jpegData: Data) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoLibraryError.permissionDenied
        }

        let dataToSave = jpegData
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: dataToSave, options: nil)
            }
        } catch {
            throw PhotoLibraryError.failedToSaveImage
        }
    }
}
