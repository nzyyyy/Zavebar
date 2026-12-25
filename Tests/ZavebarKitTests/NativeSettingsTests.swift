import AppKit
import Carbon
import ServiceManagement
import SwiftUI
import Testing
@testable import ZavebarKit

@Suite(.serialized) @MainActor
struct NativeSettingsTests {
    @Test func popoverFocusResetLeavesEditingAndLaterNavigationAlone() async throws {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 280, height: 140),
                            styleMask: .borderless, backing: .buffered, defer: false)
        let button = NSButton()
        let editor = NSTextView()
        panel.contentView?.addSubview(button)
        panel.contentView?.addSubview(editor)
        try #require(panel.makeFirstResponder(button))
        panel.contentView?.addSubview(PopoverFocusReset.Anchor())
        await Task.yield()
        #expect(panel.firstResponder === panel)

        panel.clearAutomaticControlFocus()
        try #require(panel.makeFirstResponder(editor))
        await Task.yield()
        #expect(panel.firstResponder === editor)
        try #require(panel.makeFirstResponder(button))
        await Task.yield()
        #expect(panel.firstResponder === button)
    }

    @Test func permissionSetupCanSkipAndRefreshWithoutReadingClipboard() throws {
        var policy = ClipboardMonitor.AccessPolicy.undetermined
        let env = try TestEnvironment(clipboardAccess: { policy })
        defer { env.cleanUp() }
        env.controller.windows.showSettings(page: .permissionSetup)
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let access = model.permissions
        #expect(access.clipboard == .missing)
        policy = .ask
        access.refresh()
        #expect(access.clipboard == .ask)
        policy = .denied
        access.refresh()
        #expect(access.clipboard == .denied)
        policy = .allowed
        access.refresh()
        #expect(access.clipboard == .granted)
        model.finishSetup(openPanel: false)
        #expect(!env.controller.isQuickPanelPresented && !model.window.isVisible)
        #expect(env.store.records.isEmpty)
        model.show(page: .permissions)
        #expect(model.path(for: model.page) == [.permissions])
    }

    @Test func guideReturnsAfterSuccessUnlessUserSwitchesApps() {
        var progress = PermissionGuide.Progress()
        #expect(progress.step(settingsActive: false, completed: false) == .wait)
        #expect(progress.step(settingsActive: true, completed: false) == .follow)
        for _ in 0..<4 {
            #expect(progress.step(settingsActive: true, completed: true) == .follow)
        }
        var switched = progress
        #expect(switched.step(settingsActive: false, completed: true) == .dismiss)
        #expect(progress.step(settingsActive: true, completed: true) == .returnToApp)
    }

    @Test func guideStaysOnScreenAndAvoidsSettingsWhenPossible() {
        let visible = CGRect(x: -1440, y: 120, width: 1440, height: 900)
        let size = CGSize(width: 268, height: 150)
        for window in [CGRect(x: -1300, y: 210, width: 800, height: 700),
                       CGRect(x: -900, y: 300, width: 800, height: 820),
                       CGRect(x: -1340, y: 350, width: 1300, height: 620),
                       CGRect(x: -1340, y: 120, width: 1300, height: 610)] {
            let origin = PermissionGuide.origin(window: window, visible: visible, size: size)
            let card = CGRect(origin: origin, size: size)
            #expect(visible.contains(card))
            #expect(!card.intersects(window))
        }
        for window in [visible, nil] {
            let origin = PermissionGuide.origin(window: window, visible: visible, size: size)
            #expect(origin == CGPoint(x: -1428, y: 132))
        }
    }

    @Test func guideTracksOnlyRequestedPermissionAndClosesWithPage() throws {
        var policy = ClipboardMonitor.AccessPolicy.ask
        let env = try TestEnvironment(clipboardAccess: { policy })
        defer { env.cleanUp() }
        env.controller.showSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let access = model.permissions
        access.preflight = { false }
        model.navigate(.permissions)
        var link: URL?
        access.openSettings = { link = $0; return true }
        access.requestClipboard()
        let card = try #require(access.guide)
        #expect(link?.query == "Privacy_Pasteboard")
        #expect(card.pane == .clipboard && !card.completed)
        #expect(card.panel.styleMask.contains(.nonactivatingPanel))
        policy = .allowed
        access.refresh()
        #expect(card.completed)
        card.finish(returning: false)
        #expect(access.guide == nil && card.panel.contentView == nil)
        policy = .denied
        access.refresh()
        access.requestClipboard()
        model.navigate(.general)
        #expect(access.guide == nil)
        model.navigate(.permissions)
        access.openSettings = { _ in false }
        access.requestClipboard()
        #expect(access.guide == nil && access.message != nil)
    }

    @Test func permissionLinksDoNotRequestAccessTwice() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        env.controller.showSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let access = model.permissions
        access.preflight = { false }
        var links: [String] = []
        access.openSettings = { links.append($0.query ?? ""); return true }
        env.controller.translation.requestSelectionAccess = { Issue.record("Unexpected system prompt"); return false }
        model.navigate(.permissions)
        access.requestScreen()
        #expect(links == ["Privacy_ScreenCapture"])
        access.requestAccessibility()
        if access.accessibility == .missing { #expect(links.last == "Privacy_Accessibility") }
    }

    @Test func permissionGuideCopiesCurrentPathOnlyOnClickWithoutRecordingIt() throws {
        let env = try TestEnvironment(clipboardAccess: { .allowed })
        defer { env.cleanUp() }
        env.controller.showSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let access = model.permissions
        access.preflight = { false }
        access.openSettings = { _ in true }
        model.navigate(.permissions)
        let count = env.pasteboard.changeCount
        access.requestScreen()
        let card = try #require(access.guide)
        #expect(card.offersPath && !card.pathCopied && env.pasteboard.changeCount == count)
        card.copyPath()
        #expect(card.pathCopied && card.instruction.contains("⇧⌘G"))
        #expect(env.pasteboard.string(forType: .string) == Bundle.main.bundleURL.path)
        env.controller.clipboard.poll()
        #expect(env.store.records.isEmpty)
        card.finish(returning: false)
        #expect(!PermissionGuide.Pane.accessibility.instruction.contains("拖"))
    }

    @Test func screenGuideLeavesSystemRestartConfirmationInFront() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        env.controller.showSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let access = model.permissions
        var allowed = false
        var restarts = 0
        access.openSettings = { $0.query == "Privacy_ScreenCapture" }
        access.preflight = { allowed }
        access.probe = { .restart }
        env.controller.onPermissionRestart = { restarts += 1 }
        model.navigate(.permissions)
        access.requestScreen()
        let card = try #require(access.guide)
        allowed = true
        access.refresh()
        for _ in 0..<20 where !card.completed { await Task.yield() }
        #expect(card.completed && !card.shouldReturn && restarts == 0)
        #expect(card.instruction.contains(uiText("退出并重新打开", "Quit & Reopen")))
        card.finish(returning: true)
        #expect(access.guide == nil && access.screen == .restart && restarts == 0)
        access.requestScreen()
        #expect(restarts == 1)
    }

    @Test func staleScreenPermissionWaitsForSystemOrManualRestart() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        env.controller.showSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let access = model.permissions
        var fresh = false
        var restarts = 0
        env.controller.onPermissionRestart = { restarts += 1 }
        access.openSettings = { _ in true }
        access.preflight = { false }
        access.checkFresh = { fresh }
        model.navigate(.permissions)
        access.requestScreen()
        let card = try #require(access.guide)
        access.refresh()
        await Task.yield()
        #expect(access.screen == .missing && restarts == 0)
        fresh = true
        access.refresh()
        for _ in 0..<20 where !card.completed { await Task.yield() }
        #expect(card.status == .restart && access.screen == .restart && restarts == 0)
        card.finish(returning: true)
        #expect(restarts == 0 && access.screen == .restart)
        access.requestScreen()
        #expect(restarts == 1)
        #expect(PermissionReturn.consume(env.defaults) == .permissions)
        access.refresh(returning: true)
        await Task.yield()
        #expect(restarts == 1)
    }

    @Test(arguments: [PermissionCenter.Status.granted, .restart, .unknown])
    func screenAccessChecksBeforeRestartAndResumesOnlyOnce(result: PermissionCenter.Status) async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        env.controller.showSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        var allowed = false
        var restarts = 0
        env.controller.onPermissionRestart = { restarts += 1 }
        let access = model.permissions
        access.preflight = { allowed }
        access.openSettings = { _ in true }
        access.probe = { result }
        model.navigate(.permissionSetup)
        #expect(access.screen == .missing)
        access.requestScreen()
        access.finishGuide(returning: true)
        allowed = true
        access.refresh()
        for _ in 0..<20 where access.screen == .checking { await Task.yield() }
        #expect(access.screen == result)
        access.refresh(returning: true)
        #expect(restarts == 0)
        if result == .restart {
            #expect(PermissionReturn.consume(env.defaults) == .permissionSetup)
            #expect(PermissionReturn.consume(env.defaults) == nil)
            model.navigate(.general)
            model.navigate(.permissions)
            for _ in 0..<20 where access.screen == .checking { await Task.yield() }
            #expect(access.screen == .restart && restarts == 0)
        }
        model.window.close()
        #expect(PermissionReturn.consume(env.defaults) == nil)
    }

    @Test func engineGripPreviewsCancelsAndCommitsWithoutOpeningDetails() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        env.controller.openTranslationSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let window = model.window
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let content = try #require(window.contentView)
        let original = model.engineEntries
        try await Task.sleep(for: .milliseconds(250))

        func mouse(_ type: NSEvent.EventType, row: Int, x: CGFloat = 218) throws {
            let point = NSPoint(x: x, y: content.bounds.height - 125 - CGFloat(row * 60))
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            window.sendEvent(event)
        }

        enum Drop { case outside, escape, inside }
        for drop in [Drop.outside, .escape, .inside] {
            try mouse(.leftMouseDown, row: 0)
            try await Task.sleep(for: .milliseconds(40))
            try mouse(.leftMouseDragged, row: 1)
            try mouse(.leftMouseDragged, row: 2)
            try await Task.sleep(for: .milliseconds(50))
            #expect(model.engineEntries == original)
            if drop == .escape {
                let escape = try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                    charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
                window.sendEvent(escape)
            }
            try mouse(.leftMouseUp, row: 2, x: drop == .outside ? 180 : 335)
            try await Task.sleep(for: .milliseconds(220))
            #expect(model.page == .engines)
            if drop != .inside { #expect(model.engineEntries == original) }
        }
        #expect(model.engineEntries == [original[1], original[2], original[0]])
        #expect(AppSettings(defaults: env.defaults).translationEnginePreferences == model.engineEntries)
        try mouse(.leftMouseDown, row: 2)
        try mouse(.leftMouseDragged, row: 0)
        try mouse(.leftMouseUp, row: 0)
        try await Task.sleep(for: .milliseconds(220))
        #expect(model.engineEntries == original)
        try mouse(.leftMouseDown, row: 0, x: 335)
        try mouse(.leftMouseUp, row: 0, x: 335)
        #expect(model.selectedEngine == original[0].id)
    }

    @Test func breadcrumbReceivesMouseClicks() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        env.controller.showSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let window = model.window
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let content = try #require(window.contentView)
        for page in [SettingsPage.engines, .imageOCR, .annotation] {
            // Centers of the back button and the first parent label.
            for x: CGFloat in [212, 241] {
                try model.setSettingsTab(page)
                try await Task.sleep(for: .milliseconds(250))
                let point = NSPoint(x: x, y: content.bounds.height - 29)
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    let event = try #require(NSEvent.mouseEvent(with: type, location: point,
                        modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                    window.sendEvent(event)
                }
                #expect(model.page == page.parent, "page=\(page), x=\(x)")
            }
        }
    }

    @Test func foldWindowControlsStayInsideTheShell() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.showManager()
        let library = try #require(controller.windows.mainWindow)
        library.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        controller.showSettings()
        let settings = try #require(controller.windows.settingsWindow)
        settings.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))

        for visible in [true, false] {
            controller.setSidebarVisible(visible)
            let size = visible ? NSSize(width: 1110, height: 594) : NSSize(width: 900, height: 520)
            library.setContentSize(size)
            try await Task.sleep(for: .milliseconds(80))
            for window in [library, settings] {
                window.layoutIfNeeded()
                let content = try #require(window.contentView)
                #expect(content.bounds.height == window.frame.height)
                let close = try #require(window.standardWindowButton(.closeButton))
                let rect = close.convert(close.bounds, to: nil)
                #expect((20...32).contains(rect.midX))
                #expect((20...32).contains(window.frame.height - rect.midY))
                let zoom = try #require(window.standardWindowButton(.zoomButton))
                #expect(zoom.convert(zoom.bounds, to: nil).maxX < 96)
            }
        }
    }

    @Test func nativeSettingsHostsPagesAndSyncsTheme() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.showManager()
        let libraryWindow = try #require(controller.windows.mainWindow)
        libraryWindow.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        controller.showSettings()
        let window = try #require(controller.windows.settingsWindow)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let model = try #require(controller.windows.settingsHost as? NativeSettingsController)
        #expect(window === model.window)
        #expect(window.title == uiText("设置", "Settings"))
        #expect(window.isVisible)
        #expect(window.contentMinSize == NSSize(width: 620, height: 460))
        #expect(model.page == .general)
        #expect(window.firstResponder === window)

        model.setAutoPinNotes(false)
        #expect(!env.store.settings.autoPinNotes)
        #expect(!AppSettings(defaults: env.defaults).autoPinNotes)
        model.setSmartSelection(false)
        #expect(!env.store.settings.smartSelectionEnabled)
        #expect(!AppSettings(defaults: env.defaults).smartSelectionEnabled)
        model.setDesktopFloatingBall(true)
        #expect(env.store.settings.desktopFloatingBallEnabled)
        model.setDesktopFloatingBall(false)
        #expect(!env.store.settings.desktopFloatingBallEnabled)

        controller.setSidebarVisible(false)
        model.setTheme(.light)
        #expect(env.store.settings.sidebarVisible == false)
        #expect(env.store.settings.workspaceTheme == .light)
        #expect(AppSettings(defaults: env.defaults).sidebarVisible == false)
        #expect(AppSettings(defaults: env.defaults).workspaceTheme == .light)
        #expect(window.appearance?.name == .aqua)
        #expect(controller.windows.mainWindow === libraryWindow)
        #expect(libraryWindow.appearance?.name == .aqua)

        controller.showSettings()
        #expect(controller.windows.settingsWindow === window)
        #expect(controller.windows.settingsHost as? NativeSettingsController === model)

        controller.openTranslationSettings()
        #expect(model.page == .engines)
        #expect(model.selectedEngine == nil)
        window.orderOut(nil)
    }

    @Test func startupConflictsRemainVisibleUntilEachShortcutIsRepaired() throws {
        let modifiers = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        let key = try availableCombination(modifiers: modifiers)
        let occupied = HotKeyCombination(code: key.code, modifiers: modifiers, label: key.label)
        let blocker = GlobalHotKey()
        defer { blocker.stop() }
        try blocker.register(.quickPanel, shortcut: occupied)
        let env = try TestEnvironment(shortcuts: [.quickPanel: occupied, .screenshot: occupied])
        defer { env.cleanUp() }
        let controller = env.controller
        controller.windows.showSettings(page: .permissionSetup)
        let model = try #require(controller.windows.settingsHost as? NativeSettingsController)
        model.window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        model.window.contentView?.layoutSubtreeIfNeeded()
        #expect(model.shortcutWarning(for: .quickPanel) != nil)
        #expect(model.quickPanelSuggestion?.matches(occupied) == false)
        model.beginRecording(.quickPanel)
        model.cancelRecording()
        #expect(model.shortcutWarning(for: .quickPanel) != nil)
        model.beginRecording(.quickPanel)
        model.recordShortcut(occupied)
        #expect(controller.hotKey.registeredShortcut(for: .quickPanel) == nil)
        #expect(model.shortcutError?.message.contains(uiText("已保留", "kept")) == false)
        let free = try availableCombination(modifiers: modifiers)
        let replacement = HotKeyCombination(code: free.code, modifiers: modifiers, label: free.label)
        model.tryQuickPanelSuggestion(replacement)
        #expect(controller.settings.shortcut(for: .quickPanel) == replacement)
        #expect(model.shortcutWarning(for: .quickPanel) == nil)
        #expect(model.quickPanelSuggestion == nil)
        model.navigate(.capture)
        #expect(model.shortcutWarning(for: .screenshot) != nil)
        model.beginRecording(.screenshot)
        model.recordShortcut(replacement)
        #expect(model.shortcutError?.message.contains(HotKeyAction.quickPanel.title) == true)
        #expect(controller.settings.shortcut(for: .screenshot) == occupied)
        model.navigate(.general)
        model.navigate(.capture)
        #expect(model.shortcutWarning(for: .screenshot) != nil)
        blocker.stop()
        model.beginRecording(.screenshot)
        model.recordShortcut(occupied)
        #expect(model.shortcutWarning(for: .screenshot) == nil)
        #expect(controller.hotKey.registeredShortcut(for: .screenshot) == occupied)
    }

    @Test func recordsHotKeysCancelsAndSurfacesConflicts() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.showSettings()
        let window = try #require(controller.windows.settingsWindow)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let model = try #require(controller.windows.settingsHost as? NativeSettingsController)

        let combo = try availableCombination(modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey))
        model.beginRecording(.quickPanel)
        let flags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]
        let key = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "x",
            charactersIgnoringModifiers: "x", isARepeat: false, keyCode: UInt16(combo.code)
        ))
        window.sendEvent(key)
        #expect(model.recordingAction == nil)
        let expected = "⌃⌥⇧⌘" + keyLabel(for: combo.code)
        #expect(controller.settings.hotKeyLabel == expected)
        #expect(controller.hotKey.registeredShortcut(for: .quickPanel)?.label == expected)

        let screenshotCombo = try availableCombination(modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey))
        #expect(controller.changeHotKey(HotKeyCombination(code: screenshotCombo.code, modifiers: screenshotCombo.modifiers,
                                                          label: screenshotCombo.label), for: .screenshot))
        let original = try #require(controller.hotKey.registeredShortcut(for: .screenshot))
        model.beginRecording(.screenshot)
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
            charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
        ))
        let shiftOnly = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "X",
            charactersIgnoringModifiers: "X", isARepeat: false, keyCode: 7
        ))
        window.sendEvent(shiftOnly)
        #expect(model.recordingAction == .screenshot)
        #expect(controller.settings.shortcut(for: .screenshot) == original)
        window.sendEvent(escape)
        #expect(model.recordingAction == nil)
        #expect(controller.settings.shortcut(for: .screenshot) == original)

        let occupied = try availableCombination(modifiers: UInt32(controlKey | optionKey | shiftKey | cmdKey))
        let probe = GlobalHotKey()
        defer { probe.stop() }
        try probe.register(.pinClipboard, shortcut: HotKeyCombination(
            code: occupied.code, modifiers: occupied.modifiers, label: occupied.label))
        model.beginRecording(.screenshot)
        let conflict = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "x",
            charactersIgnoringModifiers: "x", isARepeat: false, keyCode: UInt16(occupied.code)
        ))
        window.sendEvent(conflict)
        #expect(model.recordingAction == nil)
        #expect(controller.settings.shortcut(for: .screenshot) == original)
        #expect(controller.hotKey.registeredShortcut(for: .screenshot) == original)
        #expect(model.shortcutError?.action == .screenshot)
        #expect(model.shortcutError?.message.contains(uiText("快捷键", "Shortcut")) == true)

        let screenshot = try #require(controller.hotKey.registeredShortcut(for: .screenshot))
        var received: [HotKeyAction] = []
        controller.hotKey.onPress = { received.append($0) }
        window.makeKeyAndOrderFront(nil)
        let screenshotEvent = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: screenshot.flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "x",
            charactersIgnoringModifiers: "x", isARepeat: false, keyCode: UInt16(screenshot.code)
        ))
        window.sendEvent(screenshotEvent)
        #expect(received == [.screenshot])

        let menu = NSMenu()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        #expect(controller.captureTools.trackingMenu === menu)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        #expect(controller.captureTools.trackingMenu == nil)
        window.orderOut(nil)
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        #expect(controller.captureTools.trackingMenu == nil)
    }

    @Test func loginFailureAndApprovalRefresh() throws {
        var status = SMAppService.Status.notRegistered
        var fail = true
        let login = LoginItemSettings(readStatus: { status }, update: { enabled in
            if fail { throw CocoaError(.fileWriteNoPermission) }
            status = enabled ? .requiresApproval : .notRegistered
        })
        let env = try TestEnvironment(loginItems: login)
        defer { env.cleanUp() }
        env.controller.showSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        model.setLogin(true)
        #expect(!login.enabled && login.error != nil)
        fail = false
        model.setLogin(true)
        #expect(login.needsApproval && login.error == nil)
        status = .enabled
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        #expect(login.enabled && !login.needsApproval)
        model.setLogin(false)
        #expect(!login.enabled)
    }

    @Test func historyConfirmsOnlyCurrentUnprotectedRecords() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let rows = try env.seedNativeBaseline()
        let image = try #require(env.store.imageURL(for: rows[2]))
        let original = env.root.appendingPathComponent("有效.txt")
        env.controller.showSettings(imageOCR: true)
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let window = model.window
        let previous = env.store.settings.historyCount
        let originalIDs = Set(env.store.records.map(\.id))
        let protected = [rows[0].id, rows[1].id, rows[5].id]
        model.historyCountDraft = "1"
        func apply(_ response: NSApplication.ModalResponse, whileOpen: () -> Void = {}) async throws {
            let task = Task { await model.applyHistoryDrafts() }
            let sheet = try await waitForSheet(in: window)
            #expect(env.store.settings.historyCount == previous)
            whileOpen()
            window.endSheet(sheet, returnCode: response)
            await task.value
        }
        try await apply(.alertFirstButtonReturn)
        #expect(Set(env.store.records.map(\.id)) == originalIDs)
        #expect(env.store.settings.historyCount == previous)
        try await apply(.alertSecondButtonReturn) { env.store.setFavorite(rows[2], true) }
        #expect(model.errorMessage?.contains(uiText("变化", "changed")) == true)
        #expect(env.store.settings.historyCount == previous)
        #expect(FileManager.default.fileExists(atPath: image.path))
        env.store.setFavorite(rows[2], false)
        try await apply(.alertSecondButtonReturn)
        #expect(AppSettings(defaults: env.defaults).historyCount == 1)
        #expect(Set(env.store.records.filter { $0.deletedAt == nil }.map(\.id)) == Set(protected))
        #expect(!FileManager.default.fileExists(atPath: image.path))
        #expect(FileManager.default.fileExists(atPath: original.path))
    }

    @Test func historyRetentionAndOCRControlsApplyPreferences() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.showSettings()
        let window = try #require(controller.windows.settingsWindow)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let model = try #require(controller.windows.settingsHost as? NativeSettingsController)
        model.navigate(.history)
        #expect(model.page == .history)
        try await Task.sleep(for: .milliseconds(120))
        func fields(in view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            return view.subviews.flatMap { fields(in: $0) }
        }
        let inputs = fields(in: try #require(window.contentView))
        #expect(inputs.count == 3)
        #expect(inputs.allSatisfy { $0.contentType == .zavebarSetting })
        let field = try #require(inputs.first)
        field.selectText(nil)
        let editor = try #require(field.currentEditor() as? NSTextView)
        #expect(!editor.isAutomaticSpellingCorrectionEnabled)
        #expect(!editor.isAutomaticTextReplacementEnabled)
        try #require(window.makeFirstResponder(nil))

        model.historyDaysDraft = "45"
        model.historyCountDraft = "2000"
        model.historyMegabytesDraft = "500"
        await model.applyHistoryDrafts()
        #expect(env.store.settings.historyDays == 45)
        #expect(env.store.settings.historyCount == 2_000)
        #expect(env.store.settings.historyMegabytes == 500)
        let reloaded = AppSettings(defaults: env.defaults)
        #expect(reloaded.historyDays == 45)
        #expect(reloaded.historyCount == 2_000)
        #expect(reloaded.historyMegabytes == 500)

        model.historyDaysDraft = "abc"
        await model.applyHistoryDrafts()
        #expect(model.errorMessage != nil)
        #expect(env.store.settings.historyDays == 45)
        for (days, count, mb) in [(0, 1, 1), (3651, 1, 1), (1, 0, 1), (1, 100001, 1),
                                  (1, 1, -5), (1, 1, 100001)] {
            model.historyDaysDraft = String(days)
            model.historyCountDraft = String(count)
            model.historyMegabytesDraft = String(mb)
            await model.applyHistoryDrafts()
            #expect(model.errorMessage != nil)
            #expect(env.store.settings.historyDays == 45)
            #expect(env.store.settings.historyCount == 2000)
            #expect(env.store.settings.historyMegabytes == 500)
        }
        controller.showSettings(imageOCR: true)
        #expect(model.page == .imageOCR)
        #expect(model.path(for: model.page) == [.history, .imageOCR])
        #expect(model.goBack())
        #expect(model.page == .history && model.historyChanged)
        #expect(model.historyMegabytesDraft == "100001")
        window.close()
        controller.showSettings()
        #expect(model.historyMegabytesDraft == "500")
        #expect(!model.historyChanged)
        #expect(model.errorMessage == nil)

        model.setAutomaticImageOCR(false)
        let image = try env.store.capture(.image(try samplePNG()))
        env.store.imageOCR.recognize = { _ in
            try await Task.sleep(for: .seconds(30))
            throw CancellationError()
        }
        #expect(env.store.imageOCR.stats.missing == 1)
        model.setAutomaticImageOCR(true)
        #expect(env.store.settings.automaticImageOCR)
        env.store.imageOCR.enqueue(image.id, source: .automatic)
        model.setAutomaticImageOCR(false)
        #expect(!env.store.settings.automaticImageOCR)
        for _ in 0..<100 where env.store.imageOCR.pending > 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(env.store.imageOCR.pending == 0)

        env.store.imageOCR.setPaused(false)
        model.togglePauseImages()
        #expect(env.store.imageOCR.paused)
        model.togglePauseImages()
        #expect(!env.store.imageOCR.paused)

        env.store.saveOCR(image, result: nil, layout: nil)
        model.backfillImages(failed: true)
        #expect(window.attachedSheet == nil)
        for _ in 0..<100 where env.store.imageOCR.pending == 0 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(env.store.imageOCR.pending == 1)
        model.setAutomaticImageOCR(true)
        model.requestClearImageIndex()
        window.endSheet(try await waitForSheet(in: window), returnCode: .alertFirstButtonReturn)
        try await Task.sleep(for: .milliseconds(100))
        #expect(env.store.settings.automaticImageOCR)
        #expect(image.ocrStateRaw == "failed")
        model.requestClearImageIndex()
        window.endSheet(try await waitForSheet(in: window), returnCode: .alertSecondButtonReturn)
        for _ in 0..<100 where env.store.settings.automaticImageOCR { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!env.store.settings.automaticImageOCR)
        #expect(image.ocrStateRaw == nil)
        #expect(controller.store.notice?.message == uiText("已清除图片文字识别结果", "Recognized text cleared"))
    }

    @Test func engineManagementReordersEditsAndProtectsDrafts() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.openTranslationSettings()
        let window = try #require(controller.windows.settingsWindow)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let model = try #require(controller.windows.settingsHost as? NativeSettingsController)
        #expect(model.page == .engines)
        #expect(model.engineEntries.count == 3)
        #expect(model.engineEntries.first?.engine == .youdao)
        #expect(model.engineTag(model.engineEntries[0]) == uiText("有", "Y"))
        #expect(model.engineStatus(model.engineEntries[0]) == uiText("免密钥", "Keyless"))

        let firstID = model.engineEntries[0].id
        let unknown = TranslationEngineID.model(UUID())
        #expect(throws: AppActionError.self) { try model.moveEngine(unknown, up: true) }
        #expect(throws: AppActionError.self) { try model.beginEditModel(unknown) }
        let initialOrder = model.engineEntries
        try model.moveEngine(firstID, up: true)
        try model.moveEngine(try #require(initialOrder.last).id, up: false)
        #expect(model.engineEntries == initialOrder)
        try model.setEngineEnabled(firstID, enabled: false)
        #expect(controller.settings.translationEnginePreferences.first?.enabled == false)
        try model.setEngineEnabled(firstID, enabled: true)
        #expect(controller.settings.translationEnginePreferences.first?.enabled == true)

        try model.moveEngine(firstID, up: false)
        #expect(controller.settings.translationEnginePreferences.first?.id != firstID)
        #expect(AppSettings(defaults: env.defaults).translationEnginePreferences == model.engineEntries)
        #expect(controller.settings.translationEnginePreferences.contains { $0.id == firstID })
        try model.moveEngine(firstID, up: true)
        #expect(controller.settings.translationEnginePreferences.first?.id == firstID)

        let deepLID = TranslationEngineID.builtIn(.deepL)
        model.openEngine(deepLID)
        #expect(model.page == .engineDetail)
        #expect(model.selectedEngine == deepLID)
        #expect(model.activeEntry?.title == "DeepL")
        #expect(controller.windows.settingsHost as? NativeSettingsController === model)

        try model.setOfficialAPI(deepLID, enabled: true)
        #expect(env.store.settings.deepLUsesOfficialAPI)
        #expect(model.page == .credentials)
        #expect(model.editor == .credentials(.deepL))

        model.editorChanged(true)
        model.navigate(.general)
        #expect(model.page == .credentials)
        let sheet = try await waitForSheet(in: window)
        window.endSheet(sheet, returnCode: .alertFirstButtonReturn)
        #expect(model.page == .credentials)
        #expect(model.editor == .credentials(.deepL))

        model.navigate(.engines)
        let abandon = try await waitForSheet(in: window)
        window.endSheet(abandon, returnCode: .alertSecondButtonReturn)
        for _ in 0..<100 where model.page != .engines || model.editor != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(model.page == .engines)
        #expect(model.editor == nil)
        #expect(env.store.settings.deepLUsesOfficialAPI)

        model.beginAddModel()
        #expect(model.page == .addModel)
        let address = "https://example.test/\(UUID().uuidString)/v1"
        guard case .addModel(var draft) = model.editor else { Issue.record("缺少模型编辑器"); return }
        model.setTheme(.light)
        #expect(model.editor == .addModel(draft))
        draft.name = "测试模型"
        draft.model = "sample-model"
        draft.address = "http://example.test"
        #expect(throws: OnlineTranslationError.invalidModelConfiguration) { try model.saveModel(draft, key: "") }
        draft.address = address
        #expect(throws: OnlineTranslationError.missingKey) { try model.saveModel(draft, key: "") }
        #expect(throws: OnlineTranslationError.invalidAPIKey) { try model.saveModel(draft, key: "dummy\ninvalid") }
        #expect(model.page == .addModel)
        #expect(throws: OnlineTranslationError.keychain) {
            try controller.settings.saveTranslationModel(draft, key: "test-only") { _, _ in
                throw OnlineTranslationError.keychain
            }
        }
        #expect(model.engineEntries.count == 3)
        #expect(AppSettings(defaults: env.defaults).translationEnginePreferences.count == 3)
        defer { try? env.controller.settings.deleteTranslationModel(draft.id) }
        try model.saveModel(draft, key: "native-test-key")
        #expect(model.editor == nil)
        #expect(model.page == .engines)
        let saved = try #require(env.controller.settings.translationEnginePreferences.first { $0.id == .model(draft.id) })
        #expect(saved.title == "测试模型")
        #expect(saved.configuration?.apiProtocol == .chatCompletions)
        let savedService = try #require(saved.configuration?.service)
        #expect(try savedService.readKey() == "native-test-key")
        let reloaded = AppSettings(defaults: env.defaults)
        #expect(reloaded.translationEnginePreferences.contains { $0.id == .model(draft.id) })

        model.openEngine(.model(draft.id))
        #expect(model.page == .engineDetail)
        try model.beginEditModel(.model(draft.id))
        draft.name = "重命名"
        try model.saveModel(draft, key: "")
        #expect(model.activeEntry?.title == "重命名")
        model.requestDeleteModel(.model(draft.id))
        window.endSheet(try await waitForSheet(in: window), returnCode: .alertFirstButtonReturn)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try savedService.readKey() == "native-test-key")
        model.requestDeleteModel(.model(draft.id))
        window.endSheet(try await waitForSheet(in: window), returnCode: .alertSecondButtonReturn)
        for _ in 0..<100 where model.page != .engines { try await Task.sleep(for: .milliseconds(10)) }
        #expect(throws: OnlineTranslationError.missingKey) { try savedService.readKey() }
        #expect(model.page == .engines)
        #expect(model.selectedEngine == nil)
        #expect(!env.controller.settings.translationEnginePreferences.contains { $0.id == .model(draft.id) })
        window.close()
    }

    @Test func annotationPagesReadAndValidatePreferences() async throws {
        let original = CaptureAnnotationPreferences.current
        defer { CaptureAnnotationPreferences.current = original }
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.showSettings()
        let window = try #require(controller.windows.settingsWindow)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let model = try #require(controller.windows.settingsHost as? NativeSettingsController)

        model.navigate(.annotation)
        #expect(model.page == .annotation)
        #expect(model.annotationRows.isEmpty)
        model.navigate(.annotationGeneral)
        #expect(model.page == .annotationGeneral)
        #expect(!model.annotationRows.isEmpty)
        let allowOutside = try #require(model.annotationRows.first { $0.title == uiText("标注可以延伸至选区外", "Allow annotations outside selection") })
        model.applyAnnotation(allowOutside.title, value: allowOutside.value == "true" ? "false" : "true")
        #expect(CaptureAnnotationPreferences.current.allowOutside != (allowOutside.value == "true"))
        #expect(model.errorMessage == nil)

        model.navigate(.behavior)
        #expect(model.annotationRows.contains { $0.title == uiText("画笔直线规则", "Straight brush strokes") })
        model.applyAnnotation(uiText("画笔直线规则", "Straight brush strokes"), value: "1")
        #expect(CaptureAnnotationPreferences.current.angles == 45)
        model.applyAnnotation(uiText("画笔直线规则", "Straight brush strokes"), value: "99")
        #expect(model.errorMessage != nil)
        #expect(CaptureAnnotationPreferences.current.angles == 45)

        model.navigate(.style)
        #expect(model.annotationRows.contains { $0.title == uiText("矩形线宽", "Rectangle line width") })
        model.applyAnnotation(uiText("矩形线宽", "Rectangle line width"), value: "12")
        #expect(CaptureAnnotationPreferences.current.sizes[.rectangle] == 12)
        window.close()
        CaptureAnnotationPreferences.current.sizes[.rectangle] = 17
        controller.showSettings()
        #expect(model.annotationRows.first { $0.title == uiText("矩形线宽", "Rectangle line width") }?.value == "17")

        model.navigate(.tools)
        #expect(model.annotationRows.contains { $0.title == MarkupTool.rectangle.title && $0.kind == "toggle" })
        let rectangle = try #require(model.annotationRows.first { $0.title == MarkupTool.rectangle.title })
        let rectangleEnabled = rectangle.value == "true"
        model.applyAnnotation(rectangle.title, value: rectangleEnabled ? "false" : "true")
        #expect((CaptureAnnotationPreferences.current.groups ?? CaptureToolbar.defaultGroups).flatMap { $0 }.contains(.rectangle) == !rectangleEnabled)

        model.navigate(.palette)
        #expect(model.annotationRows.contains { $0.title == uiText("常用色板", "Standard Palette") && $0.kind == "palette" })
        let paletteBefore = CaptureAnnotationPreferences.current.palette
        model.applyAnnotation(uiText("常用色板", "Standard Palette"), value: "not-a-color")
        #expect(model.errorMessage != nil)
        #expect(CaptureAnnotationPreferences.current.palette == paletteBefore)
        model.applyAnnotation(uiText("常用色板", "Standard Palette"), value: "#FF0000 #00FF00")
        #expect(model.errorMessage == nil)
        #expect(CaptureAnnotationPreferences.current.palette?.map(\.hex) == ["#FF0000", "#00FF00"])
        let ten = Array(repeating: "#10203080", count: 10).joined(separator: " ")
        model.applyAnnotation(uiText("荧光笔色板", "Highlighter Palette"), value: ten)
        let highlighter = try #require(CaptureAnnotationPreferences.current.highlighterPalette)
        #expect(highlighter.count == 10 && highlighter.first?.hex == "#10203080")
        #expect(CaptureToolbar.swatchTitle(highlighter[0].appKit) == "#10203080")
        #expect(CaptureToolbar.swatchTitle(.systemBlue) == uiText("蓝", "Blue"))
        for invalid in ["", ten + " #FFFFFF"] {
            model.applyAnnotation(uiText("荧光笔色板", "Highlighter Palette"), value: invalid)
            #expect(model.errorMessage != nil)
            #expect(CaptureAnnotationPreferences.current.highlighterPalette == highlighter)
        }
        model.applyAnnotation(uiText("恢复荧光笔色板", "Reset Highlighter Palette"), value: "")
        #expect(CaptureAnnotationPreferences.current.highlighterPalette == nil)
        #expect(CaptureAnnotationPreferences.current.palette?.map(\.hex) == ["#FF0000", "#00FF00"])

        model.navigate(.shortcuts)
        #expect(model.annotationRows.contains { $0.title == MarkupTool.rectangle.title && $0.kind == "menu" })
        model.applyAnnotation(MarkupTool.rectangle.title, value: "2")
        #expect(CaptureAnnotationPreferences.current.shortcuts?[.rectangle] == 19)

        // Cmd+[ returns to the annotation directory from a subpage.
        model.navigate(.annotationGeneral)
        let back = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "[",
            charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33
        ))
        #expect(window.performKeyEquivalent(with: back))
        #expect(model.page == .annotation)
        window.close()
    }

    @Test func dirtyEditorProtectsCloseAndLibraryNavigation() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        env.controller.openTranslationSettings()
        let model = try #require(env.controller.windows.settingsHost as? NativeSettingsController)
        let window = model.window
        model.beginAddModel()
        model.editorChanged(true)
        window.performClose(nil)
        window.endSheet(try await waitForSheet(in: window), returnCode: .alertFirstButtonReturn)
        try await Task.sleep(for: .milliseconds(100))
        #expect(model.editorDirty && window.isVisible)
        model.returnToLibrary()
        window.endSheet(try await waitForSheet(in: window), returnCode: .alertFirstButtonReturn)
        try await Task.sleep(for: .milliseconds(100))
        #expect(env.controller.windows.mainWindow == nil)
        #expect(model.editorDirty && window.isVisible)
        window.performClose(nil)
        window.endSheet(try await waitForSheet(in: window), returnCode: .alertSecondButtonReturn)
        for _ in 0..<100 where window.isVisible { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!window.isVisible && model.editor == nil)
    }

    @Test func returnToLibraryReusesWindowAndPreservesSearch() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.mainQuery = "保留搜索"
        controller.showSettings()
        let settings = try #require(controller.windows.settingsWindow)
        settings.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let model = try #require(controller.windows.settingsHost as? NativeSettingsController)
        model.returnToLibrary()
        for _ in 0..<200 where settings.isVisible { try await Task.sleep(for: .milliseconds(25)) }
        let library = try #require(controller.windows.mainWindow)
        #expect(library.isVisible && !settings.isVisible)
        #expect(controller.mainQuery == "保留搜索")
    }


    @Test func rendersEverySettingsPageAndTheme() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.showSettings()
        let window = try #require(controller.windows.settingsWindow)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let model = try #require(controller.windows.settingsHost as? NativeSettingsController)

        let pages: [SettingsPage] = [
            .general, .permissions, .permissionSetup, .history, .privacy, .imageOCR, .capture, .translate, .appearance, .annotation,
            .annotationGeneral, .tools, .style, .behavior, .palette, .shortcuts, .engines,
        ]
        for page in pages {
            model.navigate(page)
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
            #expect(model.page == page)
            if page.parent == .annotation {
                #expect(!model.annotationRows.isEmpty)
            }
        }
        model.openEngine(.builtIn(.deepL))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(model.page == .engineDetail)
        try model.beginCredentials(.builtIn(.deepL))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(model.page == .credentials)
        model.finishEditing()
        #expect(model.page == .engineDetail)
        model.navigate(.engines)
        model.beginAddModel()
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(model.page == .addModel)
        model.finishEditing()
        #expect(model.page == .engines)

        controller.settings.clipboardTextFilter.enabled = true
        controller.settings.excludeClipboardApps = true
        controller.settings.excludedClipboardApps = ["test.missing-app", "test.disabled-app"]
        controller.settings.disabledClipboardExclusions = ["test.disabled-app"]
        controller.settings.ignoredClipboardMarkers = [.concealed]
        model.navigate(.privacy)
        window.setContentSize(window.contentMinSize)
        for theme in WorkspaceTheme.allCases {
            controller.changeWorkspaceTheme(theme)
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
            if let name = theme.appearanceName {
                #expect(window.appearance?.name == name)
            }
            #expect(controller.windows.settingsWindow === window)
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(window.contentMinSize == NSSize(width: 620, height: 460))
        window.close()
    }

    private func waitForSheet(in window: NSWindow) async throws -> NSWindow {
        for _ in 0..<100 {
            if let sheet = window.attachedSheet { return sheet }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw TestError.sheetNotFound
    }

    private struct Combination {
        let code: UInt32
        let modifiers: UInt32
        let label: String
    }

    private func availableCombination(modifiers: UInt32) throws -> Combination {
        let probe = GlobalHotKey()
        defer { probe.stop() }
        for code in [kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20] {
            let combination = Combination(code: UInt32(code), modifiers: modifiers,
                                          label: "test-\(code)")
            do {
                try probe.register(.pinClipboard, shortcut: HotKeyCombination(
                    code: combination.code, modifiers: combination.modifiers, label: combination.label))
                return combination
            } catch {}
        }
        throw TestError.noAvailableCombination
    }

    private func keyLabel(for code: UInt32) -> String {
        switch Int(code) {
        case kVK_F13: return "F13"
        case kVK_F14: return "F14"
        case kVK_F15: return "F15"
        case kVK_F16: return "F16"
        case kVK_F17: return "F17"
        case kVK_F18: return "F18"
        case kVK_F19: return "F19"
        case kVK_F20: return "F20"
        default: return "X"
        }
    }

    enum TestError: Error {
        case sheetNotFound, noAvailableCombination
    }
}

