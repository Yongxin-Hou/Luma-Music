import AppKit
import AVFoundation

@MainActor
enum FolderTests {
    // Deliberately omit all fields introduced after the original release.
    private struct LegacyLibrary: Encodable {
        let tracks: [Track]
        let currentID: UUID
    }

    private static func wait(_ operation: String, until ready: () -> Bool) async throws {
        for _ in 0..<250 {
            if ready() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw NSError(domain: "FolderTests timed out during \(operation)", code: 1)
    }

    private static func silence(at url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 176400)!
        buffer.frameLength = buffer.frameCapacity
        buffer.floatChannelData![0].initialize(repeating: 0, count: Int(buffer.frameLength))
        try file.write(from: buffer)
    }

    static func run() async throws {
        let fm = FileManager.default
        let suite = "luma.folders.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(0.0, forKey: "volume")
        defaults.set(false, forKey: "desktopOn")
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(suite, isDirectory: true)
        defer {
            try? fm.removeItem(at: root)
            defaults.removePersistentDomain(forName: suite)
        }
        let album = root.appendingPathComponent("甲/收藏", isDirectory: true)
        let nested = album.appendingPathComponent("子目录", isDirectory: true)
        let other = root.appendingPathComponent("乙/收藏", isDirectory: true)
        let empty = root.appendingPathComponent("待添加", isDirectory: true)
        for directory in [nested, other, empty] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let first = album.appendingPathComponent("01.wav")
        let second = nested.appendingPathComponent("02.wav")
        let third = other.appendingPathComponent("01.wav")
        let manual = root.appendingPathComponent("手动匹配.lrc")
        let sidecar = nested.appendingPathComponent("02.lrc")
        let text = "[00:00.00]第一句\n[00:03.00]第二句"
        try silence(at: first)
        try fm.copyItem(at: first, to: second)
        try fm.copyItem(at: first, to: third)
        try text.write(to: manual, atomically: true, encoding: .utf8)
        try text.write(to: sidecar, atomically: true, encoding: .utf8)
        let legacy = Track(url: first, lyricURL: manual, offset: 0.3)
        let snapshot = LegacyLibrary(tracks: [legacy], currentID: legacy.id)
        try JSONEncoder().encode(snapshot).write(to: root.appendingPathComponent("library.json"))

        let p = Player(directory: root, defaults: defaults)
        try await wait("old library") { p.lyrics != nil }
        precondition(p.track == legacy && !p.playing)
        precondition(p.folders.contains { $0.url?.path == album.path && $0.trackIDs == [legacy.id] })
        p.importFiles([album, second])
        p.importFiles([album, other, empty])
        try await wait("queued imports") { !p.importing }
        precondition(p.library.tracks.count == 3 && p.track == legacy)
        precondition(p.folders.filter { $0.url?.path == album.path }.count == 1)
        let source = p.folders.first { $0.url?.path == album.path }!
        let different = p.folders.first { $0.url?.path == other.path }!
        let blank = p.folders.first { $0.url?.path == empty.path }!
        precondition(source.id != different.id && blank.trackIDs.isEmpty)
        precondition(source.canRescan && !source.isCustom)
        let local = p.library.tracks.first { $0.url == second }!
        let outside = p.library.tracks.first { $0.url == third }!
        precondition(local.lyricURL == sidecar && source.trackIDs == [legacy.id, local.id])

        let mix = p.createFolder("  Mix  ")!
        precondition(p.selectedFolder?.name == "Mix" && p.visibleTracks.isEmpty)
        precondition(p.createFolder("mix") == nil && p.createFolder("  ") == nil)
        precondition(p.renameFolder(mix, to: "晚间"))
        p.addTracks([legacy.id, outside.id, legacy.id], to: mix)
        p.addTrack(outside.id, to: mix)
        precondition(p.visibleTracks.map(\.id) == [legacy.id, outside.id])
        let spare = p.createFolder("候选")!
        precondition(!p.renameFolder(spare, to: "晚间"))
        p.importFiles([second], into: spare)
        try await wait("grouping an existing file") { !p.importing }
        precondition(p.folders.first { $0.id == spare }?.trackIDs == [local.id])
        p.removeTrack(local.id, from: spare)
        precondition(p.library.tracks.count == 3)

        // Browsing another folder must not redirect next/previous or automatic advance.
        p.playFolder(mix)
        try await wait("play folder") { p.playing }
        precondition(p.library.currentID == legacy.id && p.queueFolderID == mix)
        p.browseFolder(source.id)
        precondition(p.visibleTracks.map(\.id) == source.trackIDs)
        p.step(1)
        try await wait("skip a song outside queue") { p.playing && p.library.currentID == outside.id }
        p.mode = .random // In a two-song folder this must choose the other song.
        p.step(1)
        try await wait("random within folder") { p.playing && p.library.currentID == legacy.id }
        p.step(-1)
        try await wait("folder history") { p.playing && p.library.currentID == outside.id }
        p.mode = .repeatAll
        p.step(1, automatic: true)
        try await wait("repeat folder") { p.playing && p.library.currentID == legacy.id }
        p.pause()
        precondition(p.selectedFolderID == source.id && p.queueFolderID == mix)
        p.shutdown()

        let restored = Player(directory: root, defaults: defaults)
        defer { restored.shutdown() }
        try await wait("restore") { restored.lyrics != nil }
        precondition(restored.track == legacy && !restored.playing)
        precondition(restored.selectedFolderID == source.id && restored.queueFolderID == mix)
        precondition(restored.folders.first { $0.id == mix }?.name == "晚间")
        precondition(restored.folders.first { $0.id == spare }?.trackIDs.isEmpty == true)
        precondition(restored.folders.first { $0.id == blank.id }?.canRescan == true)
        restored.select(legacy.id, play: true)
        try await wait("switch queue on the same song") { restored.playing }
        precondition(restored.queueFolderID == source.id)
        restored.pause()
        let newSong = empty.appendingPathComponent("新增.wav")
        try fm.copyItem(at: first, to: newSong)
        restored.rescanFolder(blank.id)
        try await wait("scan a previously empty folder") { !restored.importing }
        precondition(restored.folders.first { $0.id == blank.id }?.trackIDs.count == 1)
        restored.rescanFolder(blank.id)
        try await wait("repeat scan") { !restored.importing }
        precondition(restored.library.tracks.count == 4 && restored.track == legacy)
        restored.removeFolder(spare)
        precondition(restored.library.tracks.count == 4 && !restored.folders.contains { $0.id == spare })
        restored.removeFolder(source.id)
        precondition(Set(restored.library.tracks.map(\.url)) == [third, newSong])
        precondition(restored.folders.first { $0.id == mix }?.trackIDs == [outside.id])
        restored.removeFolder(mix)
        precondition(restored.library.tracks.count == 2 && !restored.folders.contains { $0.id == mix })
        for file in [first, second, third, newSong, manual, sidecar] {
            precondition(fm.fileExists(atPath: file.path), "Library removal must preserve files")
        }
        print("FolderTests passed")
    }
}
