import AppKit
import ScreenCaptureKit
import SwiftUI

@MainActor @Observable
final class ScrollCaptureSession {
    var theme: WorkspaceTheme { didSet { refresh() } }
    var onClose: (() -> Void)?
    private let clipboard: ClipboardMonitor
    private let panel = CapturePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
    private let outline = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                  backing: .buffered, defer: false)
    private var stream: SCStream?
    private var startup: Task<Void, Never>?
    private var closed = false
    let pixels: CGSize
    private(set) var keyboardNavigation = false
    private var sourceID: CGDirectDisplayID?
    private var sourceFrame = CGRect.zero
    private var sourceScale: CGFloat = 1
    private(set) var state: ScrollCaptureUpdate?
    private(set) var error: String?
    private(set) var exporting = false
    private var png: Data?
    private var alignmentWarning: Task<Void, Never>?
    private(set) var unaligned = false
    var canExport: Bool { !closed && !exporting && state?.preview != nil }
    @ObservationIgnored private(set) lazy var receiver = ScrollCaptureStream { [weak self] update in
        guard let self, !closed, !exporting, png == nil, error == nil else { return }
        state = update
        if update.outcome == .uncertain {
            if alignmentWarning == nil {
                alignmentWarning = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(600))
                    if !Task.isCancelled { self?.unaligned = true }
                }
            }
        } else {
            alignmentWarning?.cancel()
            alignmentWarning = nil
            unaligned = false
        }
        switch update.outcome {
        case .sizeLimit: interrupt(CaptureFailure.recording(uiText("已达截图上限", "Capture limit reached")))
        case .invalidFrame: interrupt(LibraryError.invalidImage)
        default: break
        }
    } interrupted: { [weak self] error in self?.interrupt(error) }

    init(theme: WorkspaceTheme, clipboard: ClipboardMonitor, pixels: CGSize) {
        self.pixels = pixels
        self.theme = theme
        self.clipboard = clipboard
    }

    static func controlsFrame(near area: CGRect, visible: CGRect) -> CGRect {
        let width = min(252, visible.width)
        let height = min(440, visible.height)
        let right = area.maxX + 10
        let left = area.minX - width - 10
        let x = right + width <= visible.maxX ? right : (left >= visible.minX ? left : visible.maxX - width)
        let y = min(visible.maxY - height, max(visible.minY, area.maxY - height))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    func start(display id: CGDirectDisplayID, rect: CGRect, frame: CGRect, screen: NSScreen) {
        for window in [outline, panel] {
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hidesOnDeactivate = false
            window.level = .floating
            window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
            window.isReleasedWhenClosed = false
        }
        outline.hasShadow = false
        outline.ignoresMouseEvents = true
        outline.setFrame(frame.insetBy(dx: -2, dy: -2), display: false)
        outline.contentView?.wantsLayer = true
        outline.contentView?.layer?.borderWidth = 2
        sourceID = id
        sourceFrame = screen.frame
        sourceScale = screen.backingScaleFactor
        panel.isMovableByWindowBackground = true
        panel.onPointerDown = { [weak self] in self?.keyboardNavigation = false }
        NotificationCenter.default.addObserver(self, selector: #selector(displayChanged),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        panel.setFrame(Self.controlsFrame(near: frame, visible: screen.visibleFrame), display: false)
        panel.captureKey = { [weak self] event in
            if event.keyCode == 48 { self?.keyboardNavigation = true }
            guard event.keyCode == 53, event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  self?.panel.attachedSheet == nil else { return false }
            self?.close()
            return true
        }
        refresh()
        outline.orderFrontRegardless()
        panel.orderFrontRegardless()
        startup = Task { [weak self] in
            do {
                guard let self else { return }
                let filter = try await captureFilter(display: id)
                try Task.checkCancellation()
                let config = SCStreamConfiguration()
                config.sourceRect = rect
                config.width = Int(pixels.width)
                config.height = Int(pixels.height)
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.minimumFrameInterval = CMTime(value: 1, timescale: 20)
                config.queueDepth = 3
                config.showsCursor = false
                config.capturesAudio = false
                let capture = SCStream(filter: filter, configuration: config, delegate: receiver)
                try capture.addStreamOutput(receiver, type: .screen, sampleHandlerQueue: receiver.queue)
                stream = capture
                try await capture.startCapture()
                if closed || Task.isCancelled {
                    try? await capture.stopCapture()
                    return
                }
                try await Task.sleep(for: .seconds(5))
                if state == nil {
                    interrupt(CaptureFailure.recording(uiText("未收到画面，请重新框选", "No frames received. Select the area again.")))
                }
            } catch { if !Task.isCancelled { self?.interrupt(error) } }
        }
    }

    private func captureFilter(display id: CGDirectDisplayID) async throws -> SCContentFilter {
        // The overlay can be visible before WindowServer publishes its ID to ScreenCaptureKit.
        let ids = [panel.windowNumber, outline.windowNumber]
        for delay in [0, 60, 120, 240] {
            if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            try Task.checkCancellation()
            guard let display = content.displays.first(where: { $0.displayID == id }) else {
                throw CaptureFailure.displayUnavailable
            }
            let excluded = content.windows.filter { ids.contains(Int($0.windowID)) }
            if excluded.contains(where: { Int($0.windowID) == panel.windowNumber }) {
                return SCContentFilter(display: display, excludingWindows: excluded)
            }
        }
        throw CaptureFailure.recording(uiText("无法排除预览面板，请重新框选", "Could not exclude the preview. Select the area again."))
    }

    func refresh() {
        theme.apply(to: panel)
        outline.contentView?.layer?.borderColor = theme.nsAccent.cgColor
        let host = NSHostingView(rootView: ScrollCaptureControls(session: self).environment(\.workspaceTheme, theme))
        host.sizingOptions = []
        panel.contentView = host
    }

    func showControls() { panel.makeKeyAndOrderFront(nil) }

    private func interrupt(_ reason: Error) {
        guard !closed, !exporting, png == nil, error == nil else { return }
        error = reason.localizedDescription
        stopStream()
    }

    @objc private func displayChanged() {
        guard let sourceID, let sourceScreen = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == sourceID
        }),
              sourceScreen.frame == sourceFrame, sourceScreen.backingScaleFactor == sourceScale else {
            interrupt(CaptureFailure.displayUnavailable)
            return
        }
    }

    @objc private func spaceChanged() {
        interrupt(CaptureFailure.recording(uiText("桌面已切换，截图已停止", "Capture stopped because the desktop changed.")))
    }

    private func stopStream() {
        NotificationCenter.default.removeObserver(self, name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.removeObserver(self, name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        alignmentWarning?.cancel()
        startup?.cancel()
        startup = nil
        stream?.stopCapture(completionHandler: nil)
        stream = nil
        outline.orderOut(nil)
    }

    func copy() {
        export { [clipboard] data in try clipboard.copyCapture(.image(data)) }
    }

    func save() {
        guard canExport, panel.attachedSheet == nil else { return }
        receiver.setChoosingDestination(true)
        let save = NSSavePanel()
        save.allowedContentTypes = [.png]
        save.nameFieldStringValue = uiText("滚动截图.png", "Scrolling Screenshot.png")
        save.beginSheetModal(for: panel) { [weak self] result in
            guard let self, !closed else { return }
            guard result == .OK, let url = save.url else {
                receiver.setChoosingDestination(false)
                return
            }
            self.save(to: url)
        }
    }

    func save(to url: URL) {
        export { data in try data.write(to: url, options: .atomic) }
    }

    private func export(_ output: @escaping (Data) throws -> Void) {
        guard canExport else { return }
        exporting = true
        error = nil
        stopStream()
        let deliver: @MainActor @Sendable (Result<Data, Error>) -> Void = { [weak self] result in
            guard let self, !closed else { return }
            exporting = false
            do {
                let data = try result.get()
                png = data
                try output(data)
                close()
            } catch { self.error = error.localizedDescription }
        }
        if let png { deliver(.success(png)) }
        else { receiver.finish(deliver) }
    }

    func close() {
        guard !closed else { return }
        closed = true
        stopStream()
        if let sheet = panel.attachedSheet { panel.endSheet(sheet, returnCode: .cancel) }
        panel.orderOut(nil)
        panel.contentView = nil
        onClose?()
    }
}
