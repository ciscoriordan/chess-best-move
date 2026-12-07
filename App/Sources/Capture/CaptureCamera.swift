import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct CaptureCameraPhoto: Sendable {
    let image: CGImage
    let orientation: CGImagePropertyOrientation
}

/// The native still camera, with Apple's retake and confirmation controls.
struct CaptureCamera: UIViewControllerRepresentable {
    var onCapture: (CaptureCameraPhoto?) -> Void
    var onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier]
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {
        context.coordinator.camera = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(camera: self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var camera: CaptureCamera

        init(camera: CaptureCamera) { self.camera = camera }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            camera.onCancel()
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            guard let photo = info[.originalImage] as? UIImage, let image = photo.cgImage else {
                camera.onCapture(nil)
                return
            }
            let orientation: CGImagePropertyOrientation = switch photo.imageOrientation {
            case .up: .up
            case .down: .down
            case .left: .left
            case .right: .right
            case .upMirrored: .upMirrored
            case .downMirrored: .downMirrored
            case .leftMirrored: .leftMirrored
            case .rightMirrored: .rightMirrored
            @unknown default: .up
            }
            camera.onCapture(CaptureCameraPhoto(image: image, orientation: orientation))
        }
    }
}
