import SwiftUI
import AppKit
import UniformTypeIdentifiers

private typealias ViewState<Value> = SwiftUI.State<Value>

extension Color {
    static let jade = Color(red:0.064,green:0.400,blue:0.362)
    static let ink = Color(red:0.100,green:0.161,blue:0.164)
    static let hint = Color(red:0.357,green:0.422,blue:0.426)
    static let mist = Color(red:0.945,green:0.960,blue:0.955)
    static let mint = Color(red:0.865,green:0.925,blue:0.905)
    static let edge = Color.ink.opacity(0.105)
}

extension Notification.Name {
    static let revealCurrent = Notification.Name("LumaRevealCurrent")
    static let findSongs = Notification.Name("LumaFindSongs")
}

private struct GlyphButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 16
    var tint: Color = .ink
    let action: () -> Void
    @ViewState private var hovered = false
    var body: some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:size,weight:.medium))
                .foregroundStyle(hovered ? Color.jade : tint)
                .frame(width:30,height:30)
                .background(hovered ? Color.jade.opacity(0.085) : Color.clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
        .onHover { hovered = $0 }
    }
}

private struct ActionPill: View {
    let icon:String
    let title:String
    var primary = false
    let action: () -> Void
    @ViewState private var hovering = false
    var body: some View {
        Button(action:action) {
            HStack(spacing:7) {
                Image(systemName:icon).font(.system(size:13,weight:.medium))
                Text(title).font(.system(size:13,weight:.medium))
            }.lineLimit(1)
            .padding(.horizontal,16).frame(height:35)
            .foregroundStyle(primary ? Color.white : Color.jade)
            .background(primary ? Color.jade.opacity(hovering ? 0.87 : 1) : Color.jade.opacity(hovering ? 0.14 : 0.075),in:Capsule())
            .contentShape(Capsule())
        }.buttonStyle(.plain).onHover { hovering = $0 }
    }
}

private struct Mark: View {
    var body: some View {
        HStack(spacing:2.5) {
            ForEach([9,17,25,15,7],id:\.self) { n in
                Capsule().fill(Color.jade).frame(width:3.5,height:CGFloat(n))
            }
        }.accessibilityHidden(true)
    }
}

@MainActor
extension Player {
    func promptFolder(_ folder:MusicFolder? = nil, adding trackID:UUID? = nil) {
        let alert = NSAlert()
        alert.messageText = folder == nil ? "新建文件夹" : "重命名文件夹"
        alert.informativeText = "用文件夹整理曲库中的歌曲，原文件会保留在原处。"
        let input = NSTextField(frame:NSRect(x:0,y:0,width:280,height:25))
        input.placeholderString = "文件夹名称"
        input.stringValue = folder?.name ?? ""
        alert.accessoryView = input
        alert.addButton(withTitle:folder == nil ? "新建" : "保存")
        alert.addButton(withTitle:"取消")
        alert.window.initialFirstResponder = input
        while alert.runModal() == .alertFirstButtonReturn {
            let name = input.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
            if let folder {
                if renameFolder(folder.id,to:name) { return }
            } else if let id = createFolder(name) {
                if let trackID { addTrack(trackID,to:id) }
                return
            }
            alert.informativeText = "请填写一个未使用的文件夹名称。"
            input.selectText(nil)
        }
    }

    func confirmRemoval(_ folder:MusicFolder) {
        let alert = NSAlert()
        alert.messageText = "移除「\(folder.name)」？"
        alert.informativeText = folder.isCustom
            ? "只会移除此分组，\(folder.trackIDs.count) 首歌曲仍保留在曲库中。"
            : "将从曲库和自建文件夹中移除此目录下的 \(folder.trackIDs.count) 首歌曲及其歌词关联。磁盘上的文件会保留。"
        alert.addButton(withTitle:"取消")
        let remove = alert.addButton(withTitle:"移除")
        remove.hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { removeFolder(folder.id) }
    }
}

