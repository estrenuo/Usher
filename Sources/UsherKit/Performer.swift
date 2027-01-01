import Foundation

/// One thing that was done to a file, with what is needed to undo it.
public enum Step: Codable, Sendable, Hashable {
    case moved(from: String, to: String, madeFolders: [String])
    case copied(to: String, copy: Stamp?, madeFolders: [String])
    case tagged(added: [String], before: Data?)
    case trashed(from: String, to: String)

    /// Recognizes a copy nobody has touched.
    public struct Stamp: Codable, Sendable, Hashable {
        var size: Int64
        var modified: Date
    }
}

public enum Problem: Error, Codable, Sendable, Hashable {
    case folderMissing(String), fileMissing, noAccess(String), changedSince, noName, other(String)

    init(_ error: any Error, path: String) {
        let error = error as NSError
        let posix = (error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? (error.domain == NSPOSIXErrorDomain ? error.code : 0)
        self = [Int(EACCES), Int(EPERM)].contains(posix)
            || [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(error.code) && error.domain == NSCocoaErrorDomain
            ? .noAccess(path) : .other(error.localizedDescription)
    }
}

/// Carries out the actions of a rule. A rehearsal takes the same path through
/// the code but only remembers which names it would take and free, so the
/// preview cannot say something else than the real run does.
public struct Performer {
    public let isRehearsal: Bool
    private var taken: Set<String> = []
    private var freed: Set<String> = []
    private let files = FileManager.default

    public init(isRehearsal: Bool) { self.isRehearsal = isRehearsal }

    /// Runs the actions in order and updates the facts. `steps` holds what was
    /// done, also when a later action fails.
    public mutating func perform(_ actions: [Action], on facts: inout FileFacts, steps: inout [Step]) throws(Problem) {
        if !isRehearsal {
            guard FileFacts.identifier(of: facts.url) == facts.id, let id = FileFacts.track(facts.url) else { throw .fileMissing }
            facts.id = id
        }
        for action in actions {
            guard isRehearsal || FileFacts.identifier(of: facts.url) == facts.id else { throw .fileMissing }
            switch action.kind {
            case .move:
                let (folder, made) = try destination(of: action, for: facts)
                guard folder.standardizedFileURL.path != facts.url.deletingLastPathComponent().standardizedFileURL.path else { continue }
                try move(&facts, to: folder, name: facts.fileName, made: made, steps: &steps)
            case .rename:
                guard let name = Pattern.fileName(action.text, for: facts) else { throw .noName }
                guard name != facts.fileName else { continue }
                try move(&facts, to: facts.url.deletingLastPathComponent(), name: name, made: [], steps: &steps)
            case .copy:
                let (folder, made) = try destination(of: action, for: facts)
                let source = facts.url
                let target = try place(facts.fileName, in: folder, replacing: nil) { target throws(Problem) in
                    do { try FileManager.default.copyItem(at: source, to: target) } catch { throw Problem(error, path: target.path) }
                }
                steps.append(.copied(to: target.path, copy: isRehearsal ? nil : Self.stamp(target), madeFolders: made))
            case .addTags:
                let new = action.tagNames.filter { name in
                    !facts.tags.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
                }
                guard !new.isEmpty else { continue }
                let before = ExtendedAttribute.read(Self.tagAttribute, at: facts.url.path)
                if !isRehearsal { try Self.setTags(facts.tags + new, at: facts.url) }
                facts.tags += new
                steps.append(.tagged(added: new, before: before))
            case .trash:
                let from = facts.url
                var result: NSURL?
                if !isRehearsal {
                    do { try files.trashItem(at: from, resultingItemURL: &result) } catch { throw Problem(error, path: from.path) }
                }
                note(freed: from)
                facts.url = (result as URL?) ?? from
                steps.append(.trashed(from: from.path, to: facts.url.path))
            }
            // Another disk gives the file a new number.
            if !isRehearsal, let id = FileFacts.track(facts.url) { facts.id = id }
            if action.kind == .trash { return }
        }
    }

    // MARK: Places

    /// The folder the user chose has to exist: a disk that is not connected must
    /// not turn into a new folder with the same name. Subfolders are made.
    private mutating func destination(of action: Action, for facts: FileFacts) throws(Problem) -> (URL, [String]) {
        var folder = URL(fileURLWithPath: action.folder, isDirectory: true)
        guard isFolder(folder) else { throw .folderMissing(action.folder) }
        var made: [String] = []
        for name in Pattern.subfolders(action.text, for: facts) {
            folder.append(path: name, directoryHint: .isDirectory)
            if isFolder(folder) { continue }
            if !isRehearsal {
                do { try files.createDirectory(at: folder, withIntermediateDirectories: false) } catch { throw Problem(error, path: folder.path) }
            }
            made.append(folder.path)
        }
        return (folder, made)
    }

    private mutating func move(_ facts: inout FileFacts, to folder: URL, name: String, made: [String], steps: inout [Step]) throws(Problem) {
        let source = facts.url
        let target = try place(name, in: folder, replacing: source) { target throws(Problem) in try Self.rename(source, to: target) }
        note(freed: source)
        facts.url = target
        steps.append(.moved(from: source.path, to: target.path, madeFolders: made))
    }

    /// Finds a free name ("Report 2.pdf") and puts the file there.
    private mutating func place(_ name: String, in folder: URL, replacing source: URL?,
                                _ work: (URL) throws(Problem) -> Void) throws(Problem) -> URL {
        let wanted = URL(fileURLWithPath: name)
        for number in 1...9_999 {
            let name = number == 1 ? name : Pattern.join(wanted.deletingPathExtension().lastPathComponent, wanted.pathExtension, number: number)
            let target = folder.appending(path: name, directoryHint: .notDirectory)
            // Changing only capitals: the name that is "taken" is the file itself.
            let isItself = source.map { Self.key($0) == Self.key(target) } ?? false
            guard isItself || !exists(target) else { continue }
            if !isRehearsal { try work(target) }
            taken.insert(Self.key(target))
            freed.remove(Self.key(target))
            return target
        }
        throw .other("No free name for \(name)")
    }

    private func exists(_ url: URL) -> Bool {
        let key = Self.key(url)
        if isRehearsal, taken.contains(key) { return true }
        if isRehearsal, freed.contains(key) { return false }
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    private mutating func note(freed url: URL) {
        taken.remove(Self.key(url))
        freed.insert(Self.key(url))
    }

    private func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return files.fileExists(atPath: url.path, isDirectory: &folder) && folder.boolValue
    }

    private static func key(_ url: URL) -> String { url.path.precomposedStringWithCanonicalMapping.lowercased() }

    /// Moves without ever replacing a file that appeared in the meantime.
    static func rename(_ source: URL, to target: URL) throws(Problem) {
        let onlyCapitals = key(source) == key(target)
        if renamex_np(source.path, target.path, onlyCapitals ? 0 : UInt32(RENAME_EXCL)) == 0 { return }
        let code = errno
        guard code == EXDEV || code == ENOTSUP else {
            throw Problem(NSError(domain: NSPOSIXErrorDomain, code: Int(code)), path: target.path)
        }
        // Another disk, or one that cannot rename exclusively. moveItem refuses an existing target too.
        do { try FileManager.default.moveItem(at: source, to: target) } catch { throw Problem(error, path: target.path) }
    }

    static func stamp(_ url: URL) -> Step.Stamp? {
        guard let facts = FileFacts(at: url) else { return nil }
        return Step.Stamp(size: facts.size, modified: facts.modified)
    }

    // MARK: Tags

    static let tagAttribute = "com.apple.metadata:_kMDItemUserTags"

    static func setTags(_ tags: [String], at url: URL) throws(Problem) {
        do { try (URL(fileURLWithPath: url.path) as NSURL).setResourceValue(tags, forKey: .tagNamesKey) } catch { throw Problem(error, path: url.path) }
    }
}

/// Puts a file back the way it was.
public enum Undo {
    public struct Result: Sendable {
        public var url: URL
        public var id: String
        /// Copies that were changed since, and so were left where they are.
        public var keptCopies: [String] = []
    }

    public static func run(_ steps: [Step], at finalPath: String, id: String) throws(Problem) -> Result {
        var url = URL(fileURLWithPath: finalPath)
        guard let current = FileFacts.identifier(of: url) else { throw .fileMissing }
        guard current == id else { throw .changedSince }
        var kept: [String] = []
        for step in steps.reversed() {
            switch step {
            case .moved(let from, _, let made):
                url = try putBack(url, to: from)
                removeEmpty(made)
            case .trashed(let from, _):
                url = try putBack(url, to: from)
            case .tagged(let added, let before):
                let now = (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.tagNamesKey]).tagNames) ?? []
                let left = now.filter { !added.contains($0) }
                try Performer.setTags(left, at: url)
                // Brings back the exact colors, when nobody changed the tags since.
                if let before, Set(left) == Set(names(in: before)) { ExtendedAttribute.write(before, Performer.tagAttribute, at: url.path) }
            case .copied(let to, let stamp, let made):
                let copy = URL(fileURLWithPath: to)
                guard FileManager.default.fileExists(atPath: to) else { continue }
                guard let stamp, Performer.stamp(copy) == stamp else { kept.append(to); continue }
                do { try FileManager.default.trashItem(at: copy, resultingItemURL: nil) } catch { throw Problem(error, path: to) }
                removeEmpty(made)
            }
        }
        return Result(url: url, id: FileFacts.track(url) ?? id, keptCopies: kept)
    }

    private static func putBack(_ url: URL, to path: String) throws(Problem) -> URL {
        let home = URL(fileURLWithPath: path)
        let folder = home.deletingLastPathComponent()
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch { throw Problem(error, path: folder.path) }
        for number in 1...9_999 {
            let name = number == 1 ? home.lastPathComponent
                : Pattern.join(home.deletingPathExtension().lastPathComponent, home.pathExtension, number: number)
            let target = folder.appending(path: name, directoryHint: .notDirectory)
            let isItself = target.path.lowercased() == url.path.lowercased()
            if !isItself, FileManager.default.fileExists(atPath: target.path) { continue }
            try Performer.rename(url, to: target)
            return target
        }
        throw .other("No free name for \(home.lastPathComponent)")
    }

    /// Only folders Usher made itself, and only when nothing is in them.
    private static func removeEmpty(_ folders: [String]) {
        for folder in folders.reversed() { rmdir(folder) }
    }

    private static func names(in attribute: Data) -> [String] {
        let list = (try? PropertyListSerialization.propertyList(from: attribute, format: nil)) as? [String] ?? []
        return list.map { String($0.split(separator: "\n", maxSplits: 1).first ?? "") }
    }
}
