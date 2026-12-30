import AppKit

struct DesktopOptions: Codable, Equatable {
    var locked = false
    var passesMouse = false
    var opacity: CGFloat = 1
    var edge: PinDockEdge?
    var stack: UUID?
    var closedAt: Date?
}

@MainActor
private final class DesktopAction: NSMenuItem {
    let handler: () -> Void

    init(_ label: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: label, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("Programmatic menu only") }
    @objc private func run() { handler() }
}

extension NSMenu {
    @MainActor @discardableResult
    func desktopAction(_ label: String, _ handler: @escaping () -> Void) -> NSMenuItem {
        let item = DesktopAction(label, handler: handler)
        addItem(item)
        return item
    }
}

@MainActor
class DesktopPanel: NSPanel, NSMenuDelegate {
    var pinID = UUID()
    weak var shelf: PinShelf?
    var locked = false
    var passesMouse = false
    var onChange: (() -> Void)?
    var contentActions: ((NSMenu) -> Void)?
    var commit: (() -> Bool)?
    var expandContent: (() -> Void)?
    private var menuOpen = false
    var busy: Bool {
        inLiveResize || menuOpen || attachedSheet != nil ||
            (isKeyWindow && firstResponder is NSTextView) || childWindows?.contains(where: \.isVisible) == true
    }
    var canDock: Bool { attachedSheet == nil }
    var dockTitle: String { title }
    var isPreview: Bool { false }
    var options: DesktopOptions {
        let tab = shelf?.tabs[pinID]
        return DesktopOptions(locked: locked, passesMouse: passesMouse, opacity: alphaValue,
                              edge: tab?.edge, stack: tab?.onStep == nil ? nil : tab?.selected)
    }

    func restoreOptions(_ options: DesktopOptions) {
        locked = options.locked
        applyLock()
        alphaValue = min(1, max(0.25, options.opacity))
        setPassThrough(options.passesMouse)
    }

    func setPassThrough(_ passes: Bool) {
        passesMouse = passes
        ignoresMouseEvents = passes
    }

    func applyLock() {
        isMovable = !locked
        if locked { styleMask.remove(.resizable) } else { styleMask.insert(.resizable) }
    }

    func toggleLock() {
        locked.toggle()
        applyLock()
        onChange?()
    }

    func finishDesktopEditing() -> Bool {
        attachedSheet == nil && (commit?() ?? true)
    }

    func showDesktopMenu() {
        let menu = NSMenu()
        menu.delegate = self
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    func menuWillOpen(_ menu: NSMenu) { menuOpen = true }
    func menuDidClose(_ menu: NSMenu) { menuOpen = false }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        contentActions?(menu)
        addWindowActions(to: menu)
    }

    func addWindowActions(to menu: NSMenu) {
        if menu.numberOfItems > 0 { menu.addItem(.separator()) }
        let id = pinID
        if !locked, let tab = shelf?.tabs[id] {
            if tab.onStep != nil {
                menu.desktopAction(uiText("上一张", "Previous")) { [weak shelf] in shelf?.step(id, by: -1) }
                menu.desktopAction(uiText("下一张", "Next")) { [weak shelf] in shelf?.step(id, by: 1) }
                menu.desktopAction(uiText("解散堆叠", "Unstack")) { [weak shelf] in shelf?.splitStack(id) }
            }
            menu.desktopAction(uiText("解除边缘停靠", "Undock")) { [weak shelf] in shelf?.undock(id) }
        } else if !locked && canDock {
            menu.desktopAction(uiText("收纳到边缘", "Dock to Edge")) { [weak shelf] in shelf?.stash(id) }
        }
        menu.desktopAction(locked ? uiText("解锁", "Unlock") : uiText("锁定", "Lock")) { [weak self] in self?.toggleLock() }
        menu.desktopAction(uiText("开启鼠标穿透", "Enable Click-Through")) { [weak self] in
            guard let self, finishDesktopEditing() else { return }
            setPassThrough(true)
            onChange?()
        }
        if !isPreview {
            let opacity = NSMenu()
            for value in [100, 85, 70, 50, 25] {
                let amount = CGFloat(value) / 100
                let item = opacity.desktopAction("\(value)%") { [weak self] in
                    self?.alphaValue = amount
                    self?.onChange?()
                }
                item.state = abs(alphaValue - amount) < 0.001 ? .on : .off
            }
            menu.addItem(withTitle: uiText("透明度", "Opacity"), action: nil, keyEquivalent: "").submenu = opacity
        }
        menu.addItem(.separator())
        menu.desktopAction(uiText("关闭", "Close")) { [weak self] in
            guard let self, finishDesktopEditing() else { return }
            close()
        }
    }
}
