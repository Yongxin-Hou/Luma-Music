import AppKit
import Foundation
import AVFoundation

/// All fixtures are generated in a disposable directory. No external songs
/// are opened and this test does not use the real player's preference domain.
enum SandboxTests {
    @MainActor static func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw NSError(domain:"Timeout",code:1)
    }
    static func silentFile(_ file:URL) throws {
        let f = AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
        let out = try AVAudioFile(forWriting:file,settings:f.settings)
        let b = AVAudioPCMBuffer(pcmFormat:f,frameCapacity:176400)!
        b.frameLength = b.frameCapacity
        b.floatChannelData![0].initialize(repeating:0,count:Int(b.frameLength))
        try out.write(from:b)
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("luma-tests-\(UUID())",isDirectory:true)
        let music = root.appendingPathComponent("本地曲目",isDirectory:true)
        let name = "sandbox-tests-\(UUID())"
        let defaults = UserDefaults(suiteName:name)!
        defaults.set(0.0,forKey:"volume")
        defaults.set(false,forKey:"desktopOn")
        try fm.createDirectory(at:music,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root); defaults.removePersistentDomain(forName:name) }
        let audio = music.appendingPathComponent("演示.wav")
        let lyric = music.appendingPathComponent("演示.lrc")
        let other = root.appendingPathComponent("新版.txt")
        try silentFile(audio)
        try "[00:00.00]测试第一句\n[00:02.00]测试第二句".write(to:lyric,atomically:true,encoding:.utf8)
        try "甲\n乙".write(to:other,atomically:true,encoding:.utf8)

        let previous = try JSONDecoder().decode(Library.self,from:Data(#"{"tracks":[]}"#.utf8))
        precondition(previous.readGrants == nil)
        let single = Player(directory:root,defaults:defaults)
        single.importFiles([audio])
        try await wait { !single.importing && single.duration > 0 }
        precondition(single.track?.lyricURL == nil, "no probing sibling files in the sandbox")
        precondition(single.library.readGrants?.count == 1, "save chosen file permission")
        single.attach(other,to:single.track!.id)
        try await wait { single.lyrics?.precision == .estimated }
        precondition(single.library.readGrants?.count == 2)
        single.attach(nil,to:single.track!.id)
        precondition(single.library.readGrants?.count == 1)
        single.remove(single.track!.id)
        precondition(single.library.readGrants?.isEmpty == true)
        single.importFiles([audio,lyric])
        try await wait { single.lyrics?.precision == .line }
        precondition(single.library.readGrants?.count == 2)
        single.remove(single.track!.id)
        single.importFiles([music])
        try await wait { single.lyrics?.precision == .line }
        precondition(single.library.readGrants?.count == 1)
        let id = single.track!.id
        single.adjust(0.1)
        single.shutdown()

        let b = Player(directory:root,defaults:defaults)
        try await wait { b.lyrics?.precision == .line && b.duration > 0 }
        precondition(b.track?.offset == 0.1 && b.track?.id == id)
        let url = b.track!.url
        let lease = b.library.lease(url).value
        precondition(lease.url.standardizedFileURL.path == url.standardizedFileURL.path)
        b.togglePlayback()
        try await wait { b.playing && b.clock.seconds > 0.1 }
        b.seek(2.2)
        precondition(b.clock.frame.current == "测试第二句" && b.clock.frame.next.isEmpty)
        b.pause()
        b.remove(id)
        b.shutdown()
        precondition(b.library.readGrants?.isEmpty == true && fm.fileExists(atPath:audio.path))
        let changedURL = root.appendingPathComponent("Reopened")
        var renamed = Library()
        let names = Library.captureGrants([music])
        _ = renamed.add([music])
        renamed.mergeGrants(names)
        try fm.moveItem(at:music,to:changedURL)
        let moved = renamed.lease(renamed.tracks[0].url)
        precondition(fm.isReadableFile(atPath:moved.value.url.path),"folder rename should resolve")
        print("File/folder selection, reloading, lyric association, deletion, playback and bookmark relocation verified")
    }
}
