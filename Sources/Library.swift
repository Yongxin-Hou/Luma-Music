import Foundation

struct Track: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let url: URL
    var lyricURL: URL?
    var offset: Double
    var title: String { url.deletingPathExtension().lastPathComponent }

    init(id: UUID = UUID(), url: URL, lyricURL: URL? = nil, offset: Double = 0) {
        self.id = id
        self.url = url
        self.lyricURL = lyricURL
        self.offset = offset
    }
}

/// A sidebar entry. Local entries are projections of the current track paths.
/// Custom folders store references and an order, never copies of the media.
struct MusicFolder: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let url: URL?
    let trackIDs: [UUID]
    let canRescan: Bool
    var isCustom: Bool { url == nil }
    static func localID(_ directory: URL) -> String { "local:" + directory.path }
}

struct SavedFolder: Codable, Sendable {
    let id: String
    var name: String
    var trackIDs: [UUID] = []
}

struct ImportReport: Sendable {
    let roots: [URL]
    let imported: [UUID]  // Includes previously imported tracks, for adding to a custom folder.
    let added: [UUID]
    let updated: [UUID]
    let unpaired: [URL]
    let skipped: Int
}

struct Library: Codable, Sendable {
    var tracks: [Track] = []
    var currentID: UUID?
    // These optional keys are absent from 1.0 libraries.
    var roots: [URL]?
    var groups: [SavedFolder]?
    var selectedFolderID: String?
    var queueFolderID: String?
    var readGrants: [String: ReadGrant]?

    static let audioExtensions = ["mp3", "m4a", "aac", "wav", "wave", "flac", "aif", "aiff", "aifc", "caf", "mp4", "m4b"]
    static let lyricExtensions = ["lrc", "txt"]

    static func load(from url: URL) throws -> Library {
        guard FileManager.default.fileExists(atPath: url.path) else { return Library() }
        var result = try JSONDecoder().decode(Library.self, from: Data(contentsOf: url))
        let ids = Set(result.tracks.map(\.id))
        // Avoid ambiguous row identities and dictionary collisions on damaged
        // libraries. The player keeps an unreadable library file untouched.
        guard ids.count == result.tracks.count,
              result.tracks.allSatisfy({ $0.url.isFileURL }),
              (result.roots ?? []).allSatisfy(\.isFileURL) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        if let roots = result.roots {
            var paths = Set<String>()
            result.roots = roots.filter { paths.insert($0.path).inserted }
        }
        if var groups = result.groups {
            var groupIDs = Set<String>()
            for i in groups.indices {
                guard groupIDs.insert(groups[i].id).inserted, !groups[i].id.hasPrefix("local:") else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                var seen = Set<UUID>()
                groups[i].trackIDs.removeAll { !ids.contains($0) || !seen.insert($0).inserted }
            }
            result.groups = groups
        }
        return result
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    mutating func rememberRoots(_ directories: [URL]) {
        guard !directories.isEmpty else { return }
        var seen = Set((roots ?? []).map(\.path))
        roots = (roots ?? []) + directories.filter { seen.insert($0.path).inserted }
    }

    func folders() -> [MusicFolder] {
        let custom = (groups ?? []).map {
            MusicFolder(id: $0.id, name: $0.name, url: nil, trackIDs: $0.trackIDs, canRescan: false)
        }
        // An explicitly selected folder includes subdirectories. Older libraries
        // and individually selected files also get a row for their own directory.
        let registered = roots ?? []
        let paths = Set(registered.map(\.path))
        var locations = registered
        var seen = paths
        var members: [String: [UUID]] = [:]
        var cachedAncestors: [String: [String]] = [:]
        for track in tracks {
            let parent = track.url.deletingLastPathComponent()
            let path = parent.path
            if cachedAncestors[path] == nil {
                var ancestors: [String] = []
                var current = path
                while !current.isEmpty {
                    if paths.contains(current) { ancestors.append(current) }
                    if current == "/" { break }
                    current = (current as NSString).deletingLastPathComponent
                }
                if ancestors.isEmpty {
                    if seen.insert(path).inserted { locations.append(parent) }
                    ancestors.append(path)
                }
                cachedAncestors[path] = ancestors
            }
            for directory in cachedAncestors[path] ?? [] {
                members[directory, default: []].append(track.id)
            }
        }
        let local = locations.sorted(by: fileOrder).map { directory in
            let allowed = hasGrant(for: directory)
            return MusicFolder(id: MusicFolder.localID(directory), name: directory.lastPathComponent,
                               url: directory, trackIDs: members[directory.path] ?? [], canRescan: allowed)
        }
        return custom + local
    }

    @discardableResult
    mutating func appendTracks(_ ids: [UUID], to folderID: String) -> Int {
        guard let i = groups?.firstIndex(where: { $0.id == folderID }),
              let group = groups?[i] else { return 0 }
        let valid = Set(tracks.map(\.id))
        var seen = Set(group.trackIDs)
        let additions = ids.filter { valid.contains($0) && seen.insert($0).inserted }
        groups?[i].trackIDs.append(contentsOf: additions)
        return additions.count
    }

    mutating func add(_ urls: [URL], as originalDirectory: URL? = nil) -> ImportReport {
        var batch = ImportBatch()
        for url in urls { batch.collect(url, as: originalDirectory) }
        rememberRoots(batch.roots)

        let oldCount = tracks.count
        var paths = Dictionary(tracks.map { ($0.url.path, $0.id) }, uniquingKeysWith: { first, _ in first })
        var imported: [UUID] = []
        for url in batch.audio.sorted(by: fileOrder) {
            if let id = paths[url.path] {
                imported.append(id)
                batch.skipped += 1
            } else {
                let track = Track(url: url)
                tracks.append(track)
                paths[url.path] = track.id
                imported.append(track.id)
            }
        }

        let byTitle = Dictionary(grouping: tracks.indices) { stem(tracks[$0].url) }
        var matches: [Int: [URL]] = [:]
        for file in batch.lyrics {
            guard let sameName = byTitle[stem(file)] else { continue }
            // Prefer a shared directory. If the lyrics came from elsewhere, avoid
            // guessing between identically named songs from unrelated albums.
            var targets = sameName.filter { directory(tracks[$0].url) == directory(file) }
            if targets.isEmpty {
                let incoming = sameName.filter { batch.audio.contains(tracks[$0].url) }
                let possible = incoming.isEmpty ? sameName : incoming
                guard possible.count == 1 else { continue }
                targets = possible
            }
            for index in targets {
                if tracks[index].lyricURL == nil || batch.explicitLyrics.contains(file) {
                    matches[index, default: []].append(file)
                }
            }
        }

        var updated: [UUID] = []
        var unpaired = batch.explicitLyrics
        for index in matches.keys.sorted() {
            let song = tracks[index].url
            let chosen = matches[index]?.min { lhs, rhs in
                func rank(_ url: URL) -> Int {
                    (batch.explicitLyrics.contains(url) ? 0 : 4)
                        + (directory(song) == directory(url) ? 0 : 2)
                        + (url.pathExtension.lowercased() == "lrc" ? 0 : 1)
                }
                let a = rank(lhs), b = rank(rhs)
                return a == b ? fileOrder(lhs, rhs) : a < b
            }
            guard let chosen else { continue }
            unpaired.remove(chosen)
            if tracks[index].lyricURL != chosen {
                tracks[index].lyricURL = chosen
                tracks[index].offset = 0
            }
            // Re-selecting the same lyric file may mean it was edited on disk.
            if index < oldCount { updated.append(tracks[index].id) }
        }

        return ImportReport(roots: batch.roots, imported: imported, added: tracks.dropFirst(oldCount).map(\.id),
                            updated: updated, unpaired: unpaired.sorted(by: fileOrder),
                            skipped: batch.skipped)
    }
}

private func fileOrder(_ a: URL, _ b: URL) -> Bool {
    let result = a.path.localizedStandardCompare(b.path)
    return result == .orderedSame ? a.path < b.path : result == .orderedAscending
}

private func stem(_ file: URL) -> String {
    file.deletingPathExtension().lastPathComponent.folding(options: .caseInsensitive, locale: nil)
}

private func directory(_ file: URL) -> String { file.deletingLastPathComponent().path }

private struct ImportBatch {
    var roots: [URL] = []
    var audio: Set<URL> = []
    var lyrics: Set<URL> = []
    var explicitLyrics: Set<URL> = []
    var skipped = 0

