import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

struct LyricFrame: Equatable {
    let current: String
    let next: String
    let progress: Double
    static let empty = LyricFrame(current: "", next: "", progress: 0)
    static let sample = LyricFrame(current:"晚风轻轻吹过山海",next:"把落日唱给你听",progress:0.48)
    static func preview(_ time: Double) -> LyricFrame {
        let lines = [sample.current,sample.next,"星光悄悄落在湖面","陪我们听到夜深"]
        let index = Int(time / 4) % lines.count
        return LyricFrame(current:lines[index],next:lines[(index+1)%lines.count],progress:min(1,time.truncatingRemainder(dividingBy:4)/3.8))
    }
}
extension Lyrics {
    func frame(at time: Double) -> LyricFrame {
        let active = index(at: time)
        guard let i = active ?? nextIndex(after: time) else { return .empty }
        return LyricFrame(current:lines[i].text,next:i+1 < lines.count ? lines[i+1].text : "",
                          progress:active == nil ? 0 : lines[i].fill(at: time))
    }
}

@MainActor
final class PlaybackClock: ObservableObject {
    @Published var seconds = 0.0
    @Published var frame = LyricFrame.sample
}
enum QueueMode: Int, CaseIterable {
    case sequential, repeatAll, repeatOne, random
    var icon: String { ["arrow.right.to.line","repeat","repeat.1","shuffle"][rawValue] }
    var title: String { ["顺序播放","列表循环","单曲循环","随机播放"][rawValue] }
}
struct Banner: Identifiable {
    let id = UUID()
    let text: String
    let error: Bool
}

@MainActor
final class Player: NSObject, ObservableObject, AVAudioPlayerDelegate {
    let clock = PlaybackClock()
    private let desktop: DesktopLyrics
    private let defaults: UserDefaults
    private let storage: URL
    private(set) var audio: AVAudioPlayer?
    private var activeSong: MediaLease?
    private func acquire(_ file:URL) -> MediaLease {
        let lease = library.lease(file)
        if let (path,grant) = lease.refreshed {
            library.readGrants?[path] = grant
            save()
        }
        return lease.value
    }
    private var pendingPlay = false
    private var previewStart: TimeInterval?
    private var timer: Timer?
    private var loadToken = UUID()
    private var lyricToken = UUID()
    private var storageOK = true
    private var requestedDesktop = false
    private var recent: [UUID] = []
    @Published private var detectedFormats: [UUID:String] = [:]
    func format(of song:Track) -> String {
        (detectedFormats[song.id] ?? song.url.pathExtension).uppercased()
    }
    private var queuedImports: [[URL]] = []
    @Published private(set) var library = Library()
    @Published private(set) var importing = false
    @Published private(set) var loading = false
    @Published private(set) var playing = false
    @Published private(set) var previewing = false
    @Published private(set) var duration = 0.0
    @Published private(set) var lyrics: Lyrics?
    @Published private(set) var lyricIssue: String?
    @Published private(set) var audioIssue: String?
    @Published private(set) var locked = false
    @Published private(set) var desktopOn: Bool
    @Published private(set) var cover: NSImage?
    @Published private(set) var name: String?
    @Published private(set) var artist: String?
    @Published var banner: Banner?
    @Published var mode: QueueMode { didSet { defaults.set(mode.rawValue,forKey:"mode") } }
    @Published var volume: Double {
        didSet { audio?.volume = Float(volume); defaults.set(volume,forKey:"volume") }
    }
    var track: Track? { library.tracks.first { $0.id == library.currentID } }
    var index: Int? { library.tracks.firstIndex { $0.id == library.currentID } }
    private var lyricOffset = 0.0
    var precision: String {
        switch lyrics?.precision {
        case .word: return "逐字同步"
        case .line: return "逐句同步"
        case .estimated: return "估算时间"
        case nil: return "暂无歌词"
        }
    }
    static var support: URL {
        FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("流光音乐",isDirectory:true)
    }
    init(directory: URL? = nil, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        storage = (directory ?? Self.support).appendingPathComponent("library.json")
        desktopOn = defaults.object(forKey:"desktopOn") as? Bool ?? true
        volume = defaults.object(forKey:"volume") as? Double ?? 0.70
        mode = QueueMode(rawValue:defaults.integer(forKey:"mode")) ?? .sequential
        desktop = DesktopLyrics(defaults:defaults)
        super.init()
        desktop.onHide = { [weak self] in
            if self?.previewing == true { self?.stopPreview() } else { self?.setDesktop(false) }
        }
        desktop.onTogglePlayback = { [weak self] in self?.togglePlayback() }
        desktop.onToggleLock = { [weak self] in self?.toggleLock() }
        do {
            library = try Library.load(from:storage)
            if let initial = track ?? library.tracks.first { select(initial.id, play:false) }
        } catch {
            storageOK = false
            notify("曲库文件无法读取，为保护原文件，本次更改不会保存。",error:true)
        }
    }

