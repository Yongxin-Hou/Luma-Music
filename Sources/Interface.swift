import SwiftUI
import AppKit
import UniformTypeIdentifiers

private typealias ViewState<Value> = SwiftUI.State<Value>

extension Color {
    static let sun = Color(red:1,green:0.831,blue:0.231)
    static let panel = Color(red:0.104,green:0.104,blue:0.117)
    static let ink = Color(red:0.066,green:0.066,blue:0.077)
    static let chalk = Color(white:0.955)
    static let hint = Color(red:0.655,green:0.651,blue:0.676)
    static let edge = Color.white.opacity(0.085)
}
struct GlyphButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 16
    var tint: Color = .chalk
    let action: () -> Void
    @ViewState private var hovered = false
    var body: some View {
        Button(action:action) {
            Image(systemName:icon).font(.system(size:size,weight:.medium))
                .foregroundStyle(hovered ? Color.sun : tint)
                .frame(width:32,height:32)
                .background(hovered ? Color.white.opacity(0.075) : Color.clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
        .onHover { hovered = $0 }
    }
}
struct ActionPill: View {
    let icon:String
    let title:String
    var primary = false
    let action: () -> Void
    @ViewState private var hovering = false
    var body: some View {
        Button(action: action) {
            HStack(spacing:7) {
                Image(systemName:icon).font(.system(size:13,weight:.semibold))
                Text(title).font(.system(size:13,weight:.medium))
            }
            .padding(.horizontal,primary ? 20 : 15).frame(height:primary ? 38 : 34)
            .foregroundStyle(primary ? Color.ink : Color.chalk)
            .background(primary ? Color.sun.opacity(hovering ? 0.88 : 1) : .white.opacity(hovering ? 0.13 : 0.06),in:Capsule())
            .overlay(Capsule().stroke(primary ? .clear : Color.white.opacity(0.10),lineWidth:1))
            .contentShape(Capsule())
        }.buttonStyle(.plain)
    .onHover { hovering = $0 }
    }
}
struct Mark: View {
    var body: some View {
        HStack(spacing:2.4) {
            ForEach([9,16,23,14,7],id:\.self) { n in
                Capsule().fill(Color.sun).frame(width:3.5,height:CGFloat(n))
            }
        }.accessibilityHidden(true)
    }
}

struct MainView: View {
    @ObservedObject var player: Player
    @ViewState private var dropping = false
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                Sidebar(player:player).frame(width:282)
                    .background(Color.panel)
                Rectangle().fill(Color.edge).frame(width:1)
                Stage(player:player).frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            Rectangle().fill(Color.edge).frame(height:1)
            Transport(player:player).frame(height:90)
                .background(Color(red:0.113,green:0.112,blue:0.123))
        }
        .frame(minWidth:868,minHeight:606)
        .background(Color.ink)
        .overlay(alignment:.bottom) {
            if let banner = player.banner {
                HStack(spacing:9) {
                    Image(systemName:banner.error ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundColor(banner.error ? .orange : .sun)
                    Text(banner.text).font(.system(size:13))
                    Button { player.banner = nil } label: { Image(systemName:"xmark").font(.system(size:10)) }.buttonStyle(.plain)
                }.padding(.vertical,11).padding(.horizontal,15)
                    .background(.regularMaterial,in:RoundedRectangle(cornerRadius:14))
                    .overlay(RoundedRectangle(cornerRadius:14).stroke(Color.edge))
                    .shadow(color:.black.opacity(0.24),radius:12,y:3)
                    .padding(.bottom,99)
            }
        }
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius:14).fill(Color.ink.opacity(0.92))
                    .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Color.sun,style:StrokeStyle(lineWidth:2,dash:[8,6])))
                    .overlay {
                        VStack(spacing:16) {
                            Image(systemName:"square.and.arrow.down").font(.system(size:43)).foregroundColor(.sun)
                            Text("松开以添加音乐或歌词").font(.title2.bold())
                            Text("支持本地音频、文件夹、LRC 和 TXT").foregroundColor(.hint)
                        }
                    }.padding(10).allowsHitTesting(false)
            }
        }
        .onDrop(of:[UTType.fileURL], isTargeted:$dropping) { providers in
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
                else { player.importFiles(files.urls) }
            }
            return true
        }
        .preferredColorScheme(.dark).foregroundStyle(Color.chalk)
        .tint(.sun)
        .ignoresSafeArea()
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
    @ObservedObject var player: Player
    @ViewState private var query = ""
    @FocusState private var searching:Bool
    private var results: [Track] {
        query.isEmpty ? player.library.tracks : player.library.tracks.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:10) {
                Mark()
                Text("流光音乐").font(.system(size:17,weight:.bold))
                Spacer()
            }.padding(.leading,98).frame(height:56)
            HStack(spacing:9) {
                Text("本地音乐").font(.system(size:21,weight:.semibold))
                Text("\(player.library.tracks.count)").font(.system(size:13,weight:.medium,design:.rounded))
                    .foregroundStyle(Color.hint).padding(.horizontal,7).padding(.vertical,2)
                    .background(Color.white.opacity(0.075),in:Capsule())
                Spacer()
                if player.importing { ProgressView().controlSize(.small) }
                else if !player.library.tracks.isEmpty {
                    GlyphButton(icon:"plus",label:"添加音乐或文件夹  ⌘O",size:17,tint:.sun) { query = ""; player.openMusic() }
                }
            }.frame(height:33).padding(.horizontal,22).padding(.top,15)
            if player.library.tracks.isEmpty {
                VStack(spacing:0) {
                    Spacer()
                    ZStack {
                        RoundedRectangle(cornerRadius:15).fill(Color.white.opacity(0.055)).frame(width:65,height:70)
                            .rotationEffect(.degrees(-14)).offset(x:-8,y:-3)
                        RoundedRectangle(cornerRadius:15).fill(LinearGradient(colors:[Color(white:0.255),Color(white:0.17)],startPoint:.topLeading,endPoint:.bottomTrailing))
                            .overlay(RoundedRectangle(cornerRadius:15).stroke(Color.white.opacity(0.12)))
                            .frame(width:65,height:70).rotationEffect(.degrees(8)).offset(x:5)
                        Image(systemName:"music.note").font(.system(size:33,weight:.medium))
                            .foregroundStyle(.white.opacity(0.75)).offset(x:5).rotationEffect(.degrees(8))
                    }.padding(.bottom,27)
                    Text("拖入歌曲或文件夹").font(.system(size:15,weight:.medium))
                    Text("一同导入，自动匹配同名 LRC").font(.system(size:12)).foregroundStyle(Color.hint).padding(.top,8)
                    ActionPill(icon:"plus",title:"添加音乐",primary:true) { player.openMusic() }.padding(.top,25)
                    Spacer()
                }.padding(.bottom,72)
            } else {
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass").foregroundStyle(Color.hint)
                    TextField("搜索歌曲",text:$query).textFieldStyle(.plain).focused($searching)
                        .onExitCommand { query = ""; searching = false }
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(Color.hint) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal,11).frame(height:32).background(Color.white.opacity(0.065),in:RoundedRectangle(cornerRadius:8))
                    .padding(.horizontal,20).padding(.top,13).padding(.bottom,12)
                if results.isEmpty {
                    Text("未找到匹配的歌曲").foregroundStyle(Color.hint).padding(.top,40)
                    Spacer()
                } else {
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing:3) {
                                ForEach(results) { track in
                                    SongRow(track:track,selected:player.library.currentID == track.id,
                                            playing: player.playing && player.library.currentID == track.id,
                                            player:player, onChoose:{ searching = false })
                                    .id(track.id)
                                }
                            }.padding(.horizontal,10).padding(.bottom,12)
                        }
                        .onChange(of:player.library.currentID) { id in if let id { reader.scrollTo(id) } }
                        .onAppear { if let id = player.library.currentID { reader.scrollTo(id) } }
                    }
                }
            }
        }.frame(maxHeight:.infinity,alignment:.top)
    }
}