    mutating func collect(_ input: URL, as originalDirectory: URL?) {
        guard input.isFileURL else { skipped += 1; return }
        let root = input.standardizedFileURL.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        guard let values = try? root.resourceValues(forKeys: keys) else { skipped += 1; return }
        if values.isRegularFile == true {
            guard originalDirectory == nil else { skipped += 1; return }
            addFile(root, explicit: true)
            return
        }
        guard values.isDirectory == true, values.isPackage != true else { skipped += 1; return }

        var errors = 0
        let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) { _, _ in
            errors += 1
            return true
        }
        guard let files else { skipped += 1; return }
        let savedRoot = originalDirectory ?? root
        roots.append(savedRoot)
        let moved = savedRoot.path != root.path
        let depth = root.pathComponents.count
        for case let file as URL in files {
            guard let info = try? file.resourceValues(forKeys: keys) else { errors += 1; continue }
            // Directory enumeration never follows links. Avoid importing links
            // as extra tracks and avoid treating packages as media.
            if info.isRegularFile == true, info.isSymbolicLink != true, info.isPackage != true {
                // Bookmarks follow a moved directory. Keep the original logical
                // path so a rescan reuses song IDs, offsets and group memberships.
                let path = moved ? file.pathComponents.dropFirst(depth).reduce(savedRoot) {
                    $0.appendingPathComponent($1, isDirectory: false)
                } : file.standardizedFileURL
                addFile(path, explicit: false)
            }
        }
        skipped += errors
    }

    private mutating func addFile(_ url: URL, explicit: Bool) {
        let ext = url.pathExtension.lowercased()
        if Library.audioExtensions.contains(ext) {
            if !audio.insert(url).inserted && explicit { skipped += 1 }
        } else if Library.lyricExtensions.contains(ext) {
            lyrics.insert(url)
            if explicit { explicitLyrics.insert(url) }
        } else if explicit {
            skipped += 1
        }
    }
}
