import AppKit
import CoreText

/// Shapes the entire line once, then moves a clipping edge across the same
/// glyphs. Cluster boundaries preserve the widths of Chinese, Latin and emoji.
@MainActor
final class KaraokeLineView: NSView {
    private var text = ""
    private var progress = 0.0
    private var size: CGFloat = 34
    private var outline = true
    private var preparedWidth: CGFloat = -1
    private var base: CTLine?
    private var white: CTLine?
    private var gold: CTLine?
    private var positions = [CGFloat]()
    private var width: CGFloat = 0
    private var baselineOffset: CGFloat = 0
    override var isOpaque: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(text: String, progress: Double, fontSize: CGFloat, outlined: Bool) {
        let reshape = text != self.text || size != fontSize || outline != outlined
        if reshape {
            self.text = text
            self.size = fontSize
            self.outline = outlined
            preparedWidth = -1
            setAccessibilityLabel(text)
        }
        if reshape || progress != self.progress {
            self.progress = max(0,min(1,progress))
            needsDisplay = true
        }
    }

    private func prepare() {
        preparedWidth = bounds.width
        let margin = outline ? 28.0 : 12.0
        let available = max(1,bounds.width - margin)
        var font = NSFont.systemFont(ofSize: size, weight: outline ? .bold : .semibold)
        func shape(_ color: NSColor, stroke: Bool) -> CTLine {
            var attributes: [NSAttributedString.Key: Any] = [.font:font, .foregroundColor:color]
            if stroke {
                attributes[.strokeWidth] = -5.6
                attributes[.strokeColor] = NSColor.black.withAlphaComponent(0.93)
            }
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        }
        let unsung = outline ? NSColor.white : NSColor(srgbRed:0.28,green:0.34,blue:0.35,alpha:1)
        var whiteLine = shape(unsung,stroke: outline)
        let natural = CGFloat(CTLineGetTypographicBounds(whiteLine,nil,nil,nil))
        if natural > available {
            let reduced = max(outline ? min(22,size) : 15, size * available / natural)
            font = NSFont.systemFont(ofSize: reduced, weight: outline ? .bold : .semibold)
            whiteLine = shape(unsung,stroke: outline)
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        width = CGFloat(CTLineGetTypographicBounds(whiteLine,&ascent,&descent,nil))
        baselineOffset = (descent - ascent) / 2
        base = whiteLine
        white = outline ? shape(.white,stroke:false) : whiteLine
        let sung = outline ? NSColor(srgbRed:1,green:212/255,blue:59/255,alpha:1)
                           : NSColor(srgbRed:0.015,green:0.48,blue:0.40,alpha:1)
        gold = shape(sung,stroke:false)
        positions = [0]
        var index = 0
        for character in text {
            index += character.utf16.count
            positions.append(CTLineGetOffsetForStringIndex(whiteLine,index,nil))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty, let cg = NSGraphicsContext.current?.cgContext else { return }
        if preparedWidth != bounds.width { prepare() }
        guard let base, let white, let gold else { return }
        let n = positions.count-1
        let span = progress*Double(n)
        let i = min(n-1,Int(span))
        let edge = positions[i] + (positions[i+1]-positions[i]) * (span-Double(i))
        let margin: CGFloat = outline ? 14 : 6
        var x = bounds.midX - width/2
        if x<margin { x = max(bounds.width-margin-width,min(margin,bounds.midX-edge)) }
        let point = CGPoint(x:x, y:(bounds.midY+baselineOffset).rounded())
        cg.saveGState()
        cg.textMatrix = .identity
        cg.textPosition = point
        if outline {
            cg.saveGState()
            cg.setShadow(offset:CGSize(width:0,height:-2),blur:4,color:NSColor.black.withAlphaComponent(0.86).cgColor)
            CTLineDraw(base,cg)
            cg.restoreGState()
            // Redraw over the interior half of the stroke. Dense Chinese
            // characters would otherwise lose their white strokes.
            cg.textPosition = point
        }
        CTLineDraw(white,cg)
        cg.restoreGState()
        if progress > 0 {
            cg.saveGState()
            if progress < 1 { cg.clip(to:CGRect(x:0,y:0,width:max(0,x+edge),height:bounds.height)) }
            cg.textMatrix = .identity
            cg.textPosition = point
            CTLineDraw(gold,cg)
            cg.restoreGState()
        }
    }
}

private final class LyricPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
private final class OverlayCanvas: NSView {
    var hover: (Bool)->Void = { _ in }
    private var tracking: NSTrackingArea?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with:event) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let zone = NSTrackingArea(rect:.zero,options:[.activeAlways,.mouseEnteredAndExited,.inVisibleRect],owner:self,userInfo:nil)
        tracking = zone
        addTrackingArea(zone)
    }
    override func mouseEntered(with event: NSEvent) { hover(true) }
    override func mouseExited(with event: NSEvent) { hover(false) }
}

