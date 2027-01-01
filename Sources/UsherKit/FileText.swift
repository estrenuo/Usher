import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

/// Reads the text in PDF, plain text and image files, on this Mac.
enum FileText {
    static let longest = 200_000
    /// Recognizing text takes about a second a page, and the first pages tell what a scan is.
    static let mostScannedPages = 5
    /// Longest side of a picture in pixels. Enough for small print on a page.
    private static let pictureSize = 2_600

    /// Empty for a file without text, nil when it cannot be read right now.
    static func read(_ url: URL) -> String? {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return "" }
        if type.conforms(to: .pdf) { return pdf(url) }
        if type.conforms(to: .text) { return plain(url) }
        if type.conforms(to: .image) { return image(url) }
        return ""
    }

    private static func plain(_ url: URL) -> String? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: longest) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// A page without text of its own is a scan, and is read as a picture.
    private static func pdf(_ url: URL) -> String? {
        guard let pdf = PDFDocument(url: url), !pdf.isLocked else { return nil }
        var text = "", scanned = 0
        for index in 0..<pdf.pageCount where text.count < longest {
            guard let page = pdf.page(at: index) else { continue }
            var part = page.string ?? ""
            if part.allSatisfy(\.isWhitespace), scanned < mostScannedPages {
                scanned += 1
                let side = CGFloat(pictureSize)
                if let picture = page.thumbnail(of: CGSize(width: side, height: side), for: .cropBox).cgImage(forProposedRect: nil, context: nil, hints: nil) {
                    guard let found = recognize(picture) else { return nil }
                    part = found
                }
            }
            text += part + "\n"
        }
        return text
    }

    private static func image(_ url: URL) -> String? {
        guard FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        // Turned the right way up, and not larger than needed.
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pictureSize]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return "" }
        return recognize(picture)
    }

    /// Apple's own text recognition. Nothing leaves this Mac.
    private static func recognize(_ picture: CGImage) -> String? {
        // Vision refuses a picture this small, and there is nothing to read in it.
        guard picture.width > 16, picture.height > 16 else { return "" }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(cgImage: picture).perform([request]) } catch { return nil }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }
}
