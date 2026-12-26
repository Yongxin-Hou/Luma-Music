import AppKit
import SwiftUI

@MainActor
enum PlayerWindow {
    static func make(player: Player) -> NSWindow {
        let frame = NSRect(x:0,y:0,width:1000,height:690)
        let window = NSWindow(contentRect:frame,styleMask:[.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.title = "流光音乐"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named:.darkAqua)
        window.backgroundColor = NSColor(white:0.08,alpha:1)
        window.minSize = NSSize(width:868,height:606)
        window.contentView = NSHostingView(rootView:MainView(player:player))
        window.setContentSize(frame.size)
        window.center()
        return window
    }
}
