import Foundation
import CoreFoundation

enum LyricPrecision: Sendable {
    case word, line, estimated
}

/// A position in the displayed text. Fractions use extended grapheme clusters,
/// so supplementary characters do not count twice.
private struct Cue: Sendable {
    let time: Double
    let fraction: Double
}

struct LyricLine: Sendable {
    let start: Double
    let end: Double
    let text: String
    fileprivate let cues: [Cue]

    fileprivate init(start: Double, end: Double, text: String, cues: [Cue] = []) {
        self.start = start
        self.end = end
        self.text = text
        self.cues = cues
    }

    func fill(at time: Double) -> Double {
        guard time > start else { return 0 }
        guard time < end else { return 1 }
        var left = Cue(time: start, fraction: 0)
        var right = Cue(time: end, fraction: 1)
        for cue in cues {
            if cue.time > time {
                right = cue
                break
            }
            left = cue
        }
        let weight = (time - left.time) / (right.time - left.time)
        return left.fraction + weight * (right.fraction - left.fraction)
    }
}

struct Lyrics: Sendable {
    let lines: [LyricLine]
    let precision: LyricPrecision

    /// The first line strictly after time. Also useful while in an interlude.
    func nextIndex(after time: Double) -> Int? {
        var lower = 0
        var upper = lines.count
        while lower < upper {
            let mid = lower + (upper - lower) / 2
            if lines[mid].start <= time {
                lower = mid + 1
            } else {
                upper = mid
            }
        }
        return lower < lines.count ? lower : nil
    }

    /// Intervals are half-open. Seeking and rewinding need no mutable cursor.
    func index(at time: Double) -> Int? {
        let pos = (nextIndex(after: time) ?? lines.count) - 1
        return pos >= 0 && time < lines[pos].end ? pos : nil
    }

    static func parse(_ text: String, duration: Double) -> Lyrics {
        var parser = LRCParser()
        for row in text.split(whereSeparator: { $0.isNewline }) {
            parser.append(String(row))
        }
        return parser.finish(duration: duration.isFinite && duration > 0 ? duration : nil)
    }

    static func decode(_ data: Data) throws -> String {
        if data.isEmpty { return "" }
        var encodings = [String.Encoding]()
        if data.starts(with: [0xfe, 0xff]) || data.starts(with: [0xff, 0xfe]) {
            encodings = [.utf16]
        } else {
            // ASCII timestamps give a strong byte-order signal in BOM-less UTF-16.
            let sample = data.prefix(1024)
            if data.count.isMultiple(of: 2), sample.contains(0) {
                var even = 0, odd = 0
                for (i, byte) in sample.enumerated() where byte == 0 {
                    if i.isMultiple(of: 2) { even += 1 } else { odd += 1 }
                }
                if odd > 2 * even + 1 { encodings.append(.utf16LittleEndian) }
                if even > 2 * odd + 1 { encodings.append(.utf16BigEndian) }
            }
            let gb = CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)
            )
            encodings.append(contentsOf: [.utf8, String.Encoding(rawValue: gb)])
        }
        for encoding in encodings {
            guard var string = String(data: data, encoding: encoding),
                  !string.utf8.contains(0) else { continue }
            if string.first == "\u{feff}" { string.removeFirst() }
            return string
        }
        throw NSError(domain: "Luma.Lyrics", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "无法读取歌词，请将文件另存为 UTF-8、UTF-16 或 GB18030 编码。"
        ])
    }
}

private struct LRCParser {
    private struct Row {
        let start: Double
        let text: String
        let cues: [Cue] // relative to the first line stamp for repeated verses
    }

    private var offset = 0.0
    private var timed = [Row]()
    private var plain = [String]()

    private static let metadata = try! NSRegularExpression(
        pattern: #"^\[([a-zA-Z][a-zA-Z_0-9-]*):([^\]]*)\]\s*"#
    )
    // Accept standard, enhanced and square-bracket inline stamps. With three
    // colon-separated components, a decimal point distinguishes h:mm:ss.xx.
    private static let stamp = try! NSRegularExpression(
        pattern: #"([\[<])(?:(\d{1,3}):(?=\d{1,2}:\d{1,2}[.,]))?(\d{1,6}):([0-5]?\d)(?:[.,:](\d{1,6}))?([\]>])"#
    )

