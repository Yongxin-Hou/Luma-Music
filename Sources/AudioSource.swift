import Foundation
import AVFoundation
import UniformTypeIdentifiers

struct AudioSource {
    let player: AVAudioPlayer
    let fileExtension: String
    let detectedType: UTType?

    /// Normal files stay URL-backed. When the suffix is wrong, the URL can
    /// override even an explicit AVAudioPlayer type hint. In that case, let
    /// Core Audio inspect the bytes without exposing the misleading URL.
    static func open(_ url: URL) throws -> AudioSource {
        let suffix = url.pathExtension.lowercased()
        if let normal = try? AVAudioPlayer(contentsOf: url), normal.duration > 0 {
            return AudioSource(player: normal, fileExtension: suffix, detectedType: nil)
        }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let detected = detect(bytes)
        let hint = detected.flatMap { UTType(filenameExtension:$0) }
        let player = try AVAudioPlayer(data: bytes, fileTypeHint: hint?.identifier)
        guard player.duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return AudioSource(player:player, fileExtension:detected ?? suffix, detectedType:hint)
    }

    private static func detect(_ data:Data) -> String? {
        if data.starts(with:"fLaC".utf8) { return "flac" }
        if data.starts(with:"RIFF".utf8), data.dropFirst(8).starts(with:"WAVE".utf8) { return "wav" }
        if data.starts(with:"FORM".utf8), data.dropFirst(8).starts(with:"AIFF".utf8) { return "aiff" }
        if data.dropFirst(4).starts(with:"ftyp".utf8) { return "m4a" }
        if data.count > 2, data[0] == 0xff, data[1] & 0xe6 == 0xe2 { return "mp3" }
        // ID3 may also precede AAC and FLAC. Avoid imposing a format on it.
        return nil
    }
}
