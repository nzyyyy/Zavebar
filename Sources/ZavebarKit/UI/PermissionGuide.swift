import AppKit
import SwiftUI

/// A nonactivating companion to System Settings. Never inspect its controls or capture pixels.
@MainActor @Observable
final class PermissionGuide {
    enum Pane: String, CaseIterable {
        case clipboard = "Pasteboard", screen = "ScreenCapture", accessibility = "Accessibility", microphone = "Microphone"

        var title: String {
            switch self {
            case .clipboard: uiText("剪贴板访问", "Clipboard Access")
            case .screen: uiText("屏幕与系统音频录制", "Screen & System Audio Recording")
            case .accessibility: uiText("辅助功能", "Accessibility")
            case .microphone: uiText("麦克风", "Microphone")
            }
        }

        var instruction: String {
            switch self {
            case .clipboard: uiText("找到 Zavebar，将剪贴板访问设为「始终允许」。", "Find Zavebar and set clipboard access to Always Allow.")
            case .screen: uiText("打开 Zavebar 旁的开关。列表中没有时，先复制应用路径，再点「+」。", "Turn on Zavebar. If missing, copy the app path and click “+”.")
            case .accessibility: uiText("点「+」，从最近请求的应用中选择 Zavebar。找不到时可复制应用路径。", "Click “+” and select Zavebar from recent requests. If missing, copy the app path.")
            case .microphone: uiText("在麦克风列表中打开 Zavebar 旁的开关。", "Turn on Zavebar in the Microphone list.")
            }
        }
    }

    let pane: Pane
    let panel: NSPanel
    private(set) var status: PermissionCenter.Status = .missing
    var completed: Bool { status == .granted || status == .restart }
    var shouldReturn: Bool { status == .granted }
    var offersPath: Bool { pane == .screen || pane == .accessibility }
    private(set) var pathCopied = false
    private(set) var copyFailed = false

    func copyPath() {
        guard let center else { return }
        do {
            try center.copyApplicationPath()
            pathCopied = true
            copyFailed = false
        } catch {
            pathCopied = false
            copyFailed = true
        }
    }

    var instruction: String {
        if status == .restart { return uiText("请在系统提示中选「退出并重新打开」。若选了「稍后」，可返回 Zavebar 手动重启。", "Choose Quit & Reopen when prompted. If you chose Later, return to Zavebar and reopen manually.") }
        if completed { return uiText("授权成功，正在返回 Zavebar…", "Access granted. Returning to Zavebar…") }
        if copyFailed { return uiText("路径复制失败，请重试。", "Couldn’t copy the path. Try again.") }
        if pathCopied { return uiText("点「+」后按 ⇧⌘G，按 ⌘V 粘贴路径，回车后点「打开」。", "Click “+”, press ⇧⌘G, paste with ⌘V, press Return and click Open.") }
        return pane.instruction
    }

    @ObservationIgnored private var follow: Task<Void, Never>?
    @ObservationIgnored private weak var center: PermissionCenter?