struct MainView: View {
    @ObservedObject var player:Player
    @ViewState private var dropping = false
    @ViewState private var addingTo:MusicFolder?
    var body: some View {
        VStack(spacing:0) {
            GeometryReader { geo in
                let side = max(184,min(244,geo.size.width*0.195))
                let list = max(296,min(490,geo.size.width*0.344))
                HStack(spacing:0) {
                    Sidebar(player:player,addingTo:$addingTo).frame(width:side).background(Color.mist)
                    Rectangle().fill(Color.edge).frame(width:1)
                    TrackList(player:player,addingTo:$addingTo).frame(width:list)
                    Rectangle().fill(Color.edge).frame(width:1)
                    Stage(player:player).frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            }
            Rectangle().fill(Color.edge).frame(height:1)
            Transport(player:player).frame(height:84)
        }
        .frame(minWidth:868,minHeight:606)
        .background(Color.white)
        .overlay(alignment:.bottom) {
            if let banner = player.banner {
                HStack(spacing:9) {
                    Image(systemName:banner.error ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundColor(banner.error ? .orange : .jade)
                    Text(banner.text).font(.system(size:13)).lineLimit(3)
                    Button { player.banner = nil } label: { Image(systemName:"xmark").font(.system(size:10)) }
                        .buttonStyle(.plain).accessibilityLabel("关闭提示")
                }.padding(.vertical,11).padding(.horizontal,15)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
                    .overlay(RoundedRectangle(cornerRadius:12).stroke(Color.edge))
                    .shadow(color:.black.opacity(0.12),radius:10,y:3)
                    .padding(.horizontal,30).padding(.bottom,96)
            }
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius:14).fill(Color.mist.opacity(0.96))
                    .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Color.jade,style:StrokeStyle(lineWidth:2,dash:[8,6])))
                    .overlay {
                        VStack(spacing:16) {
                            Image(systemName:"square.and.arrow.down").font(.system(size:43)).foregroundColor(.jade)
                            Text(player.importDestination == nil ? "松开以添加音乐或歌词" : "松开以添加到当前文件夹").font(.title2.bold())
                            Text("支持本地音频、文件夹、LRC 和 TXT").foregroundColor(.hint)
                        }
                    }.padding(10).allowsHitTesting(false)
            }
        }
        .onDrop(of:[UTType.fileURL], isTargeted:$dropping) { providers in
            let destination = player.importDestination
            let group = DispatchGroup()
            let files = FileDrops()
            for provider in providers {
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier:UTType.fileURL.identifier) { data,_ in
                    defer { group.leave() }
                    if let data, let file = URL(dataRepresentation:data,relativeTo:nil), file.isFileURL { files.append(file) }
                }
            }
            group.notify(queue:.main) {
                if files.urls.isEmpty { player.notify("请从访达中拖入本地文件。",error:true) }
                else { player.importFiles(files.urls,into:destination) }
            }
            return true
        }
        .sheet(item:$addingTo) { folder in
            TrackPicker(player:player,folder:folder)
        }
        .preferredColorScheme(.light).foregroundStyle(Color.ink)
        .tint(.jade).ignoresSafeArea()
    }
}
private final class FileDrops: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var urls:[URL] = []
    func append(_ url:URL) {
        lock.lock()
        urls.append(url)
        lock.unlock()
    }
}

private struct Sidebar: View {
    @ObservedObject var player:Player
    @Binding var addingTo:MusicFolder?
    @ViewState private var hovering = false
    var body:some View {
        let folders = player.folders
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:10) {
                Mark()
                Text("流光音乐").font(.system(size:18,weight:.semibold))
            }.padding(.leading,22).frame(height:42).padding(.top,34).padding(.bottom,15)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:3) {
                        FolderRow(player:player,folder:nil,addingTo:$addingTo).id("all")
                        section(custom:false,folders:folders.filter { !$0.isCustom })
                        section(custom:true,folders:folders.filter(\.isCustom))
                    }.padding(.horizontal,12).padding(.bottom,12)
                }
                .onAppear {
                    if let id = player.selectedFolderID { proxy.scrollTo(id) }
                }
                .onChange(of:player.selectedFolderID) { id in
                    DispatchQueue.main.async { proxy.scrollTo(id ?? "all") }
                }
            }
            Button { player.openMusic(into:player.importDestination) } label: {
                HStack(spacing:9) {
                    if player.importing { ProgressView().controlSize(.small).colorScheme(.dark) }
                    else { Image(systemName:"plus").font(.system(size:14,weight:.semibold)) }
                    Text(player.importing ? "导入中…" : "添加音乐").font(.system(size:14,weight:.medium)).lineLimit(1).fixedSize()
                    Spacer(minLength:3)
                    Text("⌘O").font(.system(size:12)).opacity(0.80)
                }.foregroundStyle(Color.white).padding(.horizontal,12).frame(height:40)
                .background(Color.jade.opacity(hovering ? 0.88 : 1),in:RoundedRectangle(cornerRadius:10))
                .contentShape(Rectangle())
            }.buttonStyle(.plain).onHover { hovering = $0 }
            .help(player.importDestination == nil ? "添加到曲库" : "添加到曲库和当前文件夹")
            .padding(.horizontal,17).padding(.vertical,20)
        }
    }
    @ViewBuilder private func section(custom:Bool,folders:[MusicFolder]) -> some View {
        let add:()->Void = { if custom { player.promptFolder() } else { player.openFolder() } }
        HStack {
            Text(custom ? "我的文件夹" : "本地文件夹").font(.system(size:12,weight:.medium)).foregroundStyle(Color.hint)
            Spacer()
            GlyphButton(icon:"plus",label:custom ? "新建文件夹  ⇧⌘N" : "导入文件夹  ⇧⌘O",size:13,tint:.hint,action:add)
        }.padding(.leading,11).padding(.trailing,1).padding(.top,12)
        if folders.isEmpty {
            Button(action:add) {
                HStack(spacing:10) {
                    Image(systemName:custom ? "folder.badge.plus" : "folder").frame(width:19)
                    Text(custom ? "新建文件夹" : "导入文件夹")
                    Spacer(minLength:0)
                }.padding(.leading,11).frame(height:36).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Color.jade)
        } else {
            ForEach(folders) { folder in
                FolderRow(player:player,folder:folder,addingTo:$addingTo).id(folder.id)
            }
        }
    }
}

