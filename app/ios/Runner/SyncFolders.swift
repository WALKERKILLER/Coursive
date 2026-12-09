import Foundation

// Keep the coordinated directory open until the Go transport closes its os.Root.
final class SyncFolders {
    static let shared = SyncFolders()
    private let lock = NSLock()
    private var leases = [String: DispatchSemaphore]()

    func remember(_ url: URL) throws -> String {
        guard url.startAccessingSecurityScopedResource() else { throw NativeFailure.invalid("请重新授权同步目录") }
        defer { url.stopAccessingSecurityScopedResource() }
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        let id = UUID().uuidString
        UserDefaults.standard.set(data, forKey: "coursive.sync." + id)
        return "bookmark:\(id)/\(url.lastPathComponent)"
    }

    func acquire(_ handle: String) throws -> [String: Any] {
        guard handle.hasPrefix("bookmark:"), let raw = handle.dropFirst(9).split(separator: "/").first,
              let id = UUID(uuidString: String(raw)),
              let data = UserDefaults.standard.data(forKey: "coursive.sync." + id.uuidString) else {
            throw NativeFailure.invalid("请重新选择同步目录")
        }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        guard !stale, url.startAccessingSecurityScopedResource() else { throw NativeFailure.invalid("同步目录授权已失效，请重新选择") }
        let ready = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let lease = UUID().uuidString
        var coordinated: URL?
        var problem: NSError?
        DispatchQueue.global(qos: .utility).async {
            defer { url.stopAccessingSecurityScopedResource() }
            let coordinator = NSFileCoordinator()
            coordinator.coordinate(writingItemAt: url, options: .forMerging, error: &problem) { location in
                coordinated = location
                ready.signal()
                release.wait()
            }
            if coordinated == nil { ready.signal() }
        }
        ready.wait()
        guard let location = coordinated else { throw problem ?? NativeFailure.invalid("无法协调同步目录") }
        lock.lock()
        leases[lease] = release
        lock.unlock()
        return ["path": location.path, "lease": lease]
    }

    func release(_ id: String) {
        lock.lock()
        let lease = leases.removeValue(forKey: id)
        lock.unlock()
        lease?.signal()
    }
}
