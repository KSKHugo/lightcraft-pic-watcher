import CoreServices
import Darwin
import Foundation
import os

package struct WatchConfiguration: Equatable, Sendable {
    package var watchFolder: URL
    package var targetFolder: URL
    package var filters: FilterSettings
    /// Move the original to the Trash once its copy is verified (never delete it outright).
    package var trashOriginal: Bool
    /// Files that arrived in the watched folder before this moment are left alone.
    package var cutoff: Date
    package var paused: Bool
    /// Look into subfolders too (an unpacked archive, a folder a browser saved into).
    package var includeSubfolders: Bool

    package init(watchFolder: URL, targetFolder: URL, filters: FilterSettings = FilterSettings(),
                 trashOriginal: Bool = false, cutoff: Date, paused: Bool = false, includeSubfolders: Bool = true) {
        self.includeSubfolders = includeSubfolders
        self.watchFolder = watchFolder
        self.targetFolder = targetFolder
        self.filters = filters
        self.trashOriginal = trashOriginal
        self.cutoff = cutoff
        self.paused = paused
    }
}

package enum WatchProblem: Equatable, Sendable {
    case watchFolderUnreadable(String)
    case targetUnreachable
    case targetInsideWatchFolder
}

package enum WatchEvent: Sendable {
    case copying(id: UUID, name: String)
    case copied(id: UUID, name: String, destination: URL, format: String, size: Int64, trashedOriginal: Bool)
    case duplicate(id: UUID, name: String, existing: URL, size: Int64, trashedOriginal: Bool)
    case failed(id: UUID, name: String, reason: String)
    /// The file changed while it was being copied; it is tried again once it has settled.
    case postponed(id: UUID)
    case skipped(name: String, reason: SkipReason)
    /// `nil` when everything works (again).
    case problem(WatchProblem?)
    /// Files that wait: still being written, or held back while paused.
    case waiting(count: Int)
    /// A complete pass over the watched folder.
    case scanned(Date)
}