private struct FolderRow: View {
    @ObservedObject var player:Player
    let folder:MusicFolder?
    @Binding var addingTo:MusicFolder?
    @ViewState private var hover = false
    @ViewState private var targeted = false
    var body:some View {
        let selected = folder?.id == player.selectedFolderID
        let name = folder?.name ?? "全部歌曲"
        let count = folder?.trackIDs.count ?? player.library.tracks.count
        Button { player.browseFolder(folder?.id) } label: {
            HStack(spacing:10) {
                Image(systemName:folder == nil ? "music.note.list" : (folder?.isCustom == true ? "music.note" : "folder"))
                    .frame(width:19).font(.system(size:15,weight:.medium))
                Text(name).font(.system(size:14,weight:selected ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:0)
                Text(String(count)).font(.system(size:12,design:.rounded)).monospacedDigit()
                    .foregroundStyle(selected ? Color.jade : Color.hint)
                    .opacity(hover && folder != nil ? 0 : 1)
            }
            .foregroundStyle(selected || targeted ? Color.jade : Color.ink)
            .padding(.horizontal,11).frame(height:38)
            .background(selected || targeted ? Color.mint : (hover ? Color.ink.opacity(0.045) : .clear),in:RoundedRectangle(cornerRadius:8))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(targeted ? Color.jade : .clear,lineWidth:1.5).allowsHitTesting(false))
        .overlay(alignment:.trailing) {
            if hover, let folder {
                Menu { FolderActions(player:player,folder:folder,addingTo:$addingTo) } label: {
                    Image(systemName:"ellipsis").frame(width:20,height:19)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .padding(.trailing,8).accessibilityLabel("文件夹选项")
            }
        }
        .onHover { hover = $0 }
        .contextMenu {
            if let folder { FolderActions(player:player,folder:folder,addingTo:$addingTo) }
            else { Button("播放全部") { player.playFolder(nil) }.disabled(count == 0) }
        }
        .help(folder?.url?.path ?? (folder == nil ? name : "\(name) · 可将歌曲拖到这里"))
        .accessibilityAddTraits(selected ? [.isButton,.isSelected] : .isButton)
        .onDrop(of:folder?.isCustom == true ? [.lumaTrack] : [],isTargeted:$targeted) { providers in
            guard let folder,folder.isCustom,let provider = providers.first else { return false }
            provider.loadDataRepresentation(forTypeIdentifier:UTType.lumaTrack.identifier) { data,_ in
                guard let data,let id = UUID(uuidString:String(decoding:data,as:UTF8.self)) else { return }
                DispatchQueue.main.async { player.addTrack(id,to:folder.id) }
            }
            return true
        }
    }
}

private extension UTType {
    static let lumaTrack = UTType(exportedAs:"local.luma.karaoke.track",conformingTo:.data)
}

private struct FolderActions: View {
    let player:Player
    let folder:MusicFolder
    @Binding var addingTo:MusicFolder?
    var body:some View {
        Button("播放此文件夹") { player.playFolder(folder.id) }.disabled(folder.trackIDs.isEmpty)
        Divider()
        if folder.isCustom {
            Button("从曲库添加…") { addingTo = folder }
            Button("导入本地音乐…") { player.openMusic(into:folder.id) }
            Button("重命名…") { player.promptFolder(folder) }
        } else {
            Button(folder.canRescan ? "重新扫描" : "选择目录并扫描…") { player.rescanFolder(folder.id) }
                .disabled(player.importing)
            Button("在访达中显示") {
                if let url = folder.url { player.revealFile(url) }
            }
        }
        Divider()
        Button(folder.isCustom ? "移除文件夹…" : "从曲库移除文件夹…") { player.confirmRemoval(folder) }
            .disabled(player.importing)
    }
}

private struct SearchField:View {
    @Binding var query:String
    @FocusState.Binding var focused:Bool
    var body:some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").foregroundStyle(Color.hint)
            TextField("搜索歌曲",text:$query).textFieldStyle(.plain).focused($focused)
                .onExitCommand { query = ""; focused = false }
            if !query.isEmpty {
                Button { query = ""; focused = true } label: {
                    Image(systemName:"xmark.circle.fill").foregroundStyle(Color.hint)
                }.buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }.padding(.horizontal,11).frame(height:34)
        .background(Color.ink.opacity(0.046),in:RoundedRectangle(cornerRadius:9))
        .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(focused ? Color.jade.opacity(0.55) : .clear))
    }
}

