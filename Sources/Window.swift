import AppKit
import SwiftUI

@MainActor
enum PlayerWindow {
    static func make(player: Player) -> NSWindow {
        let frame = NSRect(x:0,y:0,width:1100,height:720)
        let window = NSWindow(contentRect:frame,styleMask:[.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.title = "流光音乐"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named:.aqua)
        window.backgroundColor = NSColor(white:0.98,alpha:1)
        window.minSize = NSSize(width:868,height:606)
        window.contentView = NSHostingView(rootView:MainView(player:player))
        // The search field should not consume playback shortcuts at launch.
        window.initialFirstResponder = window.contentView
        window.setContentSize(frame.size)
        window.center()
        return window
    }
}
