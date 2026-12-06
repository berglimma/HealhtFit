import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum PhotoCaptureAvailability {
    static var isCameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    static var isVideoCameraAvailable: Bool {
        guard isCameraAvailable else { return false }
        let types = UIImagePickerController.availableMediaTypes(for: .camera) ?? []
        return types.contains(where: { $0 == UTType.movie.identifier || $0 == "public.movie" })
    }
}

/// Câmera/PHPicker em sheet sobre overlay SwiftUI + background = tela preta.
/// Fecha qualquer picker UIKit órfão ao voltar do 2º plano.
enum MediaPickerPresentationCleanup {
    @MainActor
    static func dismissOrphanedPickers() {
        RootMediaPickerPresenter.cancelPendingCallbacks()
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows {
                dismissPickers(from: window.rootViewController)
            }
        }
    }

    /// Fecha qualquer modal apresentado no root (alert/dialog/picker residual pós-background).
    @MainActor
    static func dismissAllPresentedIfNeeded() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window.isKeyWindow || window.isHidden == false {
                guard let root = window.rootViewController else { continue }
                if root.presentedViewController != nil {
                    root.dismiss(animated: false)
                }
            }
        }
    }

    @MainActor
    private static func dismissPickers(from root: UIViewController?) {
        guard let root else { return }
        // Sobe a cadeia e fecha qualquer PHPicker/UIImagePicker (pode estar empilhado
        // sob alert/sheet SwiftUI). dismiss(animated:false) no topo se for picker.
        var stack: [UIViewController] = [root]
        var cursor: UIViewController = root
        while let presented = cursor.presentedViewController {
            stack.append(presented)
            cursor = presented
        }
        for vc in stack.reversed() {
            if vc is UIImagePickerController || vc is PHPickerViewController {
                vc.dismiss(animated: false)
                return
            }
            let hostsPicker = vc.children.contains(where: {
                $0 is UIImagePickerController || $0 is PHPickerViewController
            })
            if hostsPicker {
                vc.dismiss(animated: false)
                return
            }
        }
    }
}

/// Apresenta câmera/galeria a partir da window root (não do overlay SwiftUI).
@MainActor
enum RootMediaPickerPresenter {
    private static var photoDelegate: RootPhotoPickerDelegate?
    private static var videoLibraryDelegate: RootVideoPickerDelegate?
    private static var videoCameraDelegate: RootVideoCameraDelegate?

    /// Drop strong delegates so a dismissed-from-background picker não chama onPick atrasado.
    static func cancelPendingCallbacks() {
        photoDelegate = nil
        videoLibraryDelegate = nil
        videoCameraDelegate = nil
    }

    static func presentCamera(onPick: @escaping (UIImage?) -> Void) {
        guard PhotoCaptureAvailability.isCameraAvailable,
              let host = topViewController() else {
            onPick(nil)
            return
        }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.cameraCaptureMode = .photo
        let delegate = RootPhotoPickerDelegate { image in
            photoDelegate = nil
            onPick(image)
        }
        photoDelegate = delegate
        picker.delegate = delegate
        host.present(picker, animated: true)
    }

    static func presentPhotoLibrary(onPick: @escaping (UIImage?) -> Void) {
        guard let host = topViewController() else {
            onPick(nil)
            return
        }
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        let delegate = RootPhotoPickerDelegate { image in
            photoDelegate = nil
            onPick(image)
        }
        photoDelegate = delegate
        picker.delegate = delegate
        host.present(picker, animated: true)
    }

    static func presentVideoLibrary(onPick: @escaping (URL?) -> Void) {
        guard let host = topViewController() else {
            onPick(nil)
            return
        }
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .videos
        configuration.selectionLimit = 1
        let picker = PHPickerViewController(configuration: configuration)
        let delegate = RootVideoPickerDelegate { url in
            videoLibraryDelegate = nil
            onPick(url)
        }
        videoLibraryDelegate = delegate
        picker.delegate = delegate
        host.present(picker, animated: true)
    }

    static func presentVideoCamera(onPick: @escaping (URL?) -> Void) {
        guard PhotoCaptureAvailability.isVideoCameraAvailable,
              let host = topViewController() else {
            onPick(nil)
            return
        }
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.movie.identifier]
        picker.cameraCaptureMode = .video
        picker.videoQuality = .typeMedium
        let delegate = RootVideoCameraDelegate { url in
            videoCameraDelegate = nil
            onPick(url)
        }
        videoCameraDelegate = delegate
        picker.delegate = delegate
        host.present(picker, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
            ?? scenes.flatMap(\.windows).first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}

@MainActor
private final class RootPhotoPickerDelegate: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate, PHPickerViewControllerDelegate {
    private let onPick: (UIImage?) -> Void

    init(onPick: @escaping (UIImage?) -> Void) {
        self.onPick = onPick
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true) { self.onPick(nil) }
    }

    func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        let image = info[.originalImage] as? UIImage
        picker.dismiss(animated: true) { self.onPick(image) }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider,
              provider.canLoadObject(ofClass: UIImage.self) else {
            onPick(nil)
            return
        }
        provider.loadObject(ofClass: UIImage.self) { object, _ in
            let image = object as? UIImage
            DispatchQueue.main.async { self.onPick(image) }
        }
    }
}

@MainActor
private final class RootVideoPickerDelegate: NSObject, PHPickerViewControllerDelegate {
    private let onPick: (URL?) -> Void

