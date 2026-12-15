import Foundation
import UIKit
import ImageIO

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
        let target = CGSize(width: max(1, (size.width * scale).rounded()),
                            height: max(1, (size.height * scale).rounded()))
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
    /// Liest dabei gleich verkleinert (ImageIO), damit große Fotos wenig Speicher brauchen
    /// (wichtig in der Teilen-Erweiterung) und die Drehung stimmt.
    static func photo(data: Data) throws -> PendingAttachment {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw AttachmentError.unreadable }
        // Kleine Bilder nicht vergrößern.
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? 0
        let side = (width > 0 && height > 0) ? min(Int(maxSide), max(width, height)) : Int(maxSide)
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: side
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw AttachmentError.unreadable
        }
        return try photo(UIImage(cgImage: cgImage))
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
