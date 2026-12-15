import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

// Build 19: Auswahl und Anzeige des Anhangs (Kamera, Fotos, Dateien). Die Logik steht in Anhang/AttachmentCore.swift.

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