    init(onPick: @escaping (URL?) -> Void) {
        self.onPick = onPick
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else {
            onPick(nil)
            return
        }
        let movieType = UTType.movie.identifier
        guard provider.hasItemConformingToTypeIdentifier(movieType) else {
            onPick(nil)
            return
        }
        provider.loadFileRepresentation(forTypeIdentifier: movieType) { url, _ in
            guard let url else {
                DispatchQueue.main.async { self.onPick(nil) }
                return
            }
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("healthfit-picked-\(UUID().uuidString).\(url.pathExtension)")
            try? FileManager.default.removeItem(at: temp)
            do {
                try FileManager.default.copyItem(at: url, to: temp)
                DispatchQueue.main.async { self.onPick(temp) }
            } catch {
                DispatchQueue.main.async { self.onPick(nil) }
            }
        }
    }
}

@MainActor
private final class RootVideoCameraDelegate: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    private let onPick: (URL?) -> Void

    init(onPick: @escaping (URL?) -> Void) {
        self.onPick = onPick
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        picker.dismiss(animated: true) { self.onPick(nil) }
    }

    func imagePickerController(
        _ picker: UIImagePickerController,
        didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
        let url = info[.mediaURL] as? URL
        picker.dismiss(animated: true) { self.onPick(url) }
    }
}

/// PHPicker nativo — abre rápido e evita travamentos do PhotosPicker dentro de List.
struct LibraryImagePicker: UIViewControllerRepresentable {
    var onPick: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .images
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .compatible

        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (UIImage?) -> Void

        init(onPick: @escaping (UIImage?) -> Void) {
            self.onPick = onPick
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider else {
                DispatchQueue.main.async { self.onPick(nil) }
                return
            }

            let onPick = self.onPick
            if provider.canLoadObject(ofClass: UIImage.self) {
                provider.loadObject(ofClass: UIImage.self) { object, _ in
                    if let image = object as? UIImage {
                        DispatchQueue.main.async { onPick(image) }
                    } else {
                        Self.loadImageData(from: provider, onPick: onPick)
                    }
                }
            } else {
                Self.loadImageData(from: provider, onPick: onPick)
            }
        }

        private static func loadImageData(
            from provider: NSItemProvider,
            onPick: @escaping (UIImage?) -> Void
        ) {
            let typeIds = [UTType.image.identifier, UTType.jpeg.identifier, UTType.heic.identifier, UTType.png.identifier]
            guard let typeId = typeIds.first(where: { provider.hasItemConformingToTypeIdentifier($0) }) else {
                DispatchQueue.main.async { onPick(nil) }
                return
            }
            provider.loadDataRepresentation(forTypeIdentifier: typeId) { data, _ in
                let image = data.flatMap(UIImage.init(data:))
                DispatchQueue.main.async { onPick(image) }
            }
        }
    }
}

/// Câmera via UIImagePickerController (indisponível no Simulator sem hardware).
struct CameraImagePicker: UIViewControllerRepresentable {
    var onPick: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.allowsEditing = false
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPick: (UIImage?) -> Void

        init(onPick: @escaping (UIImage?) -> Void) {
            self.onPick = onPick
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onPick(nil)
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            let image = info[.originalImage] as? UIImage
            onPick(image)
        }
    }
}

/// PHPicker de vídeo da galeria — grava cópia temporária para compartilhar.
struct LibraryVideoPicker: UIViewControllerRepresentable {
    var onPick: (URL?) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var configuration = PHPickerConfiguration(photoLibrary: .shared())
        configuration.filter = .videos
        configuration.selectionLimit = 1
        configuration.preferredAssetRepresentationMode = .current

        let picker = PHPickerViewController(configuration: configuration)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: (URL?) -> Void

        init(onPick: @escaping (URL?) -> Void) {
            self.onPick = onPick
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard let provider = results.first?.itemProvider else {
                DispatchQueue.main.async { self.onPick(nil) }
                return
            }

            let movieType = UTType.movie.identifier
            guard provider.hasItemConformingToTypeIdentifier(movieType) else {
                DispatchQueue.main.async { self.onPick(nil) }
                return
            }

            let onPick = self.onPick
            provider.loadFileRepresentation(forTypeIdentifier: movieType) { url, _ in
                guard let url else {
                    DispatchQueue.main.async { onPick(nil) }
                    return
                }
                let copied = Self.copyToTemporaryURL(source: url)
                DispatchQueue.main.async { onPick(copied) }
            }
        }

        private static func copyToTemporaryURL(source: URL) -> URL? {
            let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("HealthFitWorkout-\(UUID().uuidString).\(ext)")
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.copyItem(at: source, to: dest)
                return dest
            } catch {
                return nil
            }
        }
    }
}

/// Câmera em modo vídeo (quando o hardware permite).
struct CameraVideoPicker: UIViewControllerRepresentable {
    var onPick: (URL?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.movie.identifier]
        picker.videoQuality = .typeHigh
        picker.allowsEditing = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onPick: (URL?) -> Void

        init(onPick: @escaping (URL?) -> Void) {
            self.onPick = onPick
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onPick(nil)
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            guard let source = info[.mediaURL] as? URL else {
                onPick(nil)
                return
            }
            let ext = source.pathExtension.isEmpty ? "mov" : source.pathExtension
            let dest = FileManager.default.temporaryDirectory
                .appendingPathComponent("HealthFitWorkout-\(UUID().uuidString).\(ext)")
            try? FileManager.default.removeItem(at: dest)
            do {
                try FileManager.default.copyItem(at: source, to: dest)
                onPick(dest)
            } catch {
                onPick(source)
            }
        }
    }
}