    private func save() {
        guard storageOK else { return }
        do { try library.save(to:storage) }
        catch { notify("无法保存曲库，请检查存储空间和权限。",error:true) }
    }
    func notify(_ message:String, error:Bool = false) {
        let notice = Banner(text:message,error:error)
        banner = notice
        DispatchQueue.main.asyncAfter(deadline:.now() + (error ? 6 : 2.8)) { [weak self] in
            if self?.banner?.id == notice.id { self?.banner = nil }
        }
    }

    func openMusic() {
        let panel = NSOpenPanel()
        panel.title = "添加本地音乐"
        panel.prompt = "添加"
        panel.message = "选整个文件夹，或同时选中歌曲和歌词，即可匹配同名 LRC。流光音乐只会读取你选择的文件。"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = (Library.audioExtensions + Library.lyricExtensions).compactMap { UTType(filenameExtension:$0) }
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }
    func openLyrics(for id: UUID? = nil) {
        guard let id = id ?? library.currentID, let song = library.tracks.first(where: { $0.id == id }) else {
            notify("请先添加一首本地歌曲。"); return
        }
        let panel = NSOpenPanel()
        panel.title = "为「\(song.title)」添加歌词"
        panel.prompt = "添加歌词"
        panel.directoryURL = song.url.deletingLastPathComponent()
        panel.message = "支持逐字或逐句 LRC。没有时间戳的 TXT 将按歌曲时长平均分配。"
        panel.allowedContentTypes = Library.lyricExtensions.compactMap { UTType(filenameExtension:$0) }
        if panel.runModal() == .OK, let file = panel.url { attach(file,to:id) }
    }
    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if importing { queuedImports.append(urls); return }
        importing = true
        let original = library
        Task {
            // Access granted by the panel or Finder lasts through the import.
            // Release transient scopes once durable bookmarks have been made.
            let fresh = await Task.detached(priority:.userInitiated) { Library.captureGrants(urls) }.value
            defer { for url in urls { url.stopAccessingSecurityScopedResource() } }
            let (result, report) = await Task.detached(priority:.userInitiated) {
                var result = original
                let report = result.add(urls)
                return (result,report)
            }.value
            if !fresh.isEmpty {
                var grants = library.readGrants ?? [:]
                grants.merge(fresh) { _,new in new }
                library.readGrants = grants
            }
            merge(result,report,original:original)
            importing = false
            if !queuedImports.isEmpty { importFiles(queuedImports.removeFirst()) }
        }
    }
    private func merge(_ result:Library,_ report:ImportReport,original:Library) {
        var changed = Set(report.updated)
        let old = Dictionary(uniqueKeysWithValues:original.tracks.map{ ($0.id,$0) })
        let added = Set(report.added)
        var target = library
        let positions = Dictionary(uniqueKeysWithValues:target.tracks.indices.map { (target.tracks[$0].id,$0) })
        for song in result.tracks {
            if added.contains(song.id) { target.tracks.append(song) }
            else if changed.contains(song.id), let i = positions[song.id], target.tracks[i] == old[song.id] { target.tracks[i] = song }
        }
        var unmatched = report.unpaired.count
        if unmatched == 1, changed.isEmpty, added.count < 2,
           let id = added.first ?? (urlsOnlyLyrics(report) ? original.currentID : nil),
           let i = target.tracks.firstIndex(where: { $0.id == id }),
           added.isEmpty || target.tracks[i].lyricURL == nil {
            target.tracks[i].lyricURL = report.unpaired[0]
            target.tracks[i].offset = 0
            changed.insert(id)
            unmatched = 0
        }
        target.pruneGrants()
        library = target
        save()
        if track == nil, let first = library.tracks.first {
            select(first.id,play:false)
        } else if let id = library.currentID, audioIssue != nil {
            select(id,play:false)
        } else if let id = library.currentID, changed.contains(id) {
            loadLyrics()
        }
        if report.added.isEmpty && report.updated.isEmpty && original.currentID != nil && original.currentID == library.currentID && loading {
            notify("正在重新读取文件。")
            return
        }
        let missing = library.tracks.contains { song in
            guard added.contains(song.id) || changed.contains(song.id) else { return false }
            return !library.hasGrant(for:song.url) || (song.lyricURL.map { !library.hasGrant(for:$0) } ?? false)
        }
        if missing {
            notify("部分文件的授权未能保存。若重启后无法访问，请重新添加所在文件夹。",error:true)
            return
        }
        if unmatched > 0 {
            notify("有 \(unmatched) 份歌词未匹配，请选中歌曲后点「添加歌词」。",error:true)
        } else if !added.isEmpty {
            notify("已添加 \(added.count) 首歌曲")
        } else if !changed.isEmpty {
            notify("已关联 \(changed.count) 份歌词")
        } else {
            notify("没有新增歌曲，请检查格式或是否已在曲库中。")
        }
    }
    private func urlsOnlyLyrics(_ report: ImportReport) -> Bool {
        report.added.isEmpty && report.skipped == 0
    }
    func attach(_ file: URL?, to id: UUID) {
        guard let i = library.tracks.firstIndex(where: { $0.id == id }) else { return }
        defer { file?.stopAccessingSecurityScopedResource() }
        let fresh = Library.captureGrants(file.map { [$0] } ?? [])
        let link = file?.standardizedFileURL.resolvingSymlinksInPath()
        if library.tracks[i].lyricURL != link { library.tracks[i].offset = 0 }
        library.tracks[i].lyricURL = link
        library.mergeGrants(fresh)
        if let link, !library.hasGrant(for:link) { notify("未能保存歌词授权，重启后可能需要重新选择。",error:true) }
        save()
        if id == library.currentID { loadLyrics() }
    }
    func remove(_ id:UUID) {
        guard let i = library.tracks.firstIndex(where: { $0.id == id }) else { return }
        let selected = id == library.currentID
        library.tracks.remove(at:i)
        library.pruneGrants()
        recent.removeAll { $0 == id }
        detectedFormats[id] = nil
        if selected {
            library.currentID = nil
            if library.tracks.isEmpty { reset() }
            else { select(library.tracks[min(i,library.tracks.count-1)].id,play:false) }
        }
        save()
    }
    func clearLibrary() {
        guard !importing, storageOK else { return }
        let alert = NSAlert()
        alert.messageText = "从曲库中移除所有歌曲？"
        alert.informativeText = "这会清除本机曲库、歌词关联、时间偏移和保存的文件访问授权。磁盘上的音乐与歌词原件会保留。"
        alert.addButton(withTitle:"取消")
        alert.addButton(withTitle:"清空曲库")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try Library().save(to:storage)
            library = Library()
            recent.removeAll()
            detectedFormats.removeAll()
            reset()
            notify("已清空曲库和保存的授权。")
        } catch { notify("无法保存更改，已保留原曲库。",error:true) }
    }
    private func reset() {
        audio?.delegate = nil
        audio?.stop()
        audio = nil
        activeSong = nil
        loadToken = UUID()
        lyricToken = UUID()
        previewStart = nil
        previewing = false
        requestedDesktop = false
        pendingPlay = false
        playing = false
        loading = false
        audioIssue = nil
        lyricIssue = nil
        lyrics = nil
        name = nil
        artist = nil
        cover = nil
        duration = 0
        clock.seconds = 0
        lyricOffset = 0
        checkTimer()
        refresh()
    }
    func select(_ id:UUID, play:Bool) {
        guard let selected = library.tracks.first(where: { $0.id == id }) else { return }
        if library.currentID == id, audio != nil || loading {
            if play && !playing { start() }
            return
        }
        reset()
        if id != library.currentID { library.currentID = id; save() }
        pendingPlay = play
        loading = true
        let token = loadToken
        let resource = acquire(selected.url)
        let file = resource.url
        Task {
            defer { withExtendedLifetime(resource) {} }
            do {
                let source = try await Task.detached(priority:.userInitiated) {
                    let source = try AudioSource.open(file)
                    guard source.player.prepareToPlay() else { throw CocoaError(.fileReadCorruptFile) }
                    return source
                }.value
                guard token == loadToken else { return }
                activeSong = resource
                let player = source.player
                if source.fileExtension != file.pathExtension.lowercased() {
                    detectedFormats[id] = source.fileExtension
                } else if detectedFormats[id] != nil {
                    detectedFormats[id] = nil
                }
                loading = false
                player.delegate = self
                player.volume = Float(volume)
                audio = player
                duration = player.duration
                loadLyrics()
                if pendingPlay { start() }
                await readTags(file,token:token,detected:source.detectedType)
            } catch {
                guard token == loadToken else { return }
                loading = false
                pendingPlay = false
                audioIssue = FileManager.default.fileExists(atPath:file.path)
                    ? "无法解码，请检查音频格式或文件权限。"
                    : "音频已移动或授权失效，请重新添加文件或文件夹。"
                refresh()
            }
        }
    }
    private func readTags(_ file:URL,token:UUID,detected:UTType?) async {
        var options: [String:Any] = [:]
        if #available(macOS 14.0, *), let mime = detected?.preferredMIMEType {
            options[AVURLAssetOverrideMIMETypeKey] = mime
        }
        let asset = AVURLAsset(url:file, options:options)
        guard let metadata = try? await asset.load(.commonMetadata), token == loadToken else { return }
        for item in metadata {
            let key = item.commonKey
            if key == .commonKeyArtwork, let data = try? await item.load(.dataValue), token == loadToken {
                if let source = CGImageSourceCreateWithData(data as CFData,nil),
                   let thumbnail = CGImageSourceCreateThumbnailAtIndex(source,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceThumbnailMaxPixelSize:1024,
                    kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) {
                    cover = NSImage(cgImage:thumbnail,size:.zero)
                }
            } else if key == .commonKeyTitle || key == .commonKeyArtist,
                      let value = try? await item.load(.stringValue), token == loadToken, !value.isEmpty {
                if key == .commonKeyTitle { name = value } else { artist = value }
            }
        }
    }
    func loadLyrics() {
        lyricToken = UUID()
        let token = lyricToken
        lyricOffset = track?.offset ?? 0
        lyricIssue = nil
        lyrics = nil
        refresh()
        guard let originalFile = track?.lyricURL, duration > 0 else { return }
        let resource = acquire(originalFile)
        let file = resource.url
        let length = duration
        Task {
            defer { withExtendedLifetime(resource) {} }
            do {
                let parsed = try await Task.detached(priority:.userInitiated) {
                    let fileSize = try file.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
                    guard fileSize <= 4*1024*1024 else { throw CocoaError(.fileReadTooLarge) }
                    let text = try Lyrics.decode(Data(contentsOf:file))
                    return Lyrics.parse(text,duration:length)
                }.value
                guard token == lyricToken else { return }
                if parsed.lines.isEmpty { lyricIssue = "没有可显示的歌词，请检查文本或时间戳。" }
                else { lyrics = parsed }
            } catch {
                guard token == lyricToken else { return }
                lyricIssue = "无法读取歌词，请重新选择 LRC 或 TXT 文件。"
            }
            refresh()
        }
    }
    func adjust(_ amount: Double) {
        guard let i = index else { return }
        let value = amount == 0 ? 0 : ((library.tracks[i].offset + amount) * 10).rounded()/10
        library.tracks[i].offset = value
        lyricOffset = value
        refresh()
        save()
    }
    func setDesktop(_ on:Bool) {
        desktopOn = on
        defaults.set(on,forKey:"desktopOn")
        requestedDesktop = on
        if !on && previewing { stopPreview() }
        else { refresh() }
    }
    func toggleLock() {
        locked.toggle()
        desktop.setLocked(locked)
        notify(locked ? "歌词已锁定，点击主窗口的锁图标可解锁。" : "已解锁，可以拖动桌面歌词。")
    }

    func togglePreview() {
        if previewing { stopPreview(); return }
        guard library.currentID == nil else { return }
        previewStart = ProcessInfo.processInfo.systemUptime
        previewing = true
        checkTimer()
        tick()
    }
    func stopPreview() {
        previewStart = nil
        previewing = false
        checkTimer()
        refresh()
    }
    func togglePlayback() {
        if previewing { stopPreview(); return }
        if library.tracks.isEmpty { openMusic(); return }
        if playing { pause() }
        else if loading { pendingPlay.toggle() }
        else if audio == nil, let id = library.currentID { select(id,play:true) }
        else { start() }
    }
    private func start() {
        guard let audio else { pendingPlay = true; return }
        pendingPlay = false
        if clock.seconds >= duration - 0.005 { audio.currentTime = 0 }
        guard audio.play() else { notify("无法开始播放，请检查音频设备。",error:true); return }
        playing = true
        requestedDesktop = true
        checkTimer()
        tick()
    }
    func pause() {
        pendingPlay = false
        guard let audio else { return }
        audio.pause()
        playing = false
        clock.seconds = audio.currentTime
        checkTimer()
        refresh()
    }
    func seek(_ time: Double) {
        guard let audio, time.isFinite else { return }
        let t = max(0,min(time,duration))
        audio.currentTime = min(t,max(0,duration-0.001))
        clock.seconds = t
        refresh()
    }
    func step(_ direction:Int, automatic:Bool = false) {
        guard let index else { return }
        let list = library.tracks
        if automatic && mode == .sequential && index+1 == list.count {
            playing = false
            clock.seconds = duration
            requestedDesktop = false
            checkTimer()
            refresh()
            return
        }
        var target = (index + direction + list.count) % list.count
        if automatic && mode == .repeatOne { target = index }
        if mode == .random, list.count>1 {
            if direction < 0, let last = recent.popLast(), let i = list.firstIndex(where: { $0.id == last }) {
                target = i
            } else {
                recent.append(list[index].id)
                if recent.count > 100 { recent.removeFirst() }
                target = (index + Int.random(in:1..<list.count)) % list.count
            }
        }
        if target == index, audio != nil { seek(0); start() }
        else { select(list[target].id,play:true) }
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self, self.audio === player, self.playing else { return }
            if flag { self.step(1,automatic:true) }
            else { self.pause(); self.notify("此文件播放中断。",error:true) }
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self, self.audio === player else { return }
            self.pause()
            self.notify("文件解码失败，请检查音频。",error:true)
        }
    }
    private func checkTimer() {
        if playing || previewing {
            guard timer == nil else { return }
            let timer = Timer(timeInterval:1/45.0,target:self,selector:#selector(tick),userInfo:nil,repeats:true)
            timer.tolerance = 0.003
            self.timer = timer
            RunLoop.main.add(timer,forMode:.common)
        } else {
            timer?.invalidate()
            timer = nil
        }
    }
    @objc private func tick() {
        if playing, let audio { clock.seconds = min(duration,max(0,audio.currentTime)) }
        refresh()
    }
    private func refresh() {
        let frame: LyricFrame
        if let previewStart {
            let elapsed = ProcessInfo.processInfo.systemUptime-previewStart
            if elapsed >= 16 { stopPreview(); return }
            frame = .preview(max(0,elapsed))
        } else if library.currentID == nil { frame = .sample }
        else { frame = lyrics?.frame(at:clock.seconds+lyricOffset) ?? .empty }
        if clock.frame != frame { clock.frame = frame }
        let visible = previewing || (desktopOn && requestedDesktop && !frame.current.isEmpty && lyrics != nil)
        if visible { desktop.update(current:frame.current,next:frame.next,progress:frame.progress,playing:playing || previewing) }
        desktop.setVisible(visible)
    }
    func shutdown() {
        timer?.invalidate()
        timer = nil
        audio?.stop()
        audio = nil
        activeSong = nil
        desktop.setVisible(false)
    }
}
