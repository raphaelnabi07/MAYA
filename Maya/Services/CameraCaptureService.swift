import AVFoundation
import Foundation
import UIKit

enum CameraCaptureError: LocalizedError {
    case appNotInForeground
    case permissionDenied
    case cameraUnavailable
    case captureFailed

    var errorDescription: String? {
        switch self {
        case .appNotInForeground:
            return "Pour utiliser la caméra de l'iPhone, garde Maya ouverte à l'écran, ou sélectionne les lunettes Ray-Ban Meta dans les réglages."
        case .permissionDenied:
            return "L'accès à la caméra de l'iPhone est refusé. Autorise Maya dans les Réglages iOS."
        case .cameraUnavailable:
            return "La caméra arrière de l'iPhone est indisponible."
        case .captureFailed:
            return "Impossible de prendre la photo."
        }
    }
}

@MainActor
protocol CameraCaptureProviding: AnyObject {
    func captureRearPhotoJPEG() async throws -> Data
}

@MainActor
final class CameraCaptureService: NSObject, CameraCaptureProviding {
    private let sessionQueue = DispatchQueue(label: "com.maya.camera.session")
    private var captureSession: AVCaptureSession?
    private var photoOutput: AVCapturePhotoOutput?
    private var activeDelegate: SinglePhotoCaptureDelegate?

    func captureRearPhotoJPEG() async throws -> Data {
        guard UIApplication.shared.applicationState == .active else {
            throw CameraCaptureError.appNotInForeground
        }

        let granted = await requestCameraAccess()
        guard granted else {
            throw CameraCaptureError.permissionDenied
        }

        let rawData = try await runRearCameraCapture()
        guard let resized = ImageResizer.resizeDataToJPEG(rawData) else {
            throw CameraCaptureError.captureFailed
        }
        return resized
    }

    private nonisolated func requestCameraAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            return true
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                AVCaptureDevice.requestAccess(for: .video) { granted in
                    continuation.resume(returning: granted)
                }
            }
        default:
            return false
        }
    }

    private func runRearCameraCapture() async throws -> Data {
        let session = AVCaptureSession()
        let output = AVCapturePhotoOutput()

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            throw CameraCaptureError.cameraUnavailable
        }

        let input = try AVCaptureDeviceInput(device: device)

        session.beginConfiguration()
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else {
            session.commitConfiguration()
            throw CameraCaptureError.cameraUnavailable
        }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()

        self.captureSession = session
        self.photoOutput = output

        await startSessionOnQueue(session)
        // Brief warm-up so auto-exposure and auto-focus settle.
        try? await Task.sleep(nanoseconds: 350_000_000)

        defer {
            stopSessionOnQueue(session)
            self.captureSession = nil
            self.photoOutput = nil
            self.activeDelegate = nil
        }

        return try await withCheckedThrowingContinuation { continuation in
            let delegate = SinglePhotoCaptureDelegate(continuation: continuation)
            self.activeDelegate = delegate
            let settings = AVCapturePhotoSettings()
            output.capturePhoto(with: settings, delegate: delegate)
        }
    }

    private nonisolated func startSessionOnQueue(_ session: AVCaptureSession) async {
        await withCheckedContinuation { continuation in
            sessionQueue.async {
                if !session.isRunning {
                    session.startRunning()
                }
                continuation.resume()
            }
        }
    }

    private nonisolated func stopSessionOnQueue(_ session: AVCaptureSession) {
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }
}

private final class SinglePhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate {
    private var continuation: CheckedContinuation<Data, Error>?

    init(continuation: CheckedContinuation<Data, Error>) {
        self.continuation = continuation
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        guard let cont = continuation else { return }
        continuation = nil

        if let error {
            cont.resume(throwing: error)
            return
        }
        if let data = photo.fileDataRepresentation() {
            cont.resume(returning: data)
        } else {
            cont.resume(throwing: CameraCaptureError.captureFailed)
        }
    }
}