    init(_ pane: Pane, theme: WorkspaceTheme, center: PermissionCenter) {
        self.pane = pane
        self.center = center
        panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 268, height: pane == .screen || pane == .accessibility ? 192 : 150),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.appearance = theme.appearanceName.flatMap { NSAppearance(named: $0) }
        let view = GuideHostingView(rootView: PermissionGuideCard(guide: self, theme: theme))
        view.sizingOptions = []
        panel.contentView = view
    }

    enum Step { case wait, follow, dismiss, returnToApp }

    struct Progress {
        private var displayed = false
        private var waiting = 0
        private var successTicks = 0

        mutating func step(settingsActive: Bool, completed: Bool) -> Step {
            guard settingsActive else {
                // Allow time for LaunchServices, but never reactivate over a different app.
                waiting += 1
                return displayed || waiting > 30 ? .dismiss : .wait
            }
            displayed = true
            successTicks = completed ? successTicks + 1 : 0
            return successTicks >= 5 ? .returnToApp : .follow
        }
    }

    func start() {
        follow = Task { [weak self] in
            var progress = Progress()
            while let self, !Task.isCancelled {
                let app = NSWorkspace.shared.frontmostApplication
                let active = app?.bundleIdentifier == "com.apple.systempreferences"
                switch progress.step(settingsActive: active, completed: shouldReturn) {
                case .wait: break
                case .follow:
                    if let app { position(beside: app.processIdentifier) }
                    if !panel.isVisible { panel.orderFrontRegardless() }
                case .dismiss: finish(returning: false); return
                case .returnToApp: finish(returning: true); return
                }
                do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            }
        }
    }

    func stop() {
        follow?.cancel()
        follow = nil
        panel.orderOut(nil)
        panel.contentView = nil
        center = nil
    }

    func finish(returning: Bool) {
        center?.finishGuide(returning: returning)
    }

    func update(_ status: PermissionCenter.Status) {
        self.status = status
    }

    private func position(beside pid: pid_t) {
        let screens = NSScreen.screens
        guard let primary = screens.first else { return }
        let bounds = CaptureTools.visibleWindows()
            .filter { $0.processID == pid && !$0.isMenuBar }
            .map(\.frame).max { $0.width * $0.height < $1.width * $1.height }
        let window = bounds.map {
            CGRect(x: $0.minX, y: primary.frame.maxY - $0.maxY, width: $0.width, height: $0.height)
        }
        let screen = window.flatMap { rect in
            screens.max {
                let a = $0.frame.intersection(rect), b = $1.frame.intersection(rect)
                return a.width * a.height < b.width * b.height
            }
        } ?? screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? primary
        let origin = Self.origin(window: window, visible: screen.visibleFrame, size: panel.frame.size)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    static func origin(window: CGRect?, visible: CGRect, size: CGSize) -> CGPoint {
        let area = visible.insetBy(dx: 12, dy: 12)
        let right = area.maxX - size.width
        let top = area.maxY - size.height
        guard let window, window.intersects(area) else { return CGPoint(x: area.minX, y: area.minY) }
        let y = max(area.minY, min(top, window.maxY - size.height))
        if window.maxX + 12 <= right { return CGPoint(x: window.maxX + 12, y: y) }
        if window.minX - 12 - size.width >= area.minX {
            return CGPoint(x: window.minX - 12 - size.width, y: y)
        }
        let x = max(area.minX, min(right, window.minX))
        if window.minY - 12 - size.height >= area.minY {
            return CGPoint(x: x, y: window.minY - 12 - size.height)
        }
        if window.maxY + 12 <= top { return CGPoint(x: x, y: window.maxY + 12) }
        return CGPoint(x: area.minX, y: area.minY)
    }
}

private final class GuideHostingView: NSHostingView<PermissionGuideCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct PermissionGuideCard: View {
    let guide: PermissionGuide
    let theme: WorkspaceTheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                FoldIcon("shield", size: 17).foregroundStyle(theme.accent)
                Text(guide.pane.title).font(theme.titleFont(15))
                Spacer()
                Button { guide.finish(returning: false) } label: { FoldIcon("xmark", size: 13) }
                    .accessibilityLabel(uiText("关闭授权引导", "Close Permission Guide")).help(uiText("关闭授权引导", "Close Permission Guide"))
            }
            Text(guide.instruction)
                .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            if guide.offersPath && !guide.completed {
                Button { guide.copyPath() } label: {
                    HStack(spacing: 8) {
                        Image(nsImage: FoldBrand.image).resizable().frame(width: 25, height: 25)
                        Text("Zavebar.app").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Text(guide.pathCopied ? uiText("已复制路径", "Path copied") : uiText("复制应用路径", "Copy App Path"))
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(theme.accent)
                    }
                }
                .background(theme.surface, in: FoldShape())
                .accessibilityLabel(uiText("复制 Zavebar 应用路径", "Copy Zavebar App Path"))
                .help(uiText("复制当前运行的 Zavebar.app 的完整路径", "Copy the full path of the running Zavebar.app"))
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if guide.completed {
                    FoldIcon("checkmark.circle", size: 17)
                        .transition(reduceMotion ? .identity : .scale.combined(with: .opacity))
                }
                Text(guide.status == .restart ? uiText("需重新打开", "Reopen required") : guide.completed ? uiText("已授权", "Allowed") : uiText("等待授权", "Waiting for access"))
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Button(uiText("返回 Zavebar", "Return to Zavebar")) { guide.finish(returning: true) }
            }
            .foregroundStyle(guide.completed ? theme.accent : theme.muted)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: guide.completed)
        }
        .buttonStyle(WorkspaceControlStyle())
        .foregroundStyle(theme.ink)
        .padding(.horizontal, 15).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.canvas, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(theme.line))
        .workspaceTheme(theme)
    }
}