private struct SongRow: View {
    let track:Track
    let selected:Bool
    let playing:Bool
    let player:Player
    let onChoose:()->Void
    @ViewState private var hover = false
    var body: some View {
        HStack(spacing:11) {
            ZStack {
                RoundedRectangle(cornerRadius:8).fill(selected ? Color.sun.opacity(0.13) : Color.white.opacity(0.055))
                Image(systemName:hover ? (playing ? "pause.fill" : "play.fill") : (playing ? "waveform" : "music.note"))
                    .font(.system(size:15,weight:.medium)).foregroundStyle(selected ? Color.sun : Color.hint)
            }.frame(width:35,height:35)
            VStack(alignment:.leading,spacing:4) {
                Text(track.title).font(.system(size:13,weight:.medium)).foregroundStyle(selected ? Color.sun : Color.chalk)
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
            if hover {
                Menu {
                    songMenu
                } label: {
                    Image(systemName:"ellipsis").foregroundStyle(Color.hint).frame(width:22,height:26)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
        }
        .padding(.horizontal,11).frame(height:57)
        .background(selected ? Color.sun.opacity(0.084) : (hover ? Color.white.opacity(0.045) : Color.clear),in:RoundedRectangle(cornerRadius:10))
        .contentShape(Rectangle())
        .onTapGesture {
            onChoose()
            if selected { player.togglePlayback() } else { player.select(track.id,play:true) }
        }
        .onHover { hover = $0 }.contextMenu { songMenu }
        .help(track.title)
    }
    @ViewBuilder var songMenu: some View {
        Button(playing ? "暂停" : "播放") {
            if selected { player.togglePlayback() } else { player.select(track.id,play:true) }
        }
        Button(track.lyricURL == nil ? "添加歌词…" : "更换歌词…") { player.openLyrics(for:track.id) }
        if track.lyricURL != nil { Button("取消歌词关联") { player.attach(nil,to:track.id) } }
        Divider()
        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([track.url]) }
        Button("从曲库移除") { player.remove(track.id) }
    }
}

private struct Stage: View {
    @ObservedObject var player:Player
    private var empty:Bool { player.library.currentID == nil }
    private var artwork:NSImage { player.cover ?? Assets.dusk }
    var body:some View {
        ZStack {
            GeometryReader { geometry in
                Image(nsImage:artwork).resizable().scaledToFill()
                    .frame(width:geometry.size.width,height:geometry.size.height)
                    .clipped().blur(radius:72).opacity(0.27)
                    .mask(LinearGradient(colors:[.black.opacity(0.61),.black,.black.opacity(0.58),.clear],startPoint:.top,endPoint:.bottom))
            }.allowsHitTesting(false)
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
                                Button("在访达中显示歌词") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                                Divider()
                                Button("取消歌词关联") { if let id = player.library.currentID { player.attach(nil,to:id) } }
                            } label: { Image(systemName:"ellipsis.circle").font(.system(size:14)) }
                                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        }
                    }
                    Spacer()
                    if !empty || player.previewing {
                        GlyphButton(icon:player.locked ? "lock.fill" : "lock.open", label:player.locked ? "解锁桌面歌词" : "锁定桌面歌词并允许鼠标穿透",size:14,tint:player.locked ? .sun : .hint) { player.toggleLock() }
                        Rectangle().fill(Color.white.opacity(0.16)).frame(width:1,height:14).padding(.trailing,6)
                    }
                    Toggle("桌面歌词",isOn:Binding(get:{ player.desktopOn || player.previewing },set:{ player.setDesktop($0) }))
                        .toggleStyle(.switch).controlSize(.small).font(.system(size:13,weight:.medium))
                        .foregroundStyle(Color.chalk)
                        .help("播放时在桌面显示两行歌词  ⌘D")
                }
                .foregroundStyle(Color.chalk.opacity(0.82)).frame(height:56).padding(.horizontal,25)
                GeometryReader { proxy in
                    let h = proxy.size.height
                    let coverSize = min(proxy.size.width*0.53,min(empty ? 320 : 280, max(146,(h - (empty ? 185 : 257))*0.82)))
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
                                Text(issue).foregroundStyle(Color.hint)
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
                                    Text(player.lyricIssue ?? "这首歌还没有关联歌词").foregroundStyle(Color.hint)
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
                .shadow(color:.black.opacity(0.4),radius:13,y:9)
                .offset(x:size*0.24)
            Image(nsImage:image).resizable().interpolation(.high).scaledToFill()
                .frame(width:size,height:size)
                .clipShape(RoundedRectangle(cornerRadius:size*0.045,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:size*0.045,style:.continuous).strokeBorder(Color.white.opacity(0.13),lineWidth:1))
                .shadow(color:.black.opacity(0.48),radius:size*0.08,x:4,y:12)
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
            Line(text:clock.frame.next,progress:0,size:size)
                .frame(height:size*1.43)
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
                    .foregroundStyle(offset == 0 ? Color.chalk : Color.sun)
            }.help("正数表示提前，负数表示延后，点击重置")
            Button("延后") { player.adjust(-0.1) }.help("歌词延后 0.1 秒")
        }.font(.system(size:12)).buttonStyle(.plain).foregroundStyle(Color.hint)
            .padding(.horizontal,14).frame(height:32)
            .background(Color.white.opacity(0.05),in:Capsule())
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
                        Circle().fill(Color.sun)
                        Image(systemName:player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size:20,weight:.bold)).offset(x:player.playing ? 0 : 1.5).foregroundStyle(Color.ink)
                    }.frame(width:47,height:47).scaleEffect(playHover ? 1.055 : 1)
                }.buttonStyle(.plain).onHover{ playHover = $0 }
                .help(player.track == nil ? "添加本地音乐" : (player.playing ? "暂停  空格" : "播放  空格"))
                .accessibilityLabel(player.playing ? "暂停" : "播放")
                GlyphButton(icon:"forward.end.fill",label:"下一首  ⌘→",size:17) { player.step(1) }
                    .disabled(player.track == nil)
            }
            SeekBar(clock:player.clock,duration:player.duration) { t in player.seek(t) }
            HStack(spacing:9) {
                Menu {
                    ForEach(QueueMode.allCases,id:\.self) { m in
                        Button { player.mode = m } label: {
                            Label(m.title,systemImage:player.mode == m ? "checkmark" : m.icon)
                        }
                    }
                } label: { Image(systemName:player.mode.icon).font(.system(size:17,weight:.medium))
                        .foregroundStyle(player.mode == .sequential ? Color.chalk : Color.sun)
                        .frame(width:30,height:30)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(player.mode.title)
                GlyphButton(icon:player.volume == 0 ? "speaker.slash.fill" : (player.volume < 0.49 ? "speaker.wave.1.fill" : "speaker.wave.2.fill"),
                            label:player.volume == 0 ? "取消静音" : "静音",size:16) {
                    if player.volume > 0 { lastVolume = player.volume; player.volume = 0 }
                    else { player.volume = lastVolume }
                }
                Rail(value:player.volume,accent:.chalk,showDot:false) { player.volume = $0 }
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
            Text(time(clock.seconds)).foregroundStyle(Color.chalk)
            Rail(value:duration == 0 ? 0 : clock.seconds/duration,accent:.sun,showDot: duration>0) { seek($0*duration) }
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
                Capsule().fill(Color.white.opacity(0.16)).frame(height:4)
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