    mutating func append(_ raw: String) {
        var source = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(["\u{feff}"]))
        while let match = Self.metadata.firstMatch(in: source, range: NSRange(location: 0, length: source.utf16.count)) {
            let utf16 = source as NSString
            if utf16.substring(with: match.range(at: 1)).lowercased() == "offset",
               let ms = Int(utf16.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)) {
                offset = Double(ms) / 1_000
            }
            source = utf16.substring(from: NSMaxRange(match.range))
        }
        guard !source.isEmpty else { return }
        let string = source as NSString
        var starts = [Double]()
        var marks: [(time: Double, count: Int)] = []
        var text = ""
        var count = 0
        var cursor = 0
        let range = NSRange(location: 0, length: string.length)
        for tag in Self.stamp.matches(in: source, range: range) {
            let square = string.substring(with: tag.range(at: 1)) == "["
            guard string.substring(with: tag.range(at: 6)) == (square ? "]" : ">") else { continue }
            func field(_ i: Int) -> String {
                let r = tag.range(at: i)
                return r.location == NSNotFound ? "" : string.substring(with: r)
            }
            guard let minutes = Double(field(3)), let seconds = Double(field(4)) else { continue }
            let hours = Double(field(2)) ?? 0
            let fraction = Double("0." + field(5)) ?? 0
            let time = hours * 3600 + minutes * 60 + seconds + fraction
            var part = string.substring(with: NSRange(location: cursor, length: tag.range.location - cursor))
            cursor = NSMaxRange(tag.range)
            if text.isEmpty { part = String(part.drop(while: { $0.isWhitespace })) }
            text += part
            count += part.count
            if text.isEmpty && marks.isEmpty && (square || starts.isEmpty) {
                starts.append(time)
            } else {
                marks.append((time, count))
            }
        }
        text += string.substring(from: cursor)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = starts.first else {
            if !text.isEmpty { plain.append(text) }
            return
        }
        let length = text.count
        let cues = marks.map {
            Cue(time: $0.time - first, fraction: Double(min(length, $0.count)) / Double(max(1, length)))
        }
        for start in starts {
            timed.append(Row(start: start, text: text, cues: cues))
        }
    }

    func finish(duration: Double?) -> Lyrics {
        guard timed.contains(where: { !$0.text.isEmpty }) else {
            let step = (duration ?? Double(plain.count) * 5) / Double(max(1, plain.count))
            let lines = plain.enumerated().map { i, text in
                LyricLine(start: Double(i) * step, end: Double(i + 1) * step, text: text)
            }
            return Lyrics(lines: lines, precision: .estimated)
        }

        // Preserve blank timestamps as ends. For simultaneous translations,
        // retain the first nonempty rendition so two actual lines stay visible.
        var rows = [Row]()
        for row in timed.sorted(by: { $0.start < $1.start }) {
            if let last = rows.last, last.start == row.start {
                if last.text.isEmpty { rows[rows.count - 1] = row }
            } else {
                rows.append(row)
            }
        }
        var lines = [LyricLine]()
        var precision = LyricPrecision.line
        for (i, row) in rows.enumerated() where !row.text.isEmpty {
            // A positive LRC offset advances the lyrics. Avoid rounding away
            // negative starts, as a song may begin part-way through a line.
            let start = row.start - offset
            var end: Double
            if i + 1 < rows.count {
                end = rows[i + 1].start - offset
            } else {
                end = duration ?? (start + max(5, row.cues.last?.time ?? 0))
            }
            if let duration { end = min(duration, end) }
            guard start < end && end > 0 else { continue }
            var cues = [Cue]()
            for marker in row.cues {
                let time = start + marker.time
                guard time > (cues.last?.time ?? start), time <= end else { continue }
                if marker.fraction >= 1 {
                    end = time
                    break
                }
                if time < end { cues.append(Cue(time: time, fraction: marker.fraction)) }
            }
            if !cues.isEmpty { precision = .word }
            lines.append(LyricLine(start: start, end: end, text: row.text, cues: cues))
        }
        return Lyrics(lines: lines, precision: precision)
    }
}
