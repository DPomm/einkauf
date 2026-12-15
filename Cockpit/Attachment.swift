import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// Build 19: Foto oder PDF an einen Todoist-Kommentar hängen.
// Ablauf: Auswahl → (Foto verkleinern) → Upload über /uploads → note_add mit file_attachment.
// Grenzen (Todoist Gratis): höchstens 5 MB je Datei, ein Anhang je Kommentar.

/// Antwort von Todoist auf POST /uploads.
struct UploadedFile {
    let url: String
    let name: String
    let size: Int
    let type: String
}

/// Ein Anhang, der mit dem nächsten Kommentar gesendet wird.
/// Klasse, damit nach einem erfolgreichen Upload der Ergebnis-Stand (`uploaded`) am Anhang bleibt:
/// Klappt danach nur der Kommentar nicht, lädt ein zweiter Versuch nicht noch einmal hoch.
final class PendingAttachment: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let mime: String
    let data: Data
    let thumbnail: UIImage?
    var uploaded: UploadedFile?

    init(name: String, mime: String, data: Data, thumbnail: UIImage?) {
        self.name = name
        self.mime = mime
        self.data = data
        self.thumbnail = thumbnail
    }

    static func == (lhs: PendingAttachment, rhs: PendingAttachment) -> Bool { lhs.id == rhs.id }

    var isPDF: Bool { mime == "application/pdf" }

    /// z. B. „Foto · 1,2 MB“.
    var detail: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        return (isPDF ? "PDF" : "Foto") + " · " + size
    }
}

enum AttachmentError: Error {
    case tooLarge
    case unreadable

    var text: String {
        switch self {
        case .tooLarge: return "Die Datei ist zu groß. Todoist (Gratis) nimmt höchstens 5 MB je Anhang."
        case .unreadable: return "Die Datei konnte nicht gelesen werden."
        }
    }
}

enum AttachmentPrep {
    /// Todoist Gratis: 5 MB je Datei. Bewusst dezimal gerechnet, dann passt es in beiden Fällen.
    static let limit = 5_000_000
    /// Längste Seite eines Fotos nach dem Verkleinern (in Pixeln).
    static let maxSide: CGFloat = 2000

    /// Foto verkleinern (längste Seite höchstens 2000 px) und als JPEG packen.
    /// Bleibt es über der Grenze, sinkt die Qualität schrittweise.
    static func photo(_ image: UIImage) throws -> PendingAttachment {
        let size = image.size
        guard size.width > 0, size.height > 0 else { throw AttachmentError.unreadable }
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // Das Neuzeichnen übernimmt auch die Drehung des Fotos.
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        var data: Data?
        for quality in [0.8, 0.65, 0.5, 0.35] as [CGFloat] {
            if let candidate = resized.jpegData(compressionQuality: quality), candidate.count <= limit {
                data = candidate
                break
            }
        }
        guard let data else { throw AttachmentError.tooLarge }
        let thumbSide: CGFloat = 120
        let thumbScale = thumbSide / max(target.width, target.height)
        let thumbSize = CGSize(width: max(1, (target.width * thumbScale).rounded()),
                               height: max(1, (target.height * thumbScale).rounded()))
        let thumb = UIGraphicsImageRenderer(size: thumbSize, format: format).image { _ in
            resized.draw(in: CGRect(origin: .zero, size: thumbSize))
        }
        return PendingAttachment(name: photoName(), mime: "image/jpeg", data: data, thumbnail: thumb)
    }

    /// Foto aus den Rohdaten (Auswahl aus „Fotos“, auch HEIC).
    static func photo(data: Data) throws -> PendingAttachment {
        guard let image = UIImage(data: data) else { throw AttachmentError.unreadable }
        return try photo(image)
    }

    /// PDF aus „Dateien“. Wird unverändert gesendet, deshalb gilt die Grenze für die Originaldatei.
    static func pdf(at url: URL) throws -> PendingAttachment {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { throw AttachmentError.unreadable }
        guard data.count <= limit else { throw AttachmentError.tooLarge }
        var name = url.lastPathComponent
        if name.isEmpty { name = "Dokument.pdf" }
        if !name.lowercased().hasSuffix(".pdf") { name += ".pdf" }
        return PendingAttachment(name: name, mime: "application/pdf", data: data, thumbnail: nil)
    }

    private static func photoName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        return "Foto " + formatter.string(from: Date()) + ".jpg"
    }
}

/// Kamera als Vollbild. Gibt das Foto zurück oder nil bei „Abbrechen“.
struct CameraPicker: UIViewControllerRepresentable {
    /// Wird mit dem Foto (oder nil bei „Abbrechen“) aufgerufen; das Schließen übernimmt der Aufrufer.
    var onImage: (UIImage?) -> Void

    init(onImage: @escaping (UIImage?) -> Void) {
        self.onImage = onImage
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            parent.onImage(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.onImage(nil)
        }
    }
}

/// „Anhängen“-Knopf mit Auswahl (Foto aufnehmen, aus Fotos, PDF aus Dateien) und, sobald etwas gewählt ist,
/// die Zeile mit Vorschau, Name, Größe und „Anhang entfernen“.
struct AttachControl: View {
    @Binding var attachment: PendingAttachment?
    var disabled: Bool = false

    @State private var showCamera = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var photoItem: PhotosPickerItem?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let attachment {
                chip(attachment)
            } else if working {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Wird vorbereitet …").font(.system(size: 14)).foregroundStyle(Theme.muted)
                }
                .frame(minHeight: 44)
            } else {
                Menu {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: { Label("Foto aufnehmen", systemImage: "camera") }
                    }
                    Button { showPhotos = true } label: { Label("Aus Fotos wählen", systemImage: "photo") }
                    Button { showFiles = true } label: { Label("PDF aus Dateien wählen", systemImage: "doc") }
                } label: {
                    Label("Anhängen", systemImage: "paperclip")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.green)
                        .frame(minHeight: 44)
                }
                .disabled(disabled)
            }
            if let problem {
                Text(problem)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.overdue)
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf]) { result in
            switch result {
            case .success(let url):
                prepare { try AttachmentPrep.pdf(at: url) }
            case .failure:
                problem = AttachmentError.unreadable.text
            }
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                showCamera = false
                guard let image else { return }
                prepare { try AttachmentPrep.photo(image) }
            }
            .ignoresSafeArea()
        }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            working = true
            problem = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else {
                    working = false
                    problem = AttachmentError.unreadable.text
                    return
                }
                working = false
                prepare { try AttachmentPrep.photo(data: data) }
            }
        }
    }

    /// Verkleinern und Packen im Hintergrund, damit die Ansicht nicht stockt.
    private func prepare(_ work: @escaping () throws -> PendingAttachment) {
        working = true
        problem = nil
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try work() } }.value
            working = false
            switch result {
            case .success(let prepared):
                attachment = prepared
                UISelectionFeedbackGenerator().selectionChanged()
            case .failure(let error):
                problem = (error as? AttachmentError)?.text ?? AttachmentError.unreadable.text
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
        }
    }

    private func chip(_ item: PendingAttachment) -> some View {
        HStack(spacing: 10) {
            Group {
                if let thumbnail = item.thumbnail {
                    Image(uiImage: thumbnail)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "doc.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.green)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.greenSoft)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            Button {
                attachment = nil
                problem = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Theme.faded)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityLabel("Anhang entfernen")
        }
        .padding(.leading, 8)
        .background(Theme.chip, in: RoundedRectangle(cornerRadius: 10))
    }
}
