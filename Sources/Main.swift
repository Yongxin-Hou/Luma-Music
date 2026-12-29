import AppKit
import SwiftUI

@main
enum Luma {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.setActivationPolicy(.regular)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private lazy var player = Player()
    private var window: NSWindow!
    private var keys: Any?
    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        window = PlayerWindow.make(player:player)
        window.setFrameAutosaveName("LumaMainWindow")
        showMain()
        keys = NSEvent.addLocalMonitorForEvents(matching:.keyDown) { [weak self] event in
            guard let self, self.window.isKeyWindow, NSApp.modalWindow == nil,
                  self.window.attachedSheet == nil,
                  !(self.window.firstResponder is NSTextView),
                  event.modifierFlags.intersection([.option,.control,.command,.shift]).isEmpty else { return event }
            switch event.keyCode {
            case 49: if !event.isARepeat { self.togglePlay() }
            case 123: self.player.seek(self.player.clock.seconds-5)
            case 124: self.player.seek(self.player.clock.seconds+5)
            default: return event
            }
            return nil
        }
    }
    func application(_ application:NSApplication,open urls:[URL]) {
        player.importFiles(urls)
        if window != nil { showMain() }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        showMain()
        return true
    }
    func applicationWillTerminate(_ notification:Notification) {
        if let keys { NSEvent.removeMonitor(keys) }
        player.shutdown()
    }
    @objc private func showMain() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc private func openFiles() { showMain(); player.openMusic(into:player.importDestination) }
    @objc private func importFolder() { showMain(); player.openFolder() }
    @objc private func createFolder() { showMain(); player.promptFolder() }
    @objc private func findSongs() {
        showMain()
        NotificationCenter.default.post(name:.findSongs,object:nil)
    }
    @objc private func chooseLyrics() { showMain(); player.openLyrics() }
    @objc private func togglePlay() { player.togglePlayback() }
    @objc private func previous() { player.step(-1) }
    @objc private func next() { player.step(1) }
    @objc private func toggleDesktop() { player.setDesktop(!(player.previewing || player.desktopOn)) }
    @objc private func toggleLock() { player.toggleLock() }
    @objc private func advance() { player.adjust(0.1) }
    @objc private func delay() { player.adjust(-0.1) }
    @objc private func reset() { player.adjust(0) }
    @objc private func showGuide() {
        if let file = Bundle.main.url(forResource:"使用说明",withExtension:"txt") {
            NSWorkspace.shared.open(file)
        }
    }
    @objc private func showPrivacy() {
        if let file = Bundle.main.url(forResource:"隐私政策",withExtension:"html") {
            NSWorkspace.shared.open(file)
        }
    }
    @objc private func clearLibrary() { player.clearLibrary() }
    private func installMenus() {
        let bar = NSMenu()
        func submenu(_ title:String) -> NSMenu {
            let root = NSMenuItem(title:title,action:nil,keyEquivalent:"")
            let menu = NSMenu(title:title)
            root.submenu = menu
            bar.addItem(root)
            return menu
        }
        func add(_ menu:NSMenu,_ title:String,_ action:Selector,_ key:String = "",_ flags:NSEvent.ModifierFlags = [.command],_ responder:Bool = false) {
            let item = NSMenuItem(title:title,action:action,keyEquivalent:key)
            if !responder { item.target = self }
            item.keyEquivalentModifierMask = flags
            menu.addItem(item)
        }
        let app = submenu("流光音乐")
        add(app,"关于流光音乐",#selector(NSApplication.orderFrontStandardAboutPanel(_:)),"",[],true)
        add(app,"隐私政策",#selector(showPrivacy))
        app.addItem(.separator())
        add(app,"隐藏流光音乐",#selector(NSApplication.hide(_:)),"h",[.command],true)
        add(app,"隐藏其他",#selector(NSApplication.hideOtherApplications(_:)),"h",[.command,.option],true)
        app.addItem(.separator())
        add(app,"退出流光音乐",#selector(NSApplication.terminate(_:)),"q",[.command],true)
        let file = submenu("文件")
        add(file,"添加音乐或文件夹…",#selector(openFiles),"o")
        add(file,"导入文件夹…",#selector(importFolder),"o",[.command,.shift])
        add(file,"新建文件夹…",#selector(createFolder),"n",[.command,.shift])
        add(file,"添加或更换歌词…",#selector(chooseLyrics),"l")
        add(file,"清空曲库与文件授权…",#selector(clearLibrary))
        file.addItem(.separator())
        add(file,"关闭窗口",#selector(NSWindow.performClose(_:)),"w",[.command],true)
        let edit = submenu("编辑")
        add(edit,"剪切",#selector(NSText.cut(_:)),"x",[.command],true)
        add(edit,"复制",#selector(NSText.copy(_:)),"c",[.command],true)
        add(edit,"粘贴",#selector(NSText.paste(_:)),"v",[.command],true)
        add(edit,"全选",#selector(NSText.selectAll(_:)),"a",[.command],true)
        edit.addItem(.separator())
        add(edit,"搜索歌曲",#selector(findSongs),"f")
        let play = submenu("播放")
        add(play,"播放或暂停",#selector(togglePlay),"p")
        add(play,"上一首",#selector(previous),"\u{f702}")
        add(play,"下一首",#selector(next),"\u{f703}")
        let lyric = submenu("歌词")
        add(lyric,"显示桌面歌词",#selector(toggleDesktop),"d")
        add(lyric,"锁定桌面歌词",#selector(toggleLock),"k")
        lyric.addItem(.separator())
        add(lyric,"歌词提前 0.1 秒",#selector(advance),"[")
        add(lyric,"歌词延后 0.1 秒",#selector(delay),"]")
        add(lyric,"重置歌词时间",#selector(reset),"0")
        let win = submenu("窗口")
        add(win,"显示播放器",#selector(showMain),"1")
        add(win,"最小化",#selector(NSWindow.performMiniaturize(_:)),"m",[.command],true)
        NSApp.windowsMenu = win
        let help = submenu("帮助")
        add(help,"流光音乐使用说明",#selector(showGuide))
        add(help,"隐私政策",#selector(showPrivacy))
        NSApp.helpMenu = help
        NSApp.mainMenu = bar
    }
    func validateMenuItem(_ item:NSMenuItem) -> Bool {
        switch item.action {
        case #selector(clearLibrary): return !player.importing && (!player.library.tracks.isEmpty || !player.folders.isEmpty)
        case #selector(toggleDesktop): item.state = (player.desktopOn || player.previewing) ? .on : .off
        case #selector(toggleLock): item.state = player.locked ? .on : .off
        case #selector(chooseLyrics),#selector(previous),#selector(next): return player.library.currentID != nil
        case #selector(advance),#selector(delay),#selector(reset): return player.lyrics != nil
        default: break
        }
        return true
    }
}
