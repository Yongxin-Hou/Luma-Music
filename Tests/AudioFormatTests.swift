import Foundation
import AppKit
import AVFoundation

/// All inputs are generated from silent frames. No user files are opened.
enum AudioFormatTests {
    static func silentMP3() -> Data {
        // MPEG-1 Layer III, 128 kbps, 44.1 kHz. Zero main_data and side info.
        let packet = Data([0xff,0xfb,0x90,0]) + Data(count:413)
        var bytes = Data()
        for _ in 0..<160 { bytes.append(packet) }
        return bytes
    }
    static func silentFLAC(_ file:URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate:48000,channels:2)!
        let settings:[String:Any] = [
            AVFormatIDKey: kAudioFormatFLAC,
            AVSampleRateKey: 48000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitDepthHintKey: 16
        ]
        let out = try AVAudioFile(forWriting:file,settings:settings)
        let b = AVAudioPCMBuffer(pcmFormat:format,frameCapacity:192000)!
        b.frameLength = b.frameCapacity
        for channel in 0..<2 { b.floatChannelData![channel].initialize(repeating:0,count:Int(b.frameLength)) }
        try out.write(from:b)
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default
        let suite = "luma.formats.\(UUID())"
        let defaults = UserDefaults(suiteName:suite)!
        defaults.set(0.0,forKey:"volume")
        defaults.set(false,forKey:"desktopOn")
        let dir = fm.temporaryDirectory.appendingPathComponent(suite,isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:dir); defaults.removePersistentDomain(forName:suite) }
        let correct = dir.appendingPathComponent("01.MP3")
        let incorrect = dir.appendingPathComponent("02.mp3")
        let native = dir.appendingPathComponent("03.flac")
        try silentMP3().write(to:correct)
        try silentFLAC(native)
        try fm.copyItem(at:native,to:incorrect)
        for file in [correct,incorrect,native] {
            try "[00:00.00]第一句\n[00:02.00]第二句".write(to:file.deletingPathExtension().appendingPathExtension("lrc"),atomically:true,encoding:.utf8)
        }
        let p = Player(directory:dir,defaults:defaults)
        defer { p.shutdown() }
        p.importFiles([dir])
        try await SandboxTests.wait { !p.importing }
        precondition(p.library.tracks.count == 3)
        for (i,song) in p.library.tracks.enumerated() {
            p.select(song.id,play:false)
            try await SandboxTests.wait { (p.lyrics != nil && p.duration > 0) || p.audioIssue != nil }
            precondition(p.lyrics != nil && p.audioIssue == nil)
            precondition(p.format(of:song) == (i == 0 ? "MP3" : "FLAC"))
            precondition((3.9...4.3).contains(p.duration))
            p.togglePlayback()
            try await SandboxTests.wait { p.clock.seconds >= 0.15 }
            precondition(p.playing && p.clock.seconds >= 0.15 && p.clock.frame.current == "第一句" && p.clock.frame.next == "第二句")
            p.seek(2.4)
            try await SandboxTests.wait { p.clock.seconds > 2.45 }
            precondition(p.clock.seconds > 2.45 && p.clock.frame.current == "第二句")
            p.pause()
            print(song.url.lastPathComponent,"->",p.format(of:song),p.duration,"sec. Import, playback, seek, lyrics and pause passed")
        }
        precondition(fm.contentsEqual(atPath:native.path,andPath:incorrect.path))
    }
}