/// Watches a folder, and on request its subfolders, and copies every new, complete image into
/// the target folder. Runs on its own serial queue; events arrive on that queue.
///
/// FSEvents reports which paths changed; only the folders concerned are listed again. A full
/// pass runs at the start, after a change of settings, when FSEvents asks for one (events were
/// dropped) and every few minutes as a safety net.
package final class WatchEngine: @unchecked Sendable {
    private struct Handled: Hashable {
        var path: String
        var size: Int64
        var modified: Date
    }

    private let queue = DispatchQueue(label: "de.pascalhugo.lightcraftpicwatcher.engine", qos: .utility)
    private let now: @Sendable () -> Date
    private let onEvent: @Sendable (WatchEvent) -> Void
    private let log = Logger(subsystem: "de.pascalhugo.lightcraftpicwatcher", category: "engine")

    private var configuration: WatchConfiguration?
    private var stream: FSEventStreamRef?
    private var streamPath: String?
    private var fastTimer: DispatchSourceTimer?
    private var slowTimer: DispatchSourceTimer?
    private var stability = StabilityTracker()
    private var handled: Set<Handled> = []
    private let duplicates = DuplicateIndex()
    private var problem: WatchProblem?
    private var lastWaiting = -1
    /// When this engine started: files added earlier come from the catch-up.
    private var sessionStart = Date.distantFuture
    private var fullPassDue = true
    /// Folders FSEvents reported, with whether their subfolders need a look as well.
    private var dirtyFolders: [String: Bool] = [:]
    /// Files that wait (still written, paused): looked at again on every pass.
    private var waitingFiles: Set<String> = []

    package init(now: @escaping @Sendable () -> Date = { Date() }, onEvent: @escaping @Sendable (WatchEvent) -> Void) {
        self.now = now
        self.onEvent = onEvent
    }

    deinit {
        stopStream()
        fastTimer?.cancel()
        slowTimer?.cancel()
    }

    /// Starts watching, or applies changed settings.
    package func apply(_ configuration: WatchConfiguration) {
        queue.async { self.applyNow(configuration) }
    }

    package func stop() {
        queue.async {
            self.configuration = nil
            self.stopStream()
            self.fastTimer?.cancel(); self.fastTimer = nil
            self.slowTimer?.cancel(); self.slowTimer = nil
        }
    }

    package func scanSoon() {
        queue.async { self.fullPassDue = true; self.scan() }
    }

    /// For tests: applies settings and runs one full pass, synchronously.
    package func scanForTesting(_ configuration: WatchConfiguration? = nil) {
        queue.sync {
            if let configuration { self.configuration = configuration }
            if self.sessionStart == .distantFuture { self.sessionStart = self.now() }
            self.fullPassDue = true
            self.scan()
        }
    }

    private func applyNow(_ new: WatchConfiguration) {
        let old = configuration
        configuration = new
        if old == nil, sessionStart == .distantFuture { sessionStart = now() }
        if old?.watchFolder != new.watchFolder || stream == nil {
            startStream(new.watchFolder)
        }
        if slowTimer == nil {
            // A safety net: a full pass every two minutes even if no change notice came in.
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 120, repeating: 120, leeway: .seconds(10))
            timer.setEventHandler { [weak self] in self?.fullPassDue = true; self?.scan() }
            timer.resume()
            slowTimer = timer
        }
        fullPassDue = true
        scan()
    }

    // MARK: FSEvents

    private func startStream(_ folder: URL) {
        stopStream()
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let engine = Unmanaged<WatchEngine>.fromOpaque(info).takeUnretainedValue()
            let list = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            engine.received(list, Array(UnsafeBufferPointer(start: flags, count: count)))
        }
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes
                                             | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagWatchRoot)
        guard let stream = FSEventStreamCreate(nil, callback, &context, [folder.path] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.3, flags) else {
            log.error("could not watch the folder")
            return
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
        streamPath = folder.path
    }

    private func stopStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
        streamPath = nil
    }

    /// Runs on `queue` (the stream's dispatch queue).
    private func received(_ paths: [String], _ flags: [FSEventStreamEventFlags]) {
        guard let config = configuration else { return }
        let root = Self.canonical(config.watchFolder)
        let rescan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
                                             | kFSEventStreamEventFlagUserDropped | kFSEventStreamEventFlagKernelDropped)
        let isDirectory = FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir)
        for (path, flag) in zip(paths, flags) {
            if flag & rescan != 0 { fullPassDue = true; continue }
            let path = (path as NSString).standardizingPath
            guard path == root || path.hasPrefix(root + "/") else { continue }
            if flag & isDirectory != 0 {
                // A new or moved-in folder: everything in it is new.
                if path != root { dirtyFolders[path] = true }
                markParent(of: path, root: root)
            } else {
                markParent(of: path, root: root)
            }
        }
        scan()
    }

    private func markParent(of path: String, root: String) {
        let parent = path == root ? root : (path as NSString).deletingLastPathComponent
        if dirtyFolders[parent] == nil { dirtyFolders[parent] = false }
    }

    private static func canonical(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    // MARK: passes

    /// While a file is still being written, a pass every second.
    private func setFastTimer(_ on: Bool) {
        if on, fastTimer == nil {
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + 1, repeating: 1, leeway: .milliseconds(200))
            timer.setEventHandler { [weak self] in self?.scan() }
            timer.resume()
            fastTimer = timer
        } else if !on, let timer = fastTimer {
            timer.cancel()
            fastTimer = nil
        }
    }

    private func report(_ new: WatchProblem?) {
        guard new != problem else { return }
        problem = new
        onEvent(.problem(new))
    }

    private static let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .creationDateKey, .isSymbolicLinkKey]

    /// The entries of a folder, with its subfolders when asked; hidden files and the inside of
    /// packages (an app, a photo library) are left out, links to folders are not followed.
    private func entries(of folder: URL, recursive: Bool) -> [URL] {
        if recursive {
            guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Self.keys,
                                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                                                  errorHandler: { _, _ in true }) else { return [] }
            return enumerator.compactMap { $0 as? URL }
        }
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Self.keys,
                                                              options: [.skipsHiddenFiles, .skipsPackageDescendants])) ?? []
    }

    /// Whether the folder can be listed (macOS refuses it without the user's permission).
    private static func readable(_ folder: URL) -> String? {
        guard let dir = opendir(folder.path) else { return String(cString: strerror(errno)) }
        closedir(dir)
        return nil
    }

    private func scan() {
        guard let config = configuration else { return }
        let root = Self.canonical(config.watchFolder)
        let target = Self.canonical(config.targetFolder)
        if target == root || target.hasPrefix(root + "/") {
            report(.targetInsideWatchFolder)
            setFastTimer(false)
            return
        }
        if let reason = Self.readable(config.watchFolder) {
            report(.watchFolderUnreadable(reason))
            setFastTimer(false)
            fullPassDue = true
            return
        }
        guard targetReachable(config.targetFolder) else {
            report(.targetUnreachable)
            setFastTimer(true)
            return
        }
        report(nil)

        // What to look at in this pass.
        var candidates: [URL] = []
        let wasFullPass = fullPassDue
        if fullPassDue {
            candidates = entries(of: config.watchFolder, recursive: config.includeSubfolders)
            fullPassDue = false
            dirtyFolders = [:]
        } else {
            for (folder, deep) in dirtyFolders {
                if !config.includeSubfolders, folder != root { continue }
                candidates += entries(of: URL(fileURLWithPath: folder, isDirectory: true), recursive: deep && config.includeSubfolders)
            }
            dirtyFolders = [:]
            candidates += waitingFiles.map { URL(fileURLWithPath: $0) }
        }

        var seen: Set<String> = []
        var stillWaiting: Set<String> = []
        let moment = now()
        for url in candidates {
            guard seen.insert(url.path).inserted else { continue }
            let name = url.lastPathComponent
            guard let info = FileProbe.info(url) else { continue }
            let values = try? url.resourceValues(forKeys: Set(Self.keys))
            if !info.isRegularFile {
                // Folders are listed by `entries`; links are never followed.
                if values?.isSymbolicLink == true {
                    let key = Handled(path: url.path, size: info.size, modified: info.modified)
                    if handled.insert(key).inserted { onEvent(.skipped(name: name, reason: .notAFile)) }
                }
                continue
            }
            let added = values?.addedToDirectoryDate ?? values?.creationDate ?? .distantPast
            guard added >= config.cutoff else { continue }
            if PartialDownload.isPartial(name) {
                // A download that stopped long ago (abandoned) is not waited for.
                if moment.timeIntervalSince(info.modified) < 600 { stillWaiting.insert(url.path) }
                continue
            }
            let key = Handled(path: url.path, size: info.size, modified: info.modified)
            if handled.contains(key) { continue }
            if config.paused { stillWaiting.insert(url.path); continue }
            guard stability.isStable(path: url.path, size: info.size, modified: info.modified, now: moment) else {
                stillWaiting.insert(url.path)
                continue
            }
            stability.forget(url.path)
            if process(url, info: info, added: added, config: config) {
                handled.insert(key)
            } else {
                stillWaiting.insert(url.path)
            }
        }
        // A partial download is only looked at again through FSEvents (its final name is a new path).
        waitingFiles = stillWaiting.filter { !PartialDownload.isPartial(($0 as NSString).lastPathComponent) }
        stability.keepOnly(waitingFiles)
        setFastTimer(!waitingFiles.isEmpty && !config.paused)
        let waiting = stillWaiting.count
        if waiting != lastWaiting {
            lastWaiting = waiting
            onEvent(.waiting(count: waiting))
        }
        if wasFullPass || !candidates.isEmpty { onEvent(.scanned(moment)) }
    }

    /// The target folder exists, or can be made inside a folder that exists (an external drive
    /// that is not connected does not count).
    private func targetReachable(_ folder: URL) -> Bool {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory) { return isDirectory.boolValue }
        let parent = folder.deletingLastPathComponent()
        if parent.path.hasPrefix("/Volumes/"), parent.pathComponents.count <= 3 { return false }
        return FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// Returns `false` when the file should be looked at again on a later pass.
    private func process(_ url: URL, info: FileProbe.Info, added: Date, config: WatchConfiguration) -> Bool {
        let name = url.lastPathComponent
        let filters = config.filters
        if filters.onlyDownloaded, !FileProbe.isQuarantined(url) {
            onEvent(.skipped(name: name, reason: .notDownloaded)); return true
        }
        if info.size < filters.minimumBytes {
            onEvent(.skipped(name: name, reason: .tooSmall(info.size))); return true
        }
        guard let header = FileProbe.header(url), let kind = Classification.classify(fileName: name, header: header) else {
            onEvent(.skipped(name: name, reason: .notAnImage)); return true
        }
        guard filters.groups.contains(kind.group) else {
            onEvent(.skipped(name: name, reason: .groupOff(kind.group))); return true
        }

        let id = UUID()
        do {
            let hash = try SafeCopier.sha256(of: url)
            if let existing = duplicates.existingFile(withSHA256: hash, size: info.size, in: config.targetFolder) {
                // Picked up again after a restart (the catch-up overlaps a little): nothing new.
                if added < sessionStart {
                    onEvent(.skipped(name: name, reason: .alreadyCopied)); return true
                }
                let trashed = config.trashOriginal && trash(url)
                onEvent(.duplicate(id: id, name: name, existing: existing, size: info.size, trashedOriginal: trashed))
                return true
            }
            onEvent(.copying(id: id, name: name))
            let fileName = SafeCopier.sanitizedFileName(name, fileExtension: kind.fileExtension)
            let result = try SafeCopier.copy(url, into: config.targetFolder, fileName: fileName)
            duplicates.remember(result.destination, sha256: result.sha256)
            let trashed = config.trashOriginal && trash(url)
            log.info("copied \(name, privacy: .private) to \(result.destination.path, privacy: .private)")
            onEvent(.copied(id: id, name: name, destination: result.destination, format: kind.format.displayName,
                            size: result.size, trashedOriginal: trashed))
            return true
        } catch CopyError.sourceChanged {
            // Still being written after all: wait for it to settle again.
            onEvent(.postponed(id: id))
            return false
        } catch {
            onEvent(.failed(id: id, name: name, reason: String(describing: error)))
            return true
        }
    }

    private func trash(_ url: URL) -> Bool {
        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            return true
        } catch {
            log.error("could not move the original to the Trash: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }
}
