import Foundation

enum LyricsTests {
    static func close(_ actual: Double, _ expected: Double, line: UInt = #line) {
        precondition(abs(actual - expected) < 0.000001, "line \(line): expected \(expected), got \(actual)")
    }

    static func run() throws {
        let raw = """
        [ar:Artist]
        [ti:Title]
        [00:08.000][00:14.000] repeated
        [00:02.5] first
        [00:05.50]
        [00:14]translation
        [00:08]
        [OFFset:+500]
        """
        let lrc = Lyrics.parse(raw, duration: 18)
        precondition(lrc.precision == .line)
        precondition(lrc.lines.map(\.text) == ["first", "repeated", "repeated"])
        precondition(lrc.index(at: 1.99) == nil && lrc.nextIndex(after: 1.99) == 0)
        precondition(lrc.index(at: 2) == 0 && lrc.nextIndex(after: 2) == 1)
        close(lrc.lines[0].fill(at: 3.5), 0.5)
        precondition(lrc.index(at: 5) == nil && lrc.nextIndex(after: 5) == 1)
        precondition(lrc.index(at: 13.5) == 2 && lrc.nextIndex(after: 13.5) == nil)
        precondition(lrc.index(at: 18) == nil)
        precondition(lrc.index(at: 8.5) == 1)
        close(lrc.lines[2].end, 18)
        close(lrc.lines[1].fill(at: -3), 0)
        close(lrc.lines[1].fill(at: 55), 1)

        let karaoke = Lyrics.parse("""
        [00:01][00:11]<00:02.00>😊<00:03.00>你<00:05.5>好<00:06.5>
        [00:20]a[00:21]bc[00:24]
        <00:25>e\u{301}<00:26>x<00:27>
        """, duration: 32)
        precondition(karaoke.precision == .word)
        precondition(karaoke.lines.map(\.text) == ["😊你好", "😊你好", "abc", "e\u{301}x"])
        close(karaoke.lines[0].fill(at: 1.9), 0)
        close(karaoke.lines[0].fill(at: 2.5), 1.0 / 6)
        close(karaoke.lines[0].fill(at: 3), 1.0 / 3)
        close(karaoke.lines[0].fill(at: 4.25), 0.5)
        close(karaoke.lines[0].fill(at: 6.5), 1)
        precondition(karaoke.index(at: 6.5) == nil)
        close(karaoke.lines[1].fill(at: 15.5), 2.0 / 3)
        close(karaoke.lines[1].end, 16.5)
        close(karaoke.lines[2].fill(at: 21), 1.0 / 3)
        close(karaoke.lines[2].fill(at: 22.5), 2.0 / 3)
        close(karaoke.lines[2].end, 24)
        close(karaoke.lines[3].fill(at: 26), 0.5)

        let plain = Lyrics.parse("\u{feff}  明亮\r\n\r\n  星光  \r\n  ", duration: 10)
        precondition(plain.precision == .estimated)
        precondition(plain.lines.map(\.text) == ["明亮", "星光"])
        close(plain.lines[1].start, 5)
        close(plain.lines[1].fill(at: 7.5), 0.5)
        let negative = Lyrics.parse("[offset:-500]\n[00:00.100]x", duration: 0)
        close(negative.lines[0].start, 0.6)
        let advanced = Lyrics.parse("[offset:500]\n[00:00]x\n[00:02]y", duration: 10)
        close(advanced.lines[0].fill(at: 0), 0.25)
        let variants = Lyrics.parse("[1:03:02.500]x\n[00:02:30]y\n[00:04,500]z", duration: 4_000)
        close(variants.lines[0].start, 2.3)
        close(variants.lines[1].start, 4.5)
        close(variants.lines[2].start, 3_782.5)
        let empty = Lyrics.parse("[ti:Title]\n[00:00]\n\n", duration: .nan)
        precondition(empty.lines.isEmpty && empty.index(at: 0) == nil)
        let invalid = Lyrics.parse("[bad:x]\n[xx:00]bad\n[00:02.3]hi<00:01.5>!<00:00>\n[99:59]late", duration: 8)
        precondition(invalid.lines.count == 1 && invalid.lines[0].text == "hi!")
        close(invalid.lines[0].fill(at: 4.2), 1.0 / 3)

        let encoded = "[00:00.00]中文"
        for encoding: String.Encoding in [.utf8, .utf16, .utf16LittleEndian, .utf16BigEndian] {
            let value = try Lyrics.decode(encoded.data(using: encoding)!)
            precondition(value == encoded)
        }
        let bom = try Lyrics.decode(Data([0xef, 0xbb, 0xbf]) + Data(encoded.utf8))
        precondition(bom == encoded)
        let gb = try Lyrics.decode(Data([0xd6, 0xd0, 0xce, 0xc4]))
        precondition(gb == "中文")
        do {
            _ = try Lyrics.decode(Data([0x00, 0x00, 0x00]))
            preconditionFailure("binary data should fail decoding")
        } catch {}
        print("Lyrics tests passed")
    }
}
