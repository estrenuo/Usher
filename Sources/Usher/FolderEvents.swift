import CoreServices
import Foundation

/// Tells when something changes in a set of folders, through FSEvents.
final class FolderEvents {
    private var stream: FSEventStreamRef?
    private let onChange: ([String]) -> Void

    init(paths: [String], onChange: @escaping ([String]) -> Void) {
        self.onChange = onChange
        guard !paths.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot
        stream = FSEventStreamCreate(nil, Self.callback, &context, paths as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, FSEventStreamCreateFlags(flags))
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        FSEventStreamStart(stream)
    }

    /// The stream delivers on the main queue, so hopping to the main actor is free.
    private nonisolated static let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
        guard let info else { return }
        let changed = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String] ?? []
        nonisolated(unsafe) let pointer = info
        MainActor.assumeIsolated { Unmanaged<FolderEvents>.fromOpaque(pointer).takeUnretainedValue().onChange(changed) }
    }

    /// Call before letting go: the stream holds a plain pointer to this object.
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
