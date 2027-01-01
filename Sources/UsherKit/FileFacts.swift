import Foundation
import PDFKit
import UniformTypeIdentifiers

public enum FileKind: String, Codable, Sendable, CaseIterable {
    case pdf, image, document, spreadsheet, presentation, archive, installer, audio, video, other

    public init(fileExtension: String) {
        let ext = fileExtension.lowercased()
        let type = UTType(filenameExtension: ext)
        func conforms(_ types: UTType...) -> Bool { types.contains { type?.conforms(to: $0) == true } }
        self = if ["dmg", "pkg", "mpkg", "iso"].contains(ext) { .installer }
        else if conforms(.pdf) { .pdf }
        else if conforms(.image) { .image }
        else if conforms(.audio) { .audio }
        else if conforms(.movie, .video) { .video }
        else if conforms(.spreadsheet) || ["csv", "tsv", "numbers", "ods"].contains(ext) { .spreadsheet }
        else if conforms(.presentation) || ["key", "odp"].contains(ext) { .presentation }
        else if ["zip", "gz", "tgz", "tar", "bz2", "xz", "7z", "rar"].contains(ext) || conforms(.archive) { .archive }
        else if ["doc", "docx", "pages", "odt", "epub"].contains(ext) || conforms(.text, .rtfd) { .document }
        else { .other }
    }
}

/// What Usher knows about a file, taken at one moment.
public struct FileFacts: Sendable {
    /// Stays the same when the file is renamed or moved on the same disk, and
    /// after `track` also when an app saves it again.
    public var id: String
    public var url: URL
    public var size: Int64
    public var created: Date
    public var modified: Date
    public var added: Date
    public var tags: [String]
    /// Where a download came from.
    public var sources: [String]
    /// In iCloud only; reading the contents would download it.
    public var isInCloudOnly: Bool
    /// The text inside. Empty for a file without text, nil when it cannot be read right now.
    public var contents: @Sendable () -> String?
    /// What Claude found in it, for the rule that has the file now.
    public var details: [Detail: String] = [:]

    public init(id: String, url: URL, size: Int64 = 0, created: Date = .now, modified: Date = .now, added: Date = .now,
                tags: [String] = [], sources: [String] = [], isInCloudOnly: Bool = false,
                contents: @escaping @Sendable () -> String? = { "" }) {
        self.id = id
        self.url = url
        self.size = size
        self.created = created
        self.modified = modified
        self.added = added
        self.tags = tags
        self.sources = sources
        self.isInCloudOnly = isInCloudOnly
        self.contents = contents
    }

    public var fileName: String { url.lastPathComponent }
    public var baseName: String { url.deletingPathExtension().lastPathComponent }
    public var fileExtension: String { url.pathExtension }
    public var kind: FileKind { FileKind(fileExtension: fileExtension) }

    /// nil for anything but a plain, visible file.
    public init?(at url: URL) {
        // A fresh URL: a URL keeps the values it has read before.
        let url = URL(fileURLWithPath: url.path)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isHiddenKey, .fileSizeKey, .creationDateKey,
                                         .contentModificationDateKey, .addedToDirectoryDateKey, .tagNamesKey]
        var info = stat()
        guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true, values.isHidden != true,
              lstat(url.path, &info) == 0, let id = Self.identifier(of: url) else { return nil }
        let created = values.creationDate ?? .now
        let isInCloudOnly = info.st_flags & UInt32(SF_DATALESS) != 0
        self.init(
            id: id, url: url, size: Int64(values.fileSize ?? 0), created: created,
            modified: values.contentModificationDate ?? created,
            // Not every disk keeps the date added. The last change of name or place comes closest.
            added: values.addedToDirectoryDate ?? Date(timeIntervalSince1970: TimeInterval(info.st_ctimespec.tv_sec)),
            tags: values.tagNames ?? [], sources: Self.downloadSources(of: url), isInCloudOnly: isInCloudOnly,
            contents: { isInCloudOnly ? nil : FileText.read(url) })
    }

    /// The disk plus the document number, or the inode for a file that has none.
    public static func identifier(of url: URL) -> String? {
        let url = URL(fileURLWithPath: url.path)
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return nil }
        let values = try? url.resourceValues(forKeys: [.volumeUUIDStringKey, .documentIdentifierKey])
        let disk = values?.volumeUUIDString ?? "dev\(info.st_dev)"
        if let document = values?.documentIdentifier, document != 0 { return "\(disk):d\(document)" }
        return "\(disk):i\(info.st_ino)"
    }

    /// Asks macOS for a document number. Apps save by putting a new file in place
    /// of the old one, which changes the inode but not this number. Without it, a
    /// file would count as new after every save and go through its rules again.
    public static func track(_ url: URL) -> String? {
        var info = stat()
        if lstat(url.path, &info) == 0, info.st_flags & UInt32(UF_TRACKED) == 0 {
            _ = chflags(url.path, info.st_flags | UInt32(UF_TRACKED))
        }
        return identifier(of: url)
    }

    private static func downloadSources(of url: URL) -> [String] {
        guard let data = ExtendedAttribute.read("com.apple.metadata:kMDItemWhereFroms", at: url.path),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { return [] }
        return list.filter { !$0.isEmpty }
    }
}

enum ExtendedAttribute {
    static func read(_ name: String, at path: String) -> Data? {
        let size = getxattr(path, name, nil, 0, 0, 0)
        guard size >= 0 else { return nil }
        var data = Data(count: size)
        let count = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, size, 0, 0) }
        return count >= 0 ? data.prefix(count) : nil
    }

    /// Writes the value, or removes the attribute for nil.
    static func write(_ data: Data?, _ name: String, at path: String) {
        guard let data else { removexattr(path, name, 0); return }
        _ = data.withUnsafeBytes { setxattr(path, name, $0.baseAddress, data.count, 0, 0) }
    }
}

/// Reads the text in PDF and plain text files, on this Mac.
enum FileText {
    static let longest = 200_000

    static func read(_ url: URL) -> String? {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .pdf) == true {
            guard let pdf = PDFDocument(url: url), !pdf.isLocked else { return nil }
            var text = ""
            for index in 0..<pdf.pageCount where text.count < longest {
                text += (pdf.page(at: index)?.string ?? "") + "\n"
            }
            return text
        }
        guard type?.conforms(to: .text) == true else { return "" }
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: longest) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