extension NativeSettingsTests {
    @Test func settingsRoutesScreenshotBeforeMenusAndTracksPopupMenus() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        let keys = controller.hotKey
        let modifiers = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        for key in [kVK_F18, kVK_F19, kVK_F20, kVK_F17] {
            let combo = HotKeyCombination(code: UInt32(key), modifiers: modifiers, label: "Test")
            if (try? keys.register(.screenshot, shortcut: combo)) != nil { break }
        }
        let combo = try #require(keys.registeredShortcut(for: .screenshot))
        var received: [HotKeyAction] = []
        keys.onPress = { received.append($0) }
        controller.showSettings()
        let window = try #require(controller.windows.settingsWindow)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        let key = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: combo.flags,
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "x",
            charactersIgnoringModifiers: "x", isARepeat: false, keyCode: UInt16(combo.code)))
        window.sendEvent(key)
        #expect(received == [.screenshot])
        let menu = NSMenu()
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        #expect(controller.captureTools.trackingMenu === menu)
        NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: menu)
        #expect(controller.captureTools.trackingMenu == nil)
        window.orderOut(nil)
        NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: menu)
        #expect(controller.captureTools.trackingMenu == nil)
    }

    @Test func oneSettingsRequestRestoresWindowOrderAfterMenuDismissal() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let controller = env.controller
        controller.showSettings()
        let window = try #require(controller.windows.settingsWindow)
        let other = NSWindow(contentRect: window.frame, styleMask: [.titled], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer { other.close() }
        func isInFront() -> Bool {
            let numbers = NSWindow.windowNumbers(options: [])?.map(\.intValue) ?? []
            guard let settingsIndex = numbers.firstIndex(of: window.windowNumber),
                  let otherIndex = numbers.firstIndex(of: other.windowNumber) else { return false }
            return settingsIndex < otherIndex
        }
        other.orderFrontRegardless()
        controller.showSettings()
        #expect(isInFront())
        other.makeKeyAndOrderFront(nil)
        other.orderFrontRegardless()
        #expect(!isInFront())
        try await Task.sleep(for: .milliseconds(450))
        #expect(isInFront())
        #expect(controller.windows.settingsWindow === window)
        controller.showSettings()
        window.close()
        try await Task.sleep(for: .milliseconds(350))
        #expect(!window.isVisible)
    }
}
