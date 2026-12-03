import SwiftUI
import PhotosUI
import UIKit

/// Presents camera or photo library; returns selected image as JPEG data via onPicked.
struct PlateImagePickerView: UIViewControllerRepresentable {
    enum Source: String, Identifiable {
        case camera
        case photoLibrary

        var id: String { rawValue }
    }
    let source: Source
    let onPicked: (Data) -> Void
    let onCancel: () -> Void
    /// Max photos selectable from the library. Values above 1 deliver results through `onPickedMultiple`.
    var selectionLimit: Int = 1
    /// When set, every pick (camera or library) is delivered here as an ordered array instead of `onPicked`.
    var onPickedMultiple: (([Data]) -> Void)? = nil

    func makeUIViewController(context: Context) -> UIViewController {
        switch source {
        case .camera:
            let picker = UIImagePickerController()
            picker.delegate = context.coordinator
            picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
            picker.allowsEditing = false
            return picker
        case .photoLibrary:
            var configuration = PHPickerConfiguration(photoLibrary: .shared())
            configuration.filter = .images
            configuration.selectionLimit = max(1, selectionLimit)

            let picker = PHPickerViewController(configuration: configuration)
            picker.delegate = context.coordinator
            return picker
        }
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
        let parent: PlateImagePickerView

        init(_ parent: PlateImagePickerView) {
            self.parent = parent
        }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage,
               let data = image.jpegData(compressionQuality: 0.85) {
                deliver([data])
            } else {
                parent.onCancel()
            }
        }

        private func deliver(_ images: [Data]) {
            guard !images.isEmpty else {
                parent.onCancel()
                return
            }
            if let onPickedMultiple = parent.onPickedMultiple {
                onPickedMultiple(images)
            } else {
                parent.onPicked(images[0])
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onCancel()
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard !results.isEmpty else {
                parent.onCancel()
                return
            }

            let limited = Array(results.prefix(max(1, parent.selectionLimit)))
            var loaded = [Data?](repeating: nil, count: limited.count)
            let group = DispatchGroup()
            for (index, result) in limited.enumerated() {
                let provider = result.itemProvider
                guard provider.canLoadObject(ofClass: UIImage.self) else { continue }
                group.enter()
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    let data = (object as? UIImage)?.jpegData(compressionQuality: 0.85)
                    DispatchQueue.main.async {
                        loaded[index] = data
                        group.leave()
                    }
                }
            }
            group.notify(queue: .main) { [weak self] in
                self?.deliver(loaded.compactMap { $0 })
            }
        }
    }
}
