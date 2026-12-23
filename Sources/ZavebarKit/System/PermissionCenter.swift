import AppKit
import AVFoundation
import Observation
import ScreenCaptureKit

@MainActor @Observable
final class PermissionCenter {
    enum Status: String {
        case granted, missing, denied, restricted, ask, checking, restart, unknown

        var title: String {
            switch self {
            case .granted: uiText("已授权", "Allowed")
            case .missing: uiText("未授权", "Not allowed")
            case .denied: uiText("已拒绝", "Denied")
            case .restricted: uiText("受限制", "Restricted")
            case .ask: uiText("每次询问", "Ask Each Time")
            case .checking: uiText("检查中…", "Checking…")
            case .restart: uiText("需重新打开", "Reopen required")
            case .unknown: uiText("检查失败", "Check failed")
            }
        }
    }

    private(set) var screen: Status = .checking
    private(set) var accessibility: Status = .checking
    private(set) var microphone: Status = .checking
    private(set) var clipboard: Status = .checking
    var message: String?
    @ObservationIgnored private(set) var guide: PermissionGuide?
    @ObservationIgnored var openSettings: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var check: Task<Void, Never>?
    @ObservationIgnored private var requestedScreen = false
    @ObservationIgnored private var wasAllowed: Bool?
    @ObservationIgnored private weak var host: NativeSettingsController?

    @ObservationIgnored var preflight = { CGPreflightScreenCaptureAccess() }
    @ObservationIgnored var checkFresh: () async -> Bool = { await PermissionCenter.freshPreflight() }
    // Enumerate shareable content only when permission changes, never on every timer tick.
    @ObservationIgnored var probe: () async -> Status = {
        do {
            _ = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            return .granted
        } catch let error as SCStreamError where error.code == .userDeclined {
            return .restart
        } catch { return .unknown }
    }

    func start(_ host: NativeSettingsController) {
        guard timer == nil else { return }
        self.host = host
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        finishGuide(returning: false)
        timer?.invalidate()
        timer = nil
        check?.cancel()
        check = nil
        requestedScreen = false
        wasAllowed = nil
        message = nil
        host = nil
    }