@MainActor
final class DesktopLyrics: NSObject, NSWindowDelegate {
    var onHide: () -> Void = {}
    var onTogglePlayback: () -> Void = {}
    var onToggleLock: () -> Void = {}
    private let panel = LyricPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel], backing:.buffered,defer:false)
    private let canvas = OverlayCanvas()
    private let first = KaraokeLineView()
    private let second = KaraokeLineView()
    private let tools = NSStackView()
    private let play = NSButton()
    private var playing = false
    private var visible = false
    private var fontSize: CGFloat = 36
    private var current = "", next = ""
    private var progress = 0.0
    private let defaults: UserDefaults
    private var hover = false
    private var savedCenter: CGPoint?
    private var placing = false
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        super.init()
        if defaults.double(forKey:"lyricSize") > 0 { fontSize = max(22,min(64,defaults.double(forKey:"lyricSize"))) }
        if let value = defaults.string(forKey:"lyricCenter") { savedCenter = NSPointFromString(value) }
        panel.isReleasedWhenClosed = false
        panel.title = "流光 · 桌面歌词"
        panel.delegate = self
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle]
        panel.contentView = canvas
        canvas.wantsLayer = true
        canvas.layer?.cornerRadius = 18
        canvas.addSubview(first)
        canvas.addSubview(second)
        canvas.addSubview(tools)
        canvas.hover = { [weak self] state in self?.showTools(state) }
        tools.orientation = .horizontal
        tools.alignment = .centerY
        tools.spacing = 11
        let drag = NSTextField(labelWithString:"拖动歌词调整位置")
        drag.font = .systemFont(ofSize:12,weight:.medium)
        drag.textColor = NSColor.white.withAlphaComponent(0.75)
        tools.addArrangedSubview(drag)
        add(play,"play.fill","播放或暂停",#selector(togglePlay))
        add(NSButton(),"textformat.size.smaller","缩小歌词",#selector(smaller))
        add(NSButton(),"textformat.size.larger","放大歌词",#selector(larger))
        add(NSButton(),"lock.open","锁定并允许鼠标穿透，可在主窗口解锁",#selector(lock))
        add(NSButton(),"xmark","关闭桌面歌词",#selector(hide))
        showTools(false)
        NotificationCenter.default.addObserver(self,selector:#selector(place),name:NSApplication.didChangeScreenParametersNotification,object:nil)
    }

    private func add(_ button:NSButton, _ name:String,_ title:String,_ action:Selector) {
        button.image = NSImage(systemSymbolName:name,accessibilityDescription:title)
        button.imagePosition = .imageOnly
        button.isBordered = false
        button.contentTintColor = .white
        button.toolTip = title
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant:27).isActive = true
        button.heightAnchor.constraint(equalToConstant:26).isActive = true
        tools.addArrangedSubview(button)
    }

    private func showTools(_ value:Bool) {
        hover = value && !panel.ignoresMouseEvents
        tools.isHidden = !hover
        canvas.layer?.backgroundColor = hover ? NSColor(white:0.05,alpha:0.76).cgColor : NSColor.clear.cgColor
    }

    @objc private func togglePlay() { onTogglePlayback() }
    @objc private func smaller() { resize(-2) }
    @objc private func larger() { resize(2) }
    @objc private func lock() { onToggleLock() }
    @objc private func hide() { onHide() }
    private func resize(_ delta:CGFloat) {
        fontSize = min(64,max(22,fontSize+delta))
        defaults.set(fontSize,forKey:"lyricSize")
        place()
        render()
    }
    @objc private func place() {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(savedCenter ?? NSPoint(x:-99999,y:-99999)) }) ?? NSScreen.main else { return }
        let area = screen.visibleFrame
        let width = min(area.width-20, max(700, min(1180,area.width*0.76)))
        let h = ceil(fontSize*1.42)
        let height = h*2+48
        let target = savedCenter ?? CGPoint(x:area.midX,y:area.minY+height/2+46)
        let x = min(area.maxX-width,max(area.minX,target.x-width/2))
        let y = min(area.maxY-height,max(area.minY,target.y-height/2))
        placing = true
        panel.setFrame(CGRect(x:x.rounded(),y:y.rounded(),width:width,height:height),display:true)
        placing = false
        tools.frame = CGRect(x:floor((width-tools.fittingSize.width)/2),y:height-34,width:tools.fittingSize.width,height:26)
        first.frame = CGRect(x:10,y:h+9,width:width-20,height:h)
        second.frame = CGRect(x:10,y:9,width:width-20,height:h)
    }

    func windowDidMove(_ notification: Notification) {
        guard !placing, visible else { return }
        let center = CGPoint(x:panel.frame.midX,y:panel.frame.midY)
        savedCenter = center
        defaults.set(NSStringFromPoint(center),forKey:"lyricCenter")
    }

    func update(current:String,next:String,progress:Double,playing:Bool) {
        self.current = current
        self.next = next
        self.progress = progress
        if self.playing != playing {
            self.playing = playing
            play.image = NSImage(systemSymbolName: playing ? "pause.fill" : "play.fill",accessibilityDescription:playing ? "暂停" : "播放")
        }
        render()
    }
    private func render() {
        first.configure(text:current,progress:progress,fontSize:fontSize,outlined:true)
        second.configure(text:next,progress:0,fontSize:fontSize,outlined:true)
    }
    func setVisible(_ value:Bool) {
        guard value != visible else { return }
        visible = value
        if value {
            place()
            panel.orderFrontRegardless()
            showTools(panel.frame.contains(NSEvent.mouseLocation))
        } else {
            showTools(false)
            panel.orderOut(nil)
        }
    }
    func setLocked(_ value:Bool) {
        panel.ignoresMouseEvents = value
        showTools(!value && panel.frame.contains(NSEvent.mouseLocation))
    }
}
