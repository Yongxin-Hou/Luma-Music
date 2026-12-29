import Foundation

/// Save one read-only permission per selected root. A large folder does not
/// require a permanent open scope or a separate bookmark for every song.
struct ReadGrant: Codable, Sendable {
    let bookmark: Data
    let directory: Bool

    init(url: URL) throws {
        directory = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
        bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                        includingResourceValuesForKeys: nil, relativeTo: nil)
    }
}

final class MediaLease: @unchecked Sendable {
    let url: URL
    private let activeRoot: URL?
    let replacement: ReadGrant?

    init(file: URL, originalRoot: URL, grant: ReadGrant) throws {
        var stale = false
        let resolved = try URL(resolvingBookmarkData: grant.bookmark,
                               options: [.withSecurityScope, .withoutUI, .withoutMounting],
                               relativeTo: nil, bookmarkDataIsStale: &stale)
        let active = resolved.startAccessingSecurityScopedResource()
        activeRoot = active ? resolved : nil
        replacement = stale ? try? ReadGrant(url:resolved) : nil
        if grant.directory {
            let suffix = file.standardizedFileURL.pathComponents.dropFirst(originalRoot.pathComponents.count)
            url = suffix.reduce(resolved) { $0.appendingPathComponent($1) }
        } else {
            url = resolved
        }
    }

    /// The original URL can still be available with the user-selected scope
    /// in the current session if the permission could not be persisted.
    init(temporary url: URL) {
        self.url = url
        activeRoot = nil
        replacement = nil
    }
    deinit { activeRoot?.stopAccessingSecurityScopedResource() }
}

extension Library {
    /// Index by the same original path as the playlist. A resolved URL may
    /// subsequently move, e.g. when the user renames a selected folder.
    static func captureGrants(_ urls: [URL]) -> [String: ReadGrant] {
        var result: [String: ReadGrant] = [:]
        for url in urls where url.isFileURL {
            let key = url.standardizedFileURL.resolvingSymlinksInPath().path
            if let grant = try? ReadGrant(url:url) { result[key] = grant }
        }
        return result
    }
    private static func rootPaths(for url: URL) -> [String] {
        let file = url.standardizedFileURL.path as NSString
        var path = file as String
        var paths = [String]()
        while !path.isEmpty {
            paths.append(path)
            if path == "/" { break }
            path = (path as NSString).deletingLastPathComponent
        }
        return paths
    }
    mutating func pruneGrants() {
        guard let old = readGrants, !old.isEmpty else { return }
        var used = Set<String>()
        for root in roots ?? [] {
            for path in Self.rootPaths(for: root) where old[path]?.directory == true { used.insert(path) }
        }
        for song in tracks {
            for url in [song.url,song.lyricURL].compactMap({$0}) {
                for path in Self.rootPaths(for:url) where old[path] != nil { used.insert(path) }
            }
        }
        if used.count != old.count { readGrants = old.filter { used.contains($0.key) } }
    }
    mutating func mergeGrants(_ fresh:[String:ReadGrant]) {
        var all = readGrants ?? [:]
        all.merge(fresh) { _, new in new }
        readGrants = all
        pruneGrants()
    }
    func hasGrant(for url:URL) -> Bool {
        let path = url.standardizedFileURL.path
        return Self.rootPaths(for:url).contains { key in
            guard let grant = readGrants?[key] else { return false }
            return key == path || grant.directory
        }
    }
    /// Only the current song and the brief read of its lyrics need scopes.
    func lease(_ file: URL) -> (value: MediaLease, refreshed: (String, ReadGrant)?) {
        for key in Self.rootPaths(for:file) {
            guard let grant = readGrants?[key], grant.directory || key == file.standardizedFileURL.path,
                  let lease = try? MediaLease(file:file,originalRoot:URL(fileURLWithPath:key,isDirectory:grant.directory),grant:grant),
                  FileManager.default.isReadableFile(atPath:lease.url.path) else { continue }
            return (lease,lease.replacement.map { (key,$0) })
        }
        return (MediaLease(temporary:file),nil)
    }
}
