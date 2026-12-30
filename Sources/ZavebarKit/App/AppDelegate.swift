import AppKit

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSDraggingDestination, NSMenuItemValidation {
    private var controller: AppController?
    private var restartingForPermissions = false
    private var restoreRequest: (URL, Int)?
    private var libraryLock: FileHandle?
    private var statusItem: NSStatusItem?
    private var statusDropPanel: StatusDropPanel?
    private var dismissStatusDrop: Task<Void, Never>?
    private var statusDragMonitor: Any?
    private var statusDragTracking: Task<Void, Never>?
    private var statusMenuSource: NSRunningApplication?
    private enum StatusMenuState { case idle, tracking, openSettings }
    private var statusMenuState = StatusMenuState.idle

    public override init() { super.init() }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let settings = AppSettings()
            AppLanguage.current.preference = settings.interfaceLanguage
            let directory = try LibraryStore.applicationDirectory()
            let newLibrary = !FileManager.default.fileExists(atPath: directory.path)
            let restore = LibraryRestore(root: directory)
            try BackupArchive.makeFolder(directory)
            let descriptor = open(directory.appendingPathComponent(".library-lock").path,
                                  O_CREAT | O_RDWR | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW | O_EXLOCK, 0o600)
            guard descriptor >= 0 else { throw BackupError.busy }
            libraryLock = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            let restoring = restore.isPending
            let (store, rolledBack) = try restore.open(settings: settings)
            let work = directory.appendingPathComponent(".backup-work")
            if work.isLocalItem(.typeDirectory) { try? FileManager.default.removeItem(at: work) }
            let controller = AppController(store: store, settings: settings)
            self.controller = controller
            controller.onRestore = { [weak self] stage, count in
                self?.restoreRequest = (stage, count)
                NSApp.terminate(nil)
            }
            controller.onPermissionRestart = { [weak self] in self?.restartForPermissions() }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.target = self
            item.button?.action = #selector(statusClicked)
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            statusItem = item
            controller.statusItem = item
            controller.clipboard.onPauseChange = { [weak controller] in controller?.refreshStatusIcon() }
            controller.refreshStatusIcon()
            controller.onSelectionStart = { [weak self] in
                self?.statusDragTracking?.cancel()
                self?.hideStatusDropPanel()
            }
            controller.desktopNotes.restore()
            controller.todoWindows.restore()
            controller.captureTools.restoreOpenPins()
            controller.updateDesktopFloatingBall()
            item.button?.window?.delegate = self
            item.button?.window?.registerForDraggedTypes(AppController.libraryDropTypes)
            statusDragMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
                MainActor.assumeIsolated { self?.trackStatusDrag() }
            }
            installMenu()
            controller.onLanguageChange = { [weak self] in self?.installMenu() }
            controller.onDockChange = { [weak self] in self?.updateDockIcon() }
            controller.captureTools.onPreviewDockChange = controller.onDockChange
            updateDockIcon()
            let otherInstance = NSWorkspace.shared.runningApplications.contains {
                $0.processIdentifier != ProcessInfo.processInfo.processIdentifier &&
                    ($0.bundleIdentifier == Bundle.main.bundleIdentifier && $0.bundleIdentifier != nil ||
                     $0.executableURL?.lastPathComponent == "Zavebar")
            }
            if !otherInstance {
                TemporaryContentStore.cleanAbandoned(in: FileManager.default.temporaryDirectory)
                if rolledBack {
                    let alert = NSAlert()
                    alert.messageText = uiText("恢复未完成，已回到原内容库", "Restore interrupted. Your previous library is back.")
                    alert.runModal()
                }
                if store.reviewingRetention {
                    controller.windows.showSettings(page: .history)
                    if restoring && !rolledBack {
                        store.notify(uiText("已恢复内容库", "Library restored"), level: .success, surface: .settings)
                    }
                } else if let page = PermissionReturn.consume(settings.defaults) {
                    controller.windows.showSettings(page: page)
                } else if newLibrary {
                    controller.windows.showSettings(page: .permissionSetup)
                }
                controller.captureTools.recoverRecordings()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = uiText("无法打开 Zavebar 内容库", "Couldn’t open the Zavebar library")
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: uiText("退出", "Quit"))
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    private func trackStatusDrag() {
        statusDragTracking?.cancel()
        let pasteboard = NSPasteboard(name: .drag)
        let initialChangeCount = pasteboard.changeCount
        statusDragTracking = Task { [weak self] in
            var checkedCount = initialChangeCount
            var isFileDrag = false
            while !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0 {
                if let self, let (anchor, visible) = self.statusDropAnchor() {
                    let trigger = StatusDropPanel.activationFrame(below: anchor, in: visible)
                    let pointer = NSEvent.mouseLocation
                    if !trigger.contains(pointer) && !anchor.contains(pointer) {
                        self.hideStatusDropPanel()
                    } else if self.statusDropPanel?.isVisible != true {
                        let count = pasteboard.changeCount
                        if count != checkedCount {
                            checkedCount = count
                            let metadata = try? await NSPasteboard(name: .drag).detectedMetadata(for: [\.contentType])
                            isFileDrag = count != initialChangeCount && metadata?.contentType != nil
                        }
                        if isFileDrag, !Task.isCancelled, NSEvent.pressedMouseButtons & 1 != 0,
                           pasteboard.changeCount == checkedCount, trigger.contains(NSEvent.mouseLocation),
                           self.statusDropPanel?.isVisible != true {
                            self.showStatusDropPanel(below: anchor, in: visible)
                        }
                    }
                }
                do { try await Task.sleep(for: .milliseconds(33)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            self?.statusDragTracking = nil
            self?.scheduleStatusDropDismissal()
        }
    }

    private func statusDropAnchor() -> (NSRect, NSRect)? {
        guard let button = statusItem?.button, let window = button.window, let screen = window.screen else { return nil }
        return (window.convertToScreen(button.convert(button.bounds, to: nil)), screen.visibleFrame)
    }

    private func showStatusDropPanel(below anchor: NSRect, in visible: NSRect) {
        guard controller?.captureTools.isSelecting != true else { return }
        let panel = statusDropPanel ?? StatusDropPanel()
        panel.applyWorkspaceTheme(controller?.settings.workspaceTheme ?? .native)
        panel.delegate = self
        statusDropPanel = panel
        dismissStatusDrop?.cancel()
        panel.show(below: anchor, in: visible)
    }

    public func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard sender.draggingSource == nil, sender.draggingSourceOperationMask.contains(.copy),
              sender.draggingPasteboard.availableType(from: AppController.libraryDropTypes) != nil else { return [] }
        dismissStatusDrop?.cancel()
        if let panel = statusDropPanel, sender.draggingDestinationWindow === panel {
            panel.setTargeted(true)
        } else if let (anchor, visible) = statusDropAnchor() {
            showStatusDropPanel(below: anchor, in: visible)
        }
        return .copy
    }

    public func draggingExited(_ sender: (any NSDraggingInfo)?) {
        statusDropPanel?.setTargeted(false)
        if statusDragTracking == nil { scheduleStatusDropDismissal() }
    }

    private func scheduleStatusDropDismissal() {
        guard statusDropPanel?.isVisible == true else { return }
        dismissStatusDrop?.cancel()
        // Keep the window available until AppKit delivers the drop or enters the other window.
        dismissStatusDrop = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) }
            catch { return }
            self?.hideStatusDropPanel()
        }
    }

    public func draggingEnded(_ sender: any NSDraggingInfo) {
        if statusDropPanel?.showingResult != true { finishStatusDrag() }
    }

    private func finishStatusDrag() {
        statusDragTracking?.cancel()
        statusDragTracking = nil
        hideStatusDropPanel()
    }

    public func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        finishStatusDrag()
        guard let controller, sender.draggingSource == nil, sender.draggingSourceOperationMask.contains(.copy) else { return false }
        let previous = controller.store.notice(for: .library)?.id
        let added = controller.acceptLibraryDrop(sender.draggingPasteboard, isLocal: sender.draggingSource != nil, origin: .background)
        if let notice = controller.store.notice(for: .library), notice.id != previous,
           let (anchor, visible) = statusDropAnchor() {
            showStatusDropPanel(below: anchor, in: visible)
            statusDropPanel?.showResult(notice.message)
            dismissStatusDrop = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(notice.level == .success ? 1.5 : 5)) } catch { return }
                self?.hideStatusDropPanel()
            }
        } else if added && controller.windows.mainWindow?.isVisible != true {
            controller.flashCopyConfirmation()
        }
        return added
    }

    private func hideStatusDropPanel() {
        dismissStatusDrop?.cancel()
        dismissStatusDrop = nil
        guard let panel = statusDropPanel, panel.isVisible else { return }
        panel.orderOut(nil)
        panel.setTargeted(false)
    }

    private func addShortcut(_ action: HotKeyAction, to menu: NSMenu) {
        let selector = HotKeyAction.translationActions.contains(action)
            ? #selector(translationCommand(_:)) : #selector(captureCommand(_:))
        let item = menu.addItem(withTitle: action.title, action: selector, keyEquivalent: "")
        item.tag = Int(action.rawValue)
        item.target = self
    }

    func withStatusMenu<Result>(in menu: NSMenu, pins: PinShelf, perform: (NSMenu) throws -> Result) rethrows -> Result {
        // Keep the application menu attached while AppKit tracks the context menu.
        let original = menu.items
        menu.removeAllItems()
        defer {
            menu.removeAllItems()
            for item in original { menu.addItem(item) }
        }
        populateStatusMenu(menu, pins: pins)
        return try perform(menu)
    }

    private func populateStatusMenu(_ menu: NSMenu, pins: PinShelf) {
        func add(_ title: String, _ selector: Selector, key: String = "", to parent: NSMenu? = nil) {
            (parent ?? menu).addItem(withTitle: title, action: selector, keyEquivalent: key).target = self
        }
        func attach(_ submenu: NSMenu) {
            guard submenu.numberOfItems > 0 else { return }
            menu.addItem(withTitle: submenu.title, action: nil, keyEquivalent: "").submenu = submenu
        }

        add(uiText("打开内容库", "Open Library"), #selector(showManager), key: "0")
        add(HotKeyAction.newTodo.title, #selector(newTodo))
        add(uiText("新建桌面便签", "New Desktop Note"), #selector(newDesktopNote))
        menu.addItem(.separator())
        add(uiText("连续复制", "Copy Queue"), #selector(showCopyQueue))
        if let label = controller?.clipboard.pauseLabel {
            menu.addItem(.sectionHeader(title: label))
            add(uiText("恢复记录", "Resume Recording"), #selector(resumeRecording))
        } else {
            add(uiText("暂停记录 15 分钟", "Pause Recording for 15 Minutes"), #selector(pauseBriefly))
            add(uiText("暂停至手动恢复", "Pause Until Resumed"), #selector(pauseIndefinitely))
        }
        menu.addItem(.separator())
        addShortcut(.screenshot, to: menu)
        addShortcut(.pinClipboard, to: menu)

        let management = NSMenu(title: uiText("桌面管理", "Manage Desktop"))
        if pins.canRestoreLast { addShortcut(.restorePin, to: management) }
        let tile = pins.canTileMultiple
        let restore = pins.canRestoreLayout
        if tile || restore {
            if management.numberOfItems > 0 { management.addItem(.separator()) }
            if tile { add(uiText("平铺桌面窗口", "Tile Desktop Windows"), #selector(tilePins), to: management) }
            if restore { add(uiText("恢复上次排列", "Restore Last Layout"), #selector(restorePinLayout), to: management) }
        }
        let visibility = pins.pinVisibility
        let passThrough = pins.hasPassThrough
        if visibility.hidden || visibility.visible || passThrough {
            if management.numberOfItems > 0 { management.addItem(.separator()) }
            if visibility.hidden { add(uiText("显示全部桌面窗口", "Show All Desktop Windows"), #selector(showPins), to: management) }
            if visibility.visible { add(uiText("隐藏全部桌面窗口", "Hide All Desktop Windows"), #selector(hidePins), to: management) }
            if passThrough { add(uiText("解除所有鼠标穿透", "Disable Click-Through for All Desktop Windows"), #selector(disablePinPassThrough), to: management) }
        }
        if visibility.visible || visibility.hidden {
            add(pins.isPeeking ? uiText("结束临时查看", "End Peek") : uiText("临时展开查看", "Peek at Desktop Windows"), #selector(toggleDesktopPeek), to: management)
            if pins.hasLocked { add(uiText("解锁全部窗口", "Unlock All Windows"), #selector(unlockDesktop), to: management) }
            management.addItem(.separator())
            add(uiText("关闭全部桌面窗口", "Close All Desktop Windows"), #selector(closeDesktop), to: management)
        }
        attach(management)
        add(uiText("窗口画中画…", "Window Picture in Picture…"), #selector(chooseWindowPin))
        if pins.hasMinimizedPreview { add(uiText("恢复画中画窗口", "Restore Picture-in-Picture Window"), #selector(restorePreview)) }
        let translation = NSMenu(title: uiText("翻译", "Translate"))
        for action in HotKeyAction.translationActions { addShortcut(action, to: translation) }
        attach(translation)
        menu.addItem(.separator())
        add(uiText("设置…", "Settings…"), #selector(showSettings), key: ",")
        add(uiText("退出 Zavebar", "Quit Zavebar"), #selector(quit), key: "q")
    }

    private func installMenu() {
        let menu = NSMenu()
        let app = NSMenu()
        func add(_ title: String, _ selector: Selector, key: String = "") {
            let item = app.addItem(withTitle: title, action: selector, keyEquivalent: key)
            item.target = self
        }
        add(uiText("打开内容库", "Open Library"), #selector(showManager), key: "0")
        add(uiText("新建便签", "New Note"), #selector(newNote), key: "n")
        add(HotKeyAction.newTodo.title, #selector(newTodo))
        add(uiText("新建桌面便签", "New Desktop Note"), #selector(newDesktopNote))
        add(uiText("添加文件…", "Add Files…"), #selector(addFiles), key: "o")
        app.addItem(.separator())
        for action in HotKeyAction.captureActions { addShortcut(action, to: app) }
        add(uiText("窗口画中画…", "Window Picture in Picture…"), #selector(chooseWindowPin))
        add(uiText("恢复画中画窗口", "Restore Picture-in-Picture Window"), #selector(restorePreview))
        add(uiText("桌面悬浮球", "Floating Button"), #selector(toggleDesktopFloatingBall))
        add(uiText("平铺桌面窗口", "Tile Desktop Windows"), #selector(tilePins))
        add(uiText("恢复上次排列", "Restore Last Layout"), #selector(restorePinLayout))
        add(uiText("显示全部桌面窗口", "Show All Desktop Windows"), #selector(showPins))
        add(uiText("隐藏全部桌面窗口", "Hide All Desktop Windows"), #selector(hidePins))
        add(uiText("解除所有鼠标穿透", "Disable Click-Through for All Desktop Windows"), #selector(disablePinPassThrough))
        app.addItem(.separator())
        app.addItem(.sectionHeader(title: uiText("翻译", "Translate")))
        for action in HotKeyAction.translationActions { addShortcut(action, to: app) }
        app.addItem(.separator())
        let dockMenu = NSMenu(title: uiText("Dock 图标", "Dock Icon"))
        for mode in DockMode.allCases {
            let item = dockMenu.addItem(withTitle: mode.title, action: #selector(selectDockMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = mode.rawValue
        }
        app.addItem(withTitle: dockMenu.title, action: nil, keyEquivalent: "").submenu = dockMenu
        add(uiText("设置…", "Settings…"), #selector(showSettings), key: ",")
        app.addItem(.separator())
        add(uiText("退出 Zavebar", "Quit Zavebar"), #selector(quit), key: "q")
        let root = NSMenuItem()
        root.submenu = app
        menu.addItem(root)
        let edit = NSMenu(title: uiText("编辑", "Edit"))
        for (title, action, key) in [(uiText("撤销", "Undo"), "undo:", "z"), (uiText("重做", "Redo"), "redo:", "Z"), (uiText("剪切", "Cut"), "cut:", "x"), (uiText("复制", "Copy"), "copy:", "c"), (uiText("粘贴", "Paste"), "paste:", "v"), (uiText("全选", "Select All"), "selectAll:", "a")] {
            edit.addItem(withTitle: title, action: Selector(action), keyEquivalent: key)
        }
        let editRoot = NSMenuItem(title: uiText("编辑", "Edit"), action: nil, keyEquivalent: "")
        editRoot.submenu = edit
        menu.addItem(editRoot)
        NSApp.mainMenu = menu
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if controller?.captureTools.isSelecting == true {
            return menuItem.action == #selector(quit) ||
                (menuItem.action == #selector(captureCommand(_:)) && menuItem.tag == Int(HotKeyAction.screenshot.rawValue))
        }
        if menuItem.action == #selector(restorePinLayout) { return controller?.captureTools.canRestorePinLayout == true }
        if menuItem.action == #selector(restorePreview) { return controller?.captureTools.hasMinimizedPreview == true }
        if menuItem.action == #selector(selectDockMode(_:)) {
            menuItem.state = controller?.settings.dockMode.rawValue == (menuItem.representedObject as? String) ? .on : .off
        }
        if menuItem.action == #selector(toggleDesktopFloatingBall) {
            guard let controller else { return false }
            menuItem.state = controller.settings.desktopFloatingBallEnabled ? .on : .off
        }
        if menuItem.action == #selector(captureCommand(_:)) || menuItem.action == #selector(translationCommand(_:)),
           let action = HotKeyAction(rawValue: UInt32(menuItem.tag)), let controller {
            controller.hotKey.registeredShortcut(for: action)?.apply(to: menuItem)
            if action == .screenshot { return !controller.captureTools.isCapturing }
        }
        return true
    }

    @objc private func showCopyQueue() { controller?.pasteQueue.show() }
    @objc private func pauseBriefly() { controller?.clipboard.setPause(.until(.now.addingTimeInterval(900))) }
    @objc private func pauseIndefinitely() { controller?.clipboard.setPause(.indefinite) }
    @objc private func resumeRecording() { controller?.clipboard.setPause(.none) }

    @objc private func statusClicked() {
        if let event = NSApp.currentEvent, event.type == .rightMouseUp, let button = statusItem?.button,
           let pins = controller?.captureTools.pins, let menu = NSApp.mainMenu?.items.first?.submenu {
            statusMenuState = .tracking
            statusMenuSource = NSWorkspace.shared.frontmostApplication
            controller?.captureTools.trackingMenu = menu
            let timer = controller?.hotKey.trackScreenshotDuringMenu()
            defer {
                timer?.invalidate()
                controller?.captureTools.trackingMenu = nil
                statusMenuSource = nil
                if statusMenuState == .openSettings { enqueueSettings() }
                statusMenuState = .idle
            }
            withStatusMenu(in: menu, pins: pins) { attachedMenu in
                NSMenu.popUpContextMenu(attachedMenu, with: event, for: button)
            }
        } else { controller?.toggleQuickPanel() }
    }
    @objc private func chooseWindowPin() {
        // Let the status menu finish restoring focus before ordering the picker.
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.controller?.captureTools.chooseWindowPin() }
        }
    }
    @objc private func showManager() { controller?.showManager() }
    private func updateDockIcon() {
        guard let controller else { return }
        let policy: NSApplication.ActivationPolicy = controller.shouldShowDockIcon ? .regular : .accessory
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }
    @objc private func selectDockMode(_ item: NSMenuItem) {
        guard let value = item.representedObject as? String, let mode = DockMode(rawValue: value) else { return }
        controller?.setDockMode(mode)
    }
    @objc private func restorePreview() {
        _ = controller?.captureTools.restoreMinimizedPreview()
    }
    @objc private func showSettings() {
        if statusMenuState != .idle {
            statusMenuState = .openSettings
        } else {
            enqueueSettings()
        }
    }

    private func enqueueSettings() {
        // Dispatch wakes the main loop even if the user sends no further input.
        DispatchQueue.main.async { [weak self] in self?.controller?.showSettings() }
    }
    @objc private func newTodo() { controller?.todoWindows.add() }
    @objc private func newDesktopNote() {
        if let controller, let note = controller.store.newNote() { controller.showDesktopNote(note) }
    }
    @objc private func newNote() { controller?.newNoteFromMenu() }
    @objc private func addFiles() { controller?.addFilesFromMenu() }
    @objc private func captureCommand(_ sender: NSMenuItem) {
        guard let action = HotKeyAction(rawValue: UInt32(sender.tag)) else { return }
        if action == .screenshot, NSApp.currentEvent?.type != .keyDown {
            RunLoop.main.perform(inModes: [.default]) { [weak self] in
                MainActor.assumeIsolated { self?.controller?.performShortcut(.screenshot) }
            }
        } else {
            controller?.performShortcut(action)
        }
    }
    @objc private func translationCommand(_ sender: NSMenuItem) {
        guard let action = HotKeyAction(rawValue: UInt32(sender.tag)) else { return }
        let source = statusMenuSource ?? NSWorkspace.shared.frontmostApplication
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.controller?.performShortcut(action, sourceApplication: source) }
        }
    }
    @objc private func toggleDesktopFloatingBall() {
        guard let controller else { return }
        controller.setDesktopFloatingBallEnabled(!controller.settings.desktopFloatingBallEnabled)
    }
    @objc private func tilePins() { controller?.captureTools.tilePins() }
    @objc private func restorePinLayout() { controller?.captureTools.restorePinLayout() }
    @objc private func showPins() { controller?.captureTools.setPinsVisible(true) }
    @objc private func hidePins() { controller?.captureTools.setPinsVisible(false) }
    @objc private func toggleDesktopPeek() {
        guard let pins = controller?.captureTools.pins else { return }
        if pins.isPeeking { pins.endPeek() } else { pins.beginPeek() }
    }
    @objc private func unlockDesktop() { controller?.captureTools.pins.unlockAll() }
    @objc private func closeDesktop() { controller?.captureTools.pins.closeAll() }
    @objc private func disablePinPassThrough() { controller?.captureTools.disablePinPassThrough() }
    func restartForPermissions() {
        guard !restartingForPermissions else { return }
        restartingForPermissions = true
        NSApp.terminate(nil)
    }

    @objc private func quit() { NSApp.terminate(nil) }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        defer { restartingForPermissions = false; restoreRequest = nil }
        guard controller?.captureTools.confirmQuit() != false else { return .terminateCancel }
        guard NSApp.keyWindow?.makeFirstResponder(nil) != false else { return .terminateCancel }
        // All editors commit synchronously. A main-actor task can stall inside AppKit's termination loop.
        guard controller?.flushNoteEditors() != false else {
            controller?.showManager()
            return .terminateCancel
        }
        if let (stage, count) = restoreRequest, let controller {
            do {
                try PermissionReturn.scheduleReopen()
                try LibraryRestore(root: controller.store.directory).schedule(stage, count: count)
            } catch {
                (controller.windows.settingsHost as? NativeSettingsController)?.errorMessage = error.localizedDescription
                return .terminateCancel
            }
        } else if restartingForPermissions {
            do { try PermissionReturn.scheduleReopen() }
            catch {
                (controller?.windows.settingsHost as? NativeSettingsController)?.permissions.message =
                    uiText("无法自动重新打开，请手动退出并重新打开 Zavebar。", "Couldn’t reopen automatically. Quit and reopen Zavebar manually.")
                return .terminateCancel
            }
        }
        controller?.stop()
        if let statusDragMonitor { NSEvent.removeMonitor(statusDragMonitor) }
        finishStatusDrag()
        return .terminateNow
    }
    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard let controller else { return true }
        controller.windows.reopenFromDock()
        return false
    }
}
