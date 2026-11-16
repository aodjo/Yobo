import Foundation
import CoreServices
import YoboCore

@MainActor
final class FileSystemWatcher {
    private var stream: FSEventStreamRef?
    var onChange: (([IndexChange], Bool) -> Void)?

    /**
     * Starts native filesystem notifications for the selected search directories.
     *
     * Events arrive on the main queue. Dropped events and changed volume roots ask
     * the caller to rebuild rather than presenting an apparently current index.
     *
     * @param {URL[]} roots - The directories whose descendants should be watched.
     * @returns {Bool} Whether the system accepted and started the event stream.
     * @example
     * let watching = watcher.start(roots: [home])
     */
    func start(roots: [URL]) -> Bool {
        stop()
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let strings = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            var changes: [IndexChange] = []
            var rebuild = false
            for index in 0..<min(count, strings.count) {
                let flag = flags[index]
                if flag & UInt32(kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged) != 0 { rebuild = true }
                let recursive = flag & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagMustScanSubDirs) != 0
                changes.append(IndexChange(url: URL(fileURLWithPath: strings[index]), recursive: recursive))
            }
            MainActor.assumeIsolated {
                Unmanaged<FileSystemWatcher>.fromOpaque(info).takeUnretainedValue().onChange?(changes, rebuild)
            }
        }
        let options = FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let created = FSEventStreamCreate(nil, callback, &context, roots.map(\.path) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.4, options) else { return false }
        stream = created
        FSEventStreamSetDispatchQueue(created, .main)
        guard FSEventStreamStart(created) else { stop(); return false }
        return true
    }

    /**
     * Stops and releases notifications before their unretained owner is destroyed.
     *
     * @returns {Void} No value.
     * @example
     * watcher.stop()
     */
    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}