private struct TrackPicker:View {
    @ObservedObject var player:Player
    let folder:MusicFolder
    @ViewState private var selection = Set<UUID>()
    @ViewState private var query = ""
    @FocusState private var focused:Bool
    @Environment(\.dismiss) private var dismiss
    var body:some View {
        let existing = Set(folder.trackIDs)
        let available = player.library.tracks.filter { !existing.contains($0.id) && (query.isEmpty || $0.title.localizedStandardContains(query)) }
        let ids = Set(available.map(\.id))
        VStack(alignment:.leading,spacing:15) {
            Text("添加到「\(folder.name)」").font(.system(size:18,weight:.semibold)).lineLimit(1).truncationMode(.middle)
            SearchField(query:$query,focused:$focused)
            if available.isEmpty {
                Text(query.isEmpty ? "曲库中没有可添加的歌曲" : "未找到匹配的歌曲")
                    .foregroundStyle(Color.hint).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(available) { track in
                            Button {
                                if !selection.insert(track.id).inserted { selection.remove(track.id) }
                            } label: {
                                HStack(spacing:11) {
                                    Image(systemName:selection.contains(track.id) ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size:16)).foregroundStyle(selection.contains(track.id) ? Color.jade : Color.hint)
                                    Text(track.title).lineLimit(1).truncationMode(.middle)
                                    Spacer(minLength:4)
                                    Text(player.format(of:track)).font(.caption).foregroundStyle(Color.hint)
                                }.padding(.horizontal,8).frame(height:36).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(track.url.path)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Button(ids.isSubset(of:selection) && !ids.isEmpty ? "取消全选" : "全选") {
                    if ids.isSubset(of:selection) { selection.subtract(ids) } else { selection.formUnion(ids) }
                }.disabled(ids.isEmpty)
                Button("从访达导入…") {
                    dismiss()
                    DispatchQueue.main.async { player.openMusic(into:folder.id) }
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("添加 \(selection.count) 首") {
                    player.addTracks(player.library.tracks.map(\.id).filter(selection.contains),to:folder.id)
                    dismiss()
                }.disabled(selection.isEmpty).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:465,height:475).tint(.jade)
    }
}

private struct TrackList:View {
    @ObservedObject var player:Player
    @Binding var addingTo:MusicFolder?
    @ViewState private var query = ""
    @FocusState private var searching:Bool
    var body:some View {
        let folder = player.selectedFolder
        let tracks = player.visibleTracks
        let results = query.isEmpty ? tracks : tracks.filter { $0.title.localizedStandardContains(query) }
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:7) {
                Text(folder?.name ?? "全部歌曲")
                    .font(.system(size:21,weight:.semibold)).lineLimit(1).truncationMode(.middle)
                    .help(folder?.url?.path ?? folder?.name ?? "全部歌曲")
                Text("\(results.count) 首").font(.system(size:12,weight:.medium)).foregroundStyle(Color.hint)
                    .fixedSize().padding(.top,5)
                Spacer(minLength:0)
                if !tracks.isEmpty && query.isEmpty {
                    GlyphButton(icon:"play.circle.fill",label:"播放全部",size:25,tint:.jade) {
                        searching = false
                        player.playFolder(folder?.id)
                    }
                }
                if let folder {
                    if folder.isCustom {
                        GlyphButton(icon:"plus",label:"从曲库添加歌曲",size:15,tint:.jade) { addingTo = folder }
                    } else {
                        GlyphButton(icon:"arrow.clockwise",label:folder.canRescan ? "重新扫描，查找新增歌曲" : "授权并扫描文件夹",size:15,tint:.jade) {
                            player.rescanFolder(folder.id)
                        }.disabled(player.importing)
                    }
                    Menu { FolderActions(player:player,folder:folder,addingTo:$addingTo) } label: {
                        Image(systemName:"ellipsis.circle").font(.system(size:18)).foregroundStyle(Color.hint)
                            .frame(width:21,height:28)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("文件夹选项")
                }
            }.frame(height:36).padding(.horizontal,21).padding(.top,33)
            SearchField(query:$query,focused:$searching)
                .padding(.horizontal,20).padding(.top,14).padding(.bottom,13)
            if results.isEmpty {
                emptyState(folder).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing:3) {
                            ForEach(results) { track in
                                SongRow(track:track,selected:player.library.currentID == track.id,
                                        playing:player.playing && player.library.currentID == track.id,
                                        player:player,onChoose:{ searching = false })
                                .id(track.id)
                            }
                        }.padding(.horizontal,10).padding(.bottom,12)
                    }
                    .id(player.selectedFolderID)
                    .onReceive(NotificationCenter.default.publisher(for:.revealCurrent)) { _ in
                        DispatchQueue.main.async {
                            if let id = player.library.currentID { reader.scrollTo(id,anchor:.center) }
                        }
                    }
                    .onChange(of:player.library.currentID) { id in if let id { reader.scrollTo(id) } }
                    .onAppear { if let id = player.library.currentID { reader.scrollTo(id) } }
                }
            }
        }.onChange(of:player.selectedFolderID) { _ in query = ""; searching = false }
        .onReceive(NotificationCenter.default.publisher(for:.revealCurrent)) { _ in
            query = ""
            searching = false
            player.browseFolder(player.queueFolderID)
        }
        .onReceive(NotificationCenter.default.publisher(for:.findSongs)) { _ in searching = true }
    }

    @ViewBuilder func emptyState(_ folder:MusicFolder?) -> some View {
        VStack(spacing:12) {
            Image(systemName:!query.isEmpty ? "magnifyingglass" : "music.note.list")
                .font(.system(size:32,weight:.light)).foregroundStyle(Color.jade).padding(.bottom,6)
            if !query.isEmpty {
                Text("未找到匹配的歌曲").foregroundStyle(Color.hint)
                Button("清除搜索") { query = ""; searching = false }.buttonStyle(.plain).foregroundStyle(Color.jade)
            } else if let folder,folder.isCustom {
                Text("还没有歌曲").font(.system(size:16,weight:.medium))
                Text("可以把曲库中的歌曲拖到左侧文件夹").font(.system(size:12)).foregroundStyle(Color.hint)
                ActionPill(icon:"plus",title:"从曲库添加",primary:true) { addingTo = folder }.padding(.top,8)
                Button("从访达导入…") { player.openMusic(into:folder.id) }.buttonStyle(.plain).foregroundStyle(Color.jade)
            } else if let folder {
                Text("文件夹中还没有歌曲").font(.system(size:15,weight:.medium))
                ActionPill(icon:"arrow.clockwise",title:"重新扫描") { player.rescanFolder(folder.id) }
                    .disabled(player.importing)
            } else {
                Text("拖入歌曲或文件夹").font(.system(size:16,weight:.medium))
                Text("一起导入的同名 LRC 会自动匹配").font(.system(size:12)).foregroundStyle(Color.hint)
                ActionPill(icon:"folder.badge.plus",title:"导入文件夹",primary:true) { player.openFolder() }
                    .padding(.top,10)
            }
        }.multilineTextAlignment(.center).padding(.horizontal,10).padding(.bottom,69)
    }
}

