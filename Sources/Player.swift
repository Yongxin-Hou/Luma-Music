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
    private struct ImportRequest: Sendable {
        let urls: [URL]
        let destination: String?
        let rescan: URL?
        var lease: MediaLease?
    }
    private var queuedImports: [ImportRequest] = []
    private var trackPositions: [UUID: Int] = [:]
    @Published private(set) var folders: [MusicFolder] = []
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
    var track: Track? { index.map { library.tracks[$0] } }
    var index: Int? { library.currentID.flatMap(position) }
    private func position(of id: UUID) -> Int? {
        guard let i = trackPositions[id], library.tracks.indices.contains(i),
              library.tracks[i].id == id else { return nil }
        return i
    }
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
            refreshFolders()
            if let initial = track ?? library.tracks.first { activate(initial.id, play:false) }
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

    var selectedFolderID: String? { library.selectedFolderID }
    var selectedFolder: MusicFolder? { folder(selectedFolderID) }
    var importDestination:String? {
        guard let folder = selectedFolder, folder.isCustom else { return nil }
        return folder.id
    }

    var queueFolderID: String? { library.queueFolderID }
    var visibleTracks: [Track] {
        guard let selectedFolder else { return library.tracks }
        return selectedFolder.trackIDs.compactMap { id in
            position(of: id).map { library.tracks[$0] }
        }
    }
    private func folder(_ id: String?) -> MusicFolder? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }
    private func refreshFolders() {
        // Build these once per edit. Updating the playback clock, volume or
        // lyric timing must not walk the entire library.
        trackPositions = Dictionary(uniqueKeysWithValues: library.tracks.indices.map {
            (library.tracks[$0].id, $0)
        })
        folders = library.folders()
        if selectedFolderID != nil && selectedFolder == nil { library.selectedFolderID = nil }
        if let id = queueFolderID {
            guard let song = library.currentID, folder(id)?.trackIDs.contains(song) == true else {
                setQueue(nil)
                return
            }
        }
    }
    private func setQueue(_ id: String?) {
        guard queueFolderID != id else { return }
        recent.removeAll()
        library.queueFolderID = id
    }
    func browseFolder(_ id: String?) {
        guard id != selectedFolderID, id == nil || folder(id) != nil else { return }
        library.selectedFolderID = id
        save()
    }
    func playFolder(_ id: String?) {
        guard id == nil || folder(id) != nil else { return }
        browseFolder(id)
        let first = id == nil ? library.tracks.first?.id : selectedFolder?.trackIDs.first
        guard let first else { notify("文件夹里还没有歌曲。"); return }
        select(first, play: true)
    }
    private func validName(_ value: String, excluding id: String? = nil) -> String? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { notify("请输入文件夹名称。", error: true); return nil }
        guard !folders.contains(where: {
            $0.isCustom && $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame
        }) else { notify("已有同名文件夹，请换一个名称。", error: true); return nil }
        return name
    }
    @discardableResult func createFolder(_ name: String) -> String? {
        guard let name = validName(name) else { return nil }
        let group = SavedFolder(id: UUID().uuidString, name: name)
        library.groups = (library.groups ?? []) + [group]
        library.selectedFolderID = group.id
        refreshFolders()
        save()
        return group.id
    }
    @discardableResult func renameFolder(_ id: String, to name: String) -> Bool {
        guard let i = library.groups?.firstIndex(where: { $0.id == id }),
              let name = validName(name, excluding: id) else { return false }
        library.groups?[i].name = name
        refreshFolders()
        save()
        return true
    }
    func addTrack(_ trackID: UUID, to folderID: String) {
        addTracks([trackID], to: folderID)
    }
    func addTracks(_ ids: [UUID], to folderID: String) {
        guard let group = folder(folderID), group.isCustom else { return }
        let count = library.appendTracks(ids, to: folderID)
        guard count > 0 else { notify("没有可添加的新歌曲。"); return }
        refreshFolders()
        save()
        notify("已将 \(count) 首歌加入「\(group.name)」")
    }
    func removeTrack(_ trackID: UUID, from folderID: String) {
        guard let i = library.groups?.firstIndex(where: { $0.id == folderID }) else { return }
        library.groups?[i].trackIDs.removeAll { $0 == trackID }
        refreshFolders()
        save()
    }
    func removeFolder(_ id: String) {
        guard let group = folder(id) else { return }
        if let url = group.url {
            guard !importing else { notify("请等导入完成后再移除文件夹。"); return }
            library.roots?.removeAll { $0.path == url.path }
            removeTracks(Set(group.trackIDs))
        } else {
            library.groups?.removeAll { $0.id == id }
            refreshFolders()
            save()
        }
    }
    func revealFile(_ url: URL) {
        let lease = acquire(url)
        withExtendedLifetime(lease) { NSWorkspace.shared.activateFileViewerSelecting([lease.url]) }
    }
    func openFolder() {
        let panel = NSOpenPanel()
        panel.title = "导入本地文件夹"
        panel.prompt = "导入"
        panel.message = "包含所有子文件夹的歌曲，并自动匹配同名歌词。"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { importFiles(panel.urls) }
    }
    func rescanFolder(_ id: String) {
        guard let group = folder(id), let root = group.url else { return }
        if !group.canRescan {
            let panel = NSOpenPanel()
            panel.title = "授权读取「\(group.name)」"
            panel.prompt = "选择文件夹"
            panel.message = "请在访达中选择这个文件夹，以便读取其中新增的音乐。"
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.directoryURL = root
            guard panel.runModal() == .OK, let choice = panel.url else { return }
            guard choice.standardizedFileURL.resolvingSymlinksInPath().path == root.path else {
                choice.stopAccessingSecurityScopedResource()
                notify("请选择原文件夹，或用「导入本地文件夹」添加其他目录。", error: true)
                return
            }
            enqueue(ImportRequest(urls: [choice], destination: nil, rescan: root))
            return
        }
        let lease = acquire(root)
        enqueue(ImportRequest(urls: [lease.url], destination: nil, rescan: root, lease: lease))
    }
    func openMusic(into folderID: String? = nil) {
        let panel = NSOpenPanel()
        panel.title = "添加本地音乐"
        panel.prompt = "添加"
        panel.message = "选整个文件夹，或同时选中歌曲和歌词，即可匹配同名 LRC。流光音乐只会读取你选择的文件。"
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = (Library.audioExtensions + Library.lyricExtensions).compactMap { UTType(filenameExtension:$0) }
        if panel.runModal() == .OK { importFiles(panel.urls, into: folderID) }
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
    func importFiles(_ urls: [URL], into folderID: String? = nil) {
        guard !urls.isEmpty else { return }
        enqueue(ImportRequest(urls: urls, destination: folderID, rescan: nil))
    }
    private func enqueue(_ request: ImportRequest) {
        if importing { queuedImports.append(request); return }
        importing = true
        let original = library
        Task {
            let urls = request.urls
            // A rescan holds a lease until enumeration finishes. Only new
            // selections carry temporary panel or Finder permissions.
            let fresh = request.lease == nil ? await Task.detached(priority: .userInitiated) {
                Library.captureGrants(urls)
            }.value : [:]
            defer {
                if request.lease == nil { for url in urls { url.stopAccessingSecurityScopedResource() } }
            }
            let (result, report) = await Task.detached(priority: .userInitiated) {
                var result = original
                let report = result.add(urls, as: request.rescan)
                return (result, report)
            }.value
            if !fresh.isEmpty {
                var grants = library.readGrants ?? [:]
                grants.merge(fresh) { _,new in new }
                library.readGrants = grants
            }
            merge(result, report, original: original, request: request)
            importing = false
            if !queuedImports.isEmpty { enqueue(queuedImports.removeFirst()) }
        }
    }
    private func merge(_ result:Library, _ report:ImportReport, original:Library, request:ImportRequest) {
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
        target.rememberRoots(report.roots)
        let destination = folder(request.destination)
        let grouped = destination.map { target.appendTracks(report.imported, to: $0.id) } ?? 0
        // Do not redirect someone who switched folders during a long scan.
        if request.rescan == nil && original.selectedFolderID == selectedFolderID {
            if let destination { target.selectedFolderID = destination.id }
            else if report.roots.count == 1 && request.urls.count == 1 {
                target.selectedFolderID = MusicFolder.localID(report.roots[0])
            } else if !report.imported.isEmpty {
                target.selectedFolderID = nil
            }
        }
        target.pruneGrants()
        library = target
        refreshFolders()
        save()
        if track == nil, let first = visibleTracks.first ?? library.tracks.first {
            select(first.id,play:false)
        } else if let id = library.currentID, audioIssue != nil {
            activate(id,play:false)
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
        if request.rescan != nil && report.roots.isEmpty {
            notify("无法读取文件夹，请检查文件位置或重新导入。", error: true)
        } else if unmatched > 0 {
            notify("有 \(unmatched) 份歌词未匹配，请选中歌曲后点「添加歌词」。",error:true)
        } else if let destination, grouped > 0 {
            notify("已将 \(grouped) 首歌加入「\(destination.name)」")
        } else if !added.isEmpty {
            notify("已添加 \(added.count) 首歌曲")
        } else if !changed.isEmpty {
            notify("已关联 \(changed.count) 份歌词")
        } else if !report.roots.isEmpty {
            notify(request.rescan == nil ? "已导入文件夹，没有新增歌曲。" : "扫描完成，没有新增歌曲。")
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
    func remove(_ id: UUID) {
        guard trackPositions[id] != nil else { return }
        removeTracks([id])
    }
    private func removeTracks(_ ids: Set<UUID>) {
        let previousID = library.currentID
        let currentRemoved = previousID.map(ids.contains) ?? false
        let nextIndex = index ?? 0
        let oldQueue = folder(queueFolderID)
        // When the user removes the last track in a local folder, discard
        // its permission too. Unrelated explicitly added empty folders stay.
        let emptied = Set(folders.compactMap { entry -> String? in
            guard let path = entry.url?.path, !entry.trackIDs.isEmpty,
                  entry.trackIDs.allSatisfy(ids.contains) else { return nil }
            return path
        })
        library.roots?.removeAll { emptied.contains($0.path) }
        library.tracks.removeAll { ids.contains($0.id) }
        if var groups = library.groups {
            for i in groups.indices { groups[i].trackIDs.removeAll(where: ids.contains) }
            library.groups = groups
        }
        library.pruneGrants()
        recent.removeAll(where: ids.contains)
        detectedFormats = detectedFormats.filter { !ids.contains($0.key) }
        if currentRemoved { library.currentID = nil }
        refreshFolders()
        if currentRemoved {
            if let queue = folder(oldQueue?.id), !queue.trackIDs.isEmpty {
                setQueue(queue.id)
                let position = oldQueue?.trackIDs.prefix { $0 != previousID }.filter { !ids.contains($0) }.count ?? 0
                activate(queue.trackIDs[min(position, queue.trackIDs.count - 1)], play: false)
            } else if !library.tracks.isEmpty {
                activate(library.tracks[min(nextIndex, library.tracks.count - 1)].id, play: false)
            } else { reset() }
        }
        save()
    }
    func clearLibrary() {
        guard !importing, storageOK else { return }
        let alert = NSAlert()
        alert.messageText = "清空曲库和所有文件夹？"
        alert.informativeText = "这会清除曲库记录、文件夹分组、歌词关联、时间偏移和保存的文件访问授权。磁盘上的音乐与歌词原件会保留。"
        alert.addButton(withTitle:"取消")
        alert.addButton(withTitle:"清空曲库")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try Library().save(to:storage)
            library = Library()
            refreshFolders()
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
        guard trackPositions[id] != nil else { return }
        let scope = selectedFolder?.trackIDs.contains(id) == true ? selectedFolderID : nil
        if scope != queueFolderID {
            setQueue(scope)
            if library.currentID == id { save() }
        }
        activate(id, play: play)
    }
    private func activate(_ id:UUID, play:Bool) {
        guard let position = trackPositions[id] else { return }
        let selected = library.tracks[position]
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
        if library.tracks.isEmpty { openMusic(into:importDestination); return }
        if playing { pause() }
        else if loading { pendingPlay.toggle() }
        else if audio == nil, let id = library.currentID { activate(id,play:true) }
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
        let list = folder(queueFolderID)?.trackIDs ?? library.tracks.map(\.id)
        guard let index = list.firstIndex(where: { $0 == library.currentID }) else { return }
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
            if direction < 0, let last = recent.popLast(), let i = list.firstIndex(of: last) {
                target = i
            } else {
                recent.append(list[index])
                if recent.count > 100 { recent.removeFirst() }
                target = (index + Int.random(in:1..<list.count)) % list.count
            }
        }
        if target == index, audio != nil { seek(0); start() }
        else { activate(list[target],play:true) }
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
