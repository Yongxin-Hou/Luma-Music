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

struct ImportReport: Sendable {
    let added: [UUID]
    let updated: [UUID]
    let unpaired: [URL]
    let skipped: Int
}

struct Library: Codable, Sendable {
    var tracks: [Track] = []
    var currentID: UUID?
    var readGrants: [String: ReadGrant]?

    static let audioExtensions = ["mp3", "m4a", "aac", "wav", "wave", "flac", "aif", "aiff", "aifc", "caf", "mp4", "m4b"]
    static let lyricExtensions = ["lrc", "txt"]

    static func load(from url: URL) throws -> Library {
        guard FileManager.default.fileExists(atPath: url.path) else { return Library() }
        return try JSONDecoder().decode(Library.self, from: Data(contentsOf: url))
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }

    mutating func add(_ urls: [URL]) -> ImportReport {
        var batch = ImportBatch()
        for url in urls { batch.collect(url) }

        let oldCount = tracks.count
        var paths = Set(tracks.map { $0.url.path })
        for url in batch.audio.sorted(by: fileOrder) {
            if paths.insert(url.path).inserted {
                tracks.append(Track(url: url))
            } else {
                batch.skipped += 1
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

        return ImportReport(added: tracks.dropFirst(oldCount).map(\.id),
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
    var audio: Set<URL> = []
    var lyrics: Set<URL> = []
    var explicitLyrics: Set<URL> = []
    var skipped = 0

    mutating func collect(_ input: URL) {
        guard input.isFileURL else { skipped += 1; return }
        let root = input.standardizedFileURL.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
        guard let values = try? root.resourceValues(forKeys: keys) else { skipped += 1; return }
        if values.isRegularFile == true {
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
        for case let file as URL in files {
            guard let info = try? file.resourceValues(forKeys: keys) else { errors += 1; continue }
            // Directory enumeration never follows links. Avoid importing links
            // as extra tracks and avoid treating packages as media.
            if info.isRegularFile == true, info.isSymbolicLink != true, info.isPackage != true {
                addFile(file.standardizedFileURL, explicit: false)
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