    func refresh(returning: Bool = false) {
        guard let host else { return }
        switch host.controller.clipboard.currentPolicy {
        case .allowed: clipboard = .granted
        case .ask: clipboard = .ask
        case .undetermined: clipboard = .missing
        case .denied: clipboard = .denied
        }
        accessibility = AXIsProcessTrusted() ? .granted : .missing
        if !requestingMic {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: microphone = .granted
            case .denied: microphone = .denied
            case .restricted: microphone = .restricted
            default: microphone = .missing
            }
        }
        defer { updateGuide() }
        let watchingScreen = guide?.pane == .screen
        let allowed = preflight()
        if wasAllowed != allowed {
            wasAllowed = allowed
            check?.cancel()
            check = nil
            if allowed { verifyScreen() }
            else { screen = .missing }
        } else if requestedScreen && !allowed && check == nil && screen != .restart &&
                    (returning || watchingScreen) {
            // TCC can cache a negative preflight for the lifetime of this process.
            let checkFresh = checkFresh
            check = Task { [weak self] in
                let fresh = await checkFresh()
                guard let self, !Task.isCancelled else { return }
                check = nil
                if fresh { requireRestart() }
            }
        }
    }

    func requestClipboard() {
        if let label = host?.controller.clipboard.pauseLabel {
            message = label
            return
        }
        message = nil
        if clipboard == .missing {
            host?.controller.clipboard.resumeByUser()
            refresh()
            if clipboard == .missing { message = uiText("请先复制一段普通文字，再点击开启记录。", "Copy plain text first, then click Enable History.") }
        }
        if clipboard == .ask || clipboard == .denied { open(.clipboard) }
    }

    func requestAccessibility() {
        message = nil
        refresh()
        if accessibility != .granted { open(.accessibility) }
    }

    @ObservationIgnored private var requestingMic = false
    func requestMicrophone() {
        message = nil
        guard microphone == .missing else { open(.microphone); return }
        requestingMic = true
        microphone = .checking
        Task { [weak self] in
            _ = await AVCaptureDevice.requestAccess(for: .audio)
            self?.requestingMic = false
            self?.refresh()
        }
    }

    func requestScreen() {
        guard let host else { return }
        message = nil
        if screen == .restart { host.restartForPermissions(); return }
        if screen == .unknown && preflight() { verifyScreen(); return }
        // A TCC request here would show a separate alert on top of System Settings.
        open(.screen)
    }

    private func open(_ pane: PermissionGuide.Pane) {
        guard let host else { return }
        finishGuide(returning: false)
        host.cancelFrontRequest()
        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane.rawValue
        guard let url = URL(string: link), openSettings(url) else {
            message = uiText("请打开系统设置 → 隐私与安全性，手动允许 Zavebar 访问。", "Allow Zavebar in System Settings → Privacy & Security.")
            return
        }
        let card = PermissionGuide(pane, theme: host.controller.settings.workspaceTheme, center: self)
        guide = card
        if pane == .screen {
            requestedScreen = true
            PermissionReturn.save(host.page, in: host.controller.settings.defaults)
        }
        updateGuide()
        card.start()
    }

    private func updateGuide() {
        guard let guide else { return }
        switch guide.pane {
        case .clipboard: guide.update(clipboard)
        case .accessibility: guide.update(accessibility)
        case .microphone: guide.update(microphone)
        case .screen: guide.update(screen)
        }
    }

    func finishGuide(returning: Bool) {
        guard let guide else { return }
        guide.stop()
        self.guide = nil
        guard returning, let host, host.showingPermissions, host.window.isVisible else { return }
        WindowCoordinator.bringForward(host.window)
    }

    private func verifyScreen() {
        screen = .checking
        let probe = probe
        check = Task { [weak self] in
            let result = await probe()
            guard let self, !Task.isCancelled else { return }
            check = nil
            if result == .restart { requireRestart() }
            else {
                screen = result
                updateGuide()
                if result == .granted {
                    requestedScreen = false
                    if let host { PermissionReturn.clear(host.controller.settings.defaults) }
                }
            }
        }
    }

    private func requireRestart() {
        // Let macOS handle its Quit & Reopen confirmation. Never start a competing relaunch.
        screen = .restart
        requestedScreen = false
        updateGuide()
    }

    func copyApplicationPath() throws {
        guard let host else { throw CocoaError(.fileWriteUnknown) }
        try host.controller.clipboard.copyTextWithoutHistory(Bundle.main.bundleURL.path)
    }

    private static func freshPreflight() async -> Bool {
        guard let executable = Bundle.main.executableURL, Bundle.main.bundleURL.pathExtension == "app" else { return false }
        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = executable
            process.arguments = ["--check-screen-permission"]
            process.terminationHandler = { child in
                continuation.resume(returning: child.terminationReason == .exit && child.terminationStatus == 0)
            }
            do { try process.run() }
            catch { continuation.resume(returning: false) }
        }
    }
}

// macOS may itself quit and reopen the application during authorization.
enum PermissionReturn {
    private static let key = "pendingScreenPermissionPage"

    static func save(_ page: SettingsPage, in defaults: UserDefaults) {
        defaults.set(["page": page.rawValue, "date": Date()], forKey: key)
    }

    static func clear(_ defaults: UserDefaults) { defaults.removeObject(forKey: key) }

    static func consume(_ defaults: UserDefaults) -> SettingsPage? {
        defer { clear(defaults) }
        guard let entry = defaults.dictionary(forKey: key), let date = entry["date"] as? Date,
              (0...600).contains(-date.timeIntervalSinceNow),
              let raw = entry["page"] as? String, let page = SettingsPage(rawValue: raw),
              page == .permissions || page == .permissionSetup else { return nil }
        return page
    }

    static func scheduleReopen() throws {
        let app = Bundle.main.bundleURL
        guard app.pathExtension == "app" else { throw CocoaError(.fileNoSuchFile) }
        // LaunchServices must see the old instance exit before opening this single-instance app.
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", """
            i=0
            while kill -0 "$1" 2>/dev/null; do
                i=$((i+1))
                [ "$i" -lt 300 ] || exit 1
                /bin/sleep 0.1
            done
            exec /usr/bin/open -n "$2"
            """, "reopen", String(ProcessInfo.processInfo.processIdentifier), app.path]
        try waiter.run()
    }
}