private struct SongRow: View {
    let track:Track
    let selected:Bool
    let playing:Bool
    let player:Player
    let onChoose:()->Void
    @ViewState private var hover = false
    private var sameQueue:Bool { selected && player.queueFolderID == player.selectedFolderID }
    private func choose() {
        onChoose()
        if sameQueue { player.togglePlayback() } else { player.select(track.id,play:true) }
    }
    var body:some View {
        HStack(spacing:12) {
            ZStack {
                RoundedRectangle(cornerRadius:8).fill(selected ? Color.jade : Color.ink.opacity(0.045))
                Image(systemName:hover ? (playing && sameQueue ? "pause.fill" : "play.fill") : (selected ? "waveform" : "music.note"))
                    .font(.system(size:15,weight:.medium)).foregroundStyle(selected ? Color.white : Color.hint)
            }.frame(width:35,height:35)
            VStack(alignment:.leading,spacing:4) {
                Text(track.title).font(.system(size:14,weight:.medium)).foregroundStyle(selected ? Color.jade : Color.ink)
                    .lineLimit(1).truncationMode(.middle)
                HStack(spacing:7) {
                    Text(player.format(of:track))
                    if let file = track.lyricURL {
                        Text("·")
                        Text(file.pathExtension.uppercased())
                    }
                }.font(.system(size:11,weight:.medium)).foregroundStyle(Color.hint)
            }
            Spacer(minLength:0)
            Menu { songMenu } label: {
                Image(systemName:"ellipsis").foregroundStyle(Color.hint).frame(width:22,height:26)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("歌曲选项")
                .opacity(hover || selected ? 1 : 0.55)
        }
        .padding(.horizontal,11).frame(height:58)
        .background(selected ? Color.mint.opacity(0.8) : (hover ? Color.mist : Color.clear),in:RoundedRectangle(cornerRadius:9))
        .contentShape(Rectangle())
        .onTapGesture { choose() }
        .onHover { hover = $0 }.contextMenu { songMenu }
        .onDrag {
            let item = NSItemProvider()
            let id = track.id.uuidString
            item.registerDataRepresentation(forTypeIdentifier:UTType.lumaTrack.identifier,visibility:.ownProcess) { handler in
                handler(Data(id.utf8),nil)
                return nil
            }
            return item
        }
        .help(track.url.path).accessibilityAddTraits(.isButton)
    }
    @ViewBuilder var songMenu: some View {
        Button(playing && sameQueue ? "暂停" : "播放") { choose() }
        Menu("添加到文件夹") {
            Button("新建文件夹…") { player.promptFolder(adding:track.id) }
            Divider()
            ForEach(player.folders.filter(\.isCustom)) { folder in
                let included = folder.trackIDs.contains(track.id)
                Button {
                    player.addTrack(track.id,to:folder.id)
                } label: {
                    Label(folder.name,systemImage:included ? "checkmark" : "folder")
                }.disabled(included)
            }
        }
        if let id = player.importDestination {
            Button("从此文件夹移除") { player.removeTrack(track.id,from:id) }
        }
        Divider()
        Button(track.lyricURL == nil ? "添加歌词…" : "更换歌词…") { player.openLyrics(for:track.id) }
        if track.lyricURL != nil { Button("取消歌词关联") { player.attach(nil,to:track.id) } }
        Divider()
        Button("在访达中显示") { player.revealFile(track.url) }
        Button("从曲库移除") { player.remove(track.id) }
    }
}

private struct Stage: View {
    @ObservedObject var player:Player
    private var empty:Bool { player.library.currentID == nil }
    private var artwork:NSImage { player.cover ?? Assets.dusk }
    var body:some View {
        ZStack {
            LinearGradient(colors:[Color.mist.opacity(0.72),Color(red:0.988,green:0.986,blue:0.966)],
                           startPoint:.topLeading,endPoint:.bottomTrailing)
            VStack(spacing:0) {
                HStack(spacing:10) {
                    if empty {
                        Image(systemName:"captions.bubble").font(.system(size:16))
                        Text("歌词预览").font(.system(size:13,weight:.medium))
                    } else {
                        Button { player.openLyrics() } label: {
                            Label(player.track?.lyricURL == nil ? "添加歌词" : "更换歌词",systemImage:"doc.badge.plus")
                        }.buttonStyle(.plain).help("选择 LRC 或 TXT 歌词  ⌘L")
                        if let file = player.track?.lyricURL {
                            Menu {
                                Button("重新读取") { player.loadLyrics() }
                                Button("在访达中显示歌词") { player.revealFile(file) }
                                Divider()
                                Button("取消歌词关联") { if let id = player.library.currentID { player.attach(nil,to:id) } }
                            } label: { Image(systemName:"ellipsis.circle").font(.system(size:14)) }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                    Spacer()
                    if !empty || player.previewing {
                        GlyphButton(icon:player.locked ? "lock.fill" : "lock.open", label:player.locked ? "解锁桌面歌词" : "锁定桌面歌词并允许鼠标穿透",size:14,tint:player.locked ? .jade : .hint) { player.toggleLock() }
                        Rectangle().fill(Color.ink.opacity(0.13)).frame(width:1,height:14).padding(.trailing,6)
                    }
                    Toggle("桌面歌词",isOn:Binding(get:{ player.desktopOn || player.previewing },set:{ player.setDesktop($0) }))
                        .toggleStyle(.switch).controlSize(.small).font(.system(size:13,weight:.medium))
                        .foregroundStyle(Color.ink)
                        .help("播放时在桌面显示两行歌词  ⌘D")
                }
                .foregroundStyle(Color.ink.opacity(0.82)).frame(height:44).padding(.horizontal,24).padding(.top,28)
                GeometryReader { proxy in
                    let h = proxy.size.height
                    let coverSize = min(proxy.size.width*0.53,min(empty ? 330 : 312, max(146,(h - (empty ? 181 : 236))*0.83)))
                    VStack(spacing:0) {
                        Spacer(minLength:8)
                        AlbumArt(image:artwork,size:coverSize)
                        if empty {
                            Spacer(minLength:21)
                            Lines(clock:player.clock,size:26)
                            Spacer(minLength:17)
                            ActionPill(icon:player.previewing ? "stop.fill" : "play.fill",
                                       title:player.previewing ? "结束预览" : "预览桌面歌词") { player.togglePreview() }
                                .help("无声演示白色歌词随进度变黄")
                            Spacer(minLength:22)
                        } else {
                            VStack(spacing:5) {
                                Text(player.name ?? player.track?.title ?? "")
                                    .lineLimit(1).truncationMode(.middle).font(.system(size:23,weight:.semibold))
                                Text(player.artist ?? (player.track.map { player.format(of:$0) } ?? "") + "  ·  本地文件")
                                    .lineLimit(1).font(.system(size:13)).foregroundStyle(Color.hint)
                            }.padding(.top,20).padding(.horizontal,32)
                            Spacer(minLength:12)
                            if let issue = player.audioIssue {
                                Text(issue).foregroundStyle(Color.hint).multilineTextAlignment(.center).padding(.horizontal,18)
                                HStack(spacing:12) {
                                    ActionPill(icon:"arrow.clockwise",title:"重新加载") { player.togglePlayback() }
                                    ActionPill(icon:"folder",title:"重新选择文件") { player.openMusic() }
                                }.padding(.top,14)
                            } else if player.loading {
                                ProgressView().controlSize(.small)
                            } else if player.lyrics != nil {
                                Lines(clock:player.clock,size:22)
                                Spacer(minLength:8)
                                SyncControls(player:player)
                            } else {
                                VStack(spacing:13) {
                                    Text(player.lyricIssue ?? "这首歌还没有关联歌词").foregroundStyle(Color.hint).multilineTextAlignment(.center).padding(.horizontal,18)
                                    ActionPill(icon:"doc.badge.plus",title:"添加歌词") { player.openLyrics() }
                                }
                            }
                            Spacer(minLength:20)
                        }
                    }.frame(width:proxy.size.width,height:h)
                }
            }
        }.clipped()
    }
}

private enum Assets {
    static func load(_ name:String) -> NSImage {
        let url = Bundle.main.url(forResource:name,withExtension:"png") ?? URL(fileURLWithPath:"Resources/\(name).png")
        return NSImage(contentsOf:url) ?? NSImage(size:NSSize(width:1,height:1))
    }
    static let dusk = load("Dusk")
    static let vinyl = load("Vinyl")
}

private struct AlbumArt:View {
    let image:NSImage
    let size:CGFloat
    var body:some View {
        ZStack {
            Image(nsImage:Assets.vinyl).resizable().interpolation(.high)
                .frame(width:size*0.94,height:size*0.94)
                .shadow(color:.ink.opacity(0.18),radius:10,y:7)
                .offset(x:size*0.24)
            Image(nsImage:image).resizable().interpolation(.high).scaledToFill()
                .frame(width:size,height:size)
                .clipShape(RoundedRectangle(cornerRadius:size*0.045,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:size*0.045,style:.continuous).strokeBorder(Color.white.opacity(0.13),lineWidth:1))
                .shadow(color:.ink.opacity(0.22),radius:size*0.06,x:3,y:9)
                .offset(x:-size*0.21)
        }.frame(width:size*1.42,height:size)
    }
}

private struct Lines:View {
    @ObservedObject var clock: PlaybackClock
    let size: CGFloat
    var body: some View {
        VStack(spacing:6) {
            Line(text:clock.frame.current,progress:clock.frame.progress,size:size)
                .frame(height:size*1.43)
            Line(text:clock.frame.next,progress:0,size:size*0.84)
                .frame(height:size*1.30).opacity(0.73)
        }.padding(.horizontal,34)
    }
}

private struct Line: NSViewRepresentable {
    let text:String
    let progress:Double
    let size:CGFloat
    func makeNSView(context: Context) -> KaraokeLineView { KaraokeLineView() }
    func updateNSView(_ view: KaraokeLineView, context: Context) {
        view.configure(text:text,progress:progress,fontSize:size,outlined:false)
    }
}

private struct SyncControls:View {
    @ObservedObject var player:Player
    var body:some View {
        let offset = player.track?.offset ?? 0
        HStack(spacing:10) {
            Label(player.precision,systemImage:"text.alignleft").font(.system(size:12))
                .help(player.lyrics?.precision == .estimated ? "纯文本按歌曲时长均分，建议使用带时间戳的 LRC。" : "LRC 歌词")
            Rectangle().fill(Color.edge).frame(width:1,height:14).padding(.horizontal,3)
            Button("提前") { player.adjust(0.1) }.help("歌词提前 0.1 秒")
            Button { player.adjust(0) } label: {
                Text(offset == 0 ? "0.0 s" : String(format:"%+.1f s",offset)).monospacedDigit().frame(minWidth:48)
                    .foregroundStyle(offset == 0 ? Color.ink : Color.jade)
            }.help("正数表示提前，负数表示延后，点击重置")
            Button("延后") { player.adjust(-0.1) }.help("歌词延后 0.1 秒")
        }.font(.system(size:12)).buttonStyle(.plain).foregroundStyle(Color.hint)
            .padding(.horizontal,14).frame(height:32)
            .background(Color.jade.opacity(0.055),in:Capsule())
    }
}

private struct Transport: View {
    @ObservedObject var player:Player
    @ViewState private var lastVolume = 0.7
    @ViewState private var playHover = false
    var body:some View {
        HStack(spacing:24) {
            HStack(spacing:19) {
                GlyphButton(icon:"backward.end.fill",label:"上一首  ⌘←",size:17) { player.step(-1) }
                    .disabled(player.track == nil)
                Button { player.togglePlayback() } label: {
                    ZStack {
                        Circle().fill(Color.jade)
                        Image(systemName:player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size:20,weight:.bold)).offset(x:player.playing ? 0 : 1.5).foregroundStyle(Color.white)
                    }.frame(width:47,height:47).scaleEffect(playHover ? 1.055 : 1)
                }.buttonStyle(.plain).onHover{ playHover = $0 }
                .help(player.track == nil ? "添加本地音乐" : (player.playing ? "暂停  空格" : "播放  空格"))
                .accessibilityLabel(player.playing ? "暂停" : "播放")
                GlyphButton(icon:"forward.end.fill",label:"下一首  ⌘→",size:17) { player.step(1) }
                    .disabled(player.track == nil)
            }
            SeekBar(clock:player.clock,duration:player.duration) { t in player.seek(t) }
            HStack(spacing:9) {
                let queueName = player.folders.first { $0.id == player.queueFolderID }?.name ?? "全部歌曲"
                GlyphButton(icon:"list.bullet",label:"定位当前歌曲 · \(queueName)",size:17) {
                    NotificationCenter.default.post(name:.revealCurrent,object:nil)
                }.disabled(player.track == nil)
                Menu {
                    ForEach(QueueMode.allCases,id:\.self) { m in
                        Button { player.mode = m } label: {
                            Label(m.title,systemImage:player.mode == m ? "checkmark" : m.icon)
                        }
                    }
                } label: { Image(systemName:player.mode.icon).font(.system(size:17,weight:.medium))
                        .foregroundStyle(player.mode == .sequential ? Color.ink : Color.jade)
                        .frame(width:30,height:30)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(player.mode.title)
                GlyphButton(icon:player.volume == 0 ? "speaker.slash.fill" : (player.volume < 0.49 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"),
                            label:player.volume == 0 ? "取消静音" : "静音",size:16) {
                    if player.volume > 0 { lastVolume = player.volume; player.volume = 0 }
                    else { player.volume = lastVolume }
                }
                Rail(value:player.volume,accent:.jade,showDot:false) { player.volume = $0 }
                    .frame(width:86).accessibilityLabel("音量").help("音量 \(Int(player.volume*100))%")
            }
        }.padding(.horizontal,34)
    }
}
private struct SeekBar: View {
    @ObservedObject var clock:PlaybackClock
    let duration:Double
    let seek:(Double)->Void
    private func time(_ value:Double)->String {
        let secs = max(0,Int(value))
        return String(format:"%02d:%02d",secs/60,secs%60)
    }
    var body:some View {
        HStack(spacing:13) {
            Text(time(clock.seconds)).foregroundStyle(Color.ink)
            Rail(value:duration == 0 ? 0 : clock.seconds/duration,accent:.jade,showDot: duration>0) { seek($0*duration) }
                .accessibilityLabel("播放进度")
            Text(time(duration)).foregroundStyle(Color.hint)
        }.font(.system(size:12,weight:.regular,design:.rounded)).monospacedDigit()
    }
}
private struct Rail: View {
    let value:Double
    let accent:Color
    let showDot:Bool
    let set:(Double)->Void
    @ViewState private var hover = false
    var body:some View {
        GeometryReader { geo in
            let x = geo.size.width * max(0,min(value,1))
            ZStack(alignment:.leading) {
                Capsule().fill(Color.ink.opacity(0.13)).frame(height:4)
                Capsule().fill(accent).frame(width:x,height:4)
                Circle().fill(accent).frame(width:10,height:10).offset(x:x-5)
                    .opacity(hover || showDot ? 1 : 0)
            }.frame(height:geo.size.height).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:0).onChanged { state in
                    set(min(1,max(0,state.location.x/max(1,geo.size.width))))
                })
                .onHover { hover = $0 }
        }.frame(height:26)
        .accessibilityElement().accessibilityValue("\(Int(value*100))%")
        .accessibilityAdjustableAction { dir in set(min(1,max(0,value + (dir == .increment ? 0.05 : -0.05)))) }
    }
}
