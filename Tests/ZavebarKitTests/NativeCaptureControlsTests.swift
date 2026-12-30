import AppKit
import ScreenCaptureKit
import Testing
@testable import ZavebarKit

@Suite(.serialized) @MainActor
struct NativeCaptureControlsTests {
    @Test func annotationFieldsKeepLiteralInput() throws {
        let options = CaptureOptions { controls in
            controls.field(uiText("水印内容", "Watermark text"), "Zavebar") { _ in }
            controls.slider("透明度", 50, 0...100) { _ in }
            controls.color(uiText("自定义颜色", "Custom color"), CaptureColor(.black)) { _ in }
        }
        let fields = descendants(options.view).compactMap { $0 as? NSTextField }.filter(\.isEditable)
        #expect(fields.count == 3)
        #expect(fields.allSatisfy { $0.contentType == .zavebarAnnotation })

        let image = try CaptureTestSupport.image(width: 400, height: 240)
        let canvas = CaptureCanvas(document: MarkupDocument(image: image), directEditing: true)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 240),
                              styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = canvas
        canvas.editText(CaptureMark(tool: .text, points: [CGPoint(x: 0.2, y: 0.2)], text: "Zavebar"))
        let editor = try #require(canvas.textEdit?.editor)
        #expect(!editor.isAutomaticSpellingCorrectionEnabled)
        #expect(!editor.isAutomaticTextReplacementEnabled)
        #expect(!editor.isAutomaticQuoteSubstitutionEnabled)
        #expect(!editor.isAutomaticDashSubstitutionEnabled)
        canvas.finishTextEditing(commit: false)
    }

    @Test func foldArtworkLoadsForNavigationAndMarkupTools() throws {
        let names = MarkupTool.allCases.map(\.icon) + LibrarySection.allCases.map(\.symbol) + RecordKind.allCases.map(\.symbol)
            + ["trash", "gearshape", "sun.max", "sidebar.left", "magnifyingglass", "pin", "doc.on.doc",
               "text.viewfinder", "record.circle", "play.fill", "pause.fill", "stop.fill", "character.bubble"]
        for name in names {
            #expect(!FoldIcon.path(name).isEmpty)
            let image = FoldIcon.image(name)
            #expect(image.isTemplate)
            #expect(image.size == NSSize(width: 24, height: 24))
            let data = try #require(image.tiffRepresentation)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            let visible = (0..<bitmap.pixelsHigh).contains { y in
                (0..<bitmap.pixelsWide).contains { x in (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 }
            }
            #expect(visible, "Missing artwork for \(name)")
        }
        #expect(FoldBrand.image.size.width == 96)
    }

    @Test func distinctActionsRenderDifferentArtwork() throws {
        for group in [
            ["eye", "macwindow", "rectangle.split.3x1", "desktop.pin", "pin"],
            ["gearshape", "slider.horizontal.3"], ["trash", "trash.slash"],
            ["folder", "doc.badge.plus", "note.badge.plus", "note.text"],
            ["photo", "photo.badge.plus"], ["xmark", "xmark.circle.fill"],
            ["window.undock", "arrow.up.left.and.arrow.down.right"],
            ["shape.shade", "shape.shade.fill"], ["record.circle", "video"],
            ["clock", "timer"], ["arrow.right", "arrow.up.right"],
            ["speaker.wave.2", "pip", "scissors", "stack"]
        ] {
            var rendered = Set<Data>()
            for name in group {
                #expect(!FoldIcon.path(name).isEmpty)
                let data = try #require(FoldIcon.image(name, size: 16)?.tiffRepresentation)
                #expect(rendered.insert(data).inserted, "Duplicate artwork for \(name)")
            }
        }
    }

    @Test func watermarkPositionsHaveDistinctPreviewsAcrossThemes() throws {
        for theme in WorkspaceTheme.allCases {
            let preview = CaptureStylePreview(theme)
            let images = try CaptureWatermarkPosition.allCases.map { position in
                try #require(preview.choice(position).preview?.tiffRepresentation)
            }
            #expect(Set(images).count == CaptureWatermarkPosition.allCases.count)
        }
    }

    @Test func selectionAndArrowArtworkKeepsNegativeSpace() throws {
        // Sample inside the check cutout and between open strokes on the 24-unit canvas.
        for (name, x, y) in [("checkmark.square.fill", 11, 15), ("checkmark", 10, 12),
                             ("chevron.down", 12, 11), ("arrow.up.right", 13, 6),
                             ("arrow.clockwise", 12, 12)] {
            let data = try #require(FoldIcon.image(name).tiffRepresentation)
            let bitmap = try #require(NSBitmapImageRep(data: data))
            let color = try #require(bitmap.colorAt(x: x * bitmap.pixelsWide / 24, y: y * bitmap.pixelsHigh / 24))
            #expect(color.alphaComponent < 0.05, "Unexpected fill in \(name)")
        }
    }

    @Test func captureToolsUseNativeControlsByDefault() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        #expect(env.controller.captureTools.pins.workspaceTheme == env.store.settings.workspaceTheme)
        #expect(env.controller.captureTools.pins.workspaceTheme == .native)
    }

    @Test func dropPanelUsesNativeHostWithoutInterceptingEvents() throws {
        let panel = StatusDropPanel()
        defer { panel.orderOut(nil) }
        #expect(panel.alphaValue == 1)
        let anchor = CGRect(x: 500, y: 700, width: 24, height: 24)
        let visible = CGRect(x: 0, y: 0, width: 1200, height: 900)
        panel.show(below: anchor, in: visible)
        #expect(panel.alphaValue == 1)
        #expect(panel.frame == StatusDropPanel.frame(below: anchor, in: visible))
        #expect(panel.contentView?.hitTest(NSPoint(x: 10, y: 10)) == nil)
        #expect(panel.contentView?.hitTest(NSPoint(x: 128, y: 47)) == nil)
        panel.setTargeted(true)
        panel.applyWorkspaceTheme(.light)
        #expect(panel.isTargeted)
        #expect(panel.dropTheme == .light)
        #expect(panel.appearance?.name == .aqua)
        #expect(!panel.canBecomeKey && !panel.canBecomeMain)
        panel.orderOut(nil)
        panel.show(below: anchor, in: visible)
        #expect(panel.isVisible)
        #expect(!panel.isTargeted)
    }

    @Test func floatingBallKeepsHandleAnchoredWhenReversing() async throws {
        let suite = "ZavebarBall-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let screen = try #require(NSScreen.main)
        for x in [screen.visibleFrame.minX + 60, screen.visibleFrame.maxX - 60] {
            let center = CGPoint(x: x, y: screen.visibleFrame.midY)
            defaults.set(NSStringFromPoint(center), forKey: "desktopFloatingBallPosition")
            let ball = DesktopFloatingBall(defaults: defaults)
            defer { ball.hide() }
            ball.show()
            let handle = try #require(descendants(ball.contentView).first { $0.accessibilityLabel() == uiText("展开桌面工具", "Show desktop tools") })
            let toggle = NSSelectorFromString("toggleTools")
            for _ in 0..<3 { _ = ball.perform(toggle) }
            try await Task.sleep(for: .milliseconds(250))
            #expect(ball.frame.width == 186)
            #expect(abs(ball.frame.minX + handle.frame.midX - x) <= 1)
            #expect(ball.contentView?.layer?.mask == nil)
            _ = ball.perform(toggle)
            try await Task.sleep(for: .milliseconds(250))
            #expect(ball.frame.width == 42)
            #expect(abs(ball.frame.midX - x) <= 1)
            #expect(ball.contentView?.layer?.mask == nil)
        }
    }

    @Test(arguments: [WorkspaceTheme.native, .light])
    func floatingBallNativeControlsLayoutAndActions(theme: WorkspaceTheme) throws {
        let names = "ZavebarNativeCapture-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: names))
        let screen = try #require(NSScreen.main)
        let visible = screen.visibleFrame
        let center = CGPoint(x: visible.midX + 150, y: visible.midY)
        defaults.set(NSStringFromPoint(center), forKey: "desktopFloatingBallPosition")
        let ball = DesktopFloatingBall(defaults: defaults)
        defer {
            ball.hide()
            defaults.removePersistentDomain(forName: names)
        }
        ball.applyWorkspaceTheme(theme)
        ball.show()
        ball.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let glass: NSView?
        if #available(macOS 26.0, *) {
            let view = try #require(ball.contentView?.subviews.first { $0 is NSGlassEffectView } as? NSGlassEffectView)
            #expect(view.isHidden)
            #expect(view.cornerRadius == 21)
            glass = view
        } else {
            glass = nil
        }
        #expect(ball.frame.size == CGSize(width: 42, height: 42))
        let buttons = descendants(ball.contentView).compactMap { $0 as? NSButton }
        let handle = try #require(buttons.first { $0.accessibilityLabel() == uiText("展开桌面工具", "Show desktop tools") })
        #expect(handle.frame.size == CGSize(width: 42, height: 42))
        let bitmap = try #require(handle.bitmapImageRepForCachingDisplay(in: handle.bounds))
        handle.cacheDisplay(in: handle.bounds, to: bitmap)
        let mid = bitmap.pixelsWide / 2
        let logo = try #require(bitmap.colorAt(x: mid, y: mid)?.usingColorSpace(.sRGB))
        #expect(logo.greenComponent > 0.65 && logo.blueComponent < 0.6)
        let disk = try #require(bitmap.colorAt(x: mid, y: mid / 4)?.usingColorSpace(.sRGB))
        #expect(disk.alphaComponent > 0.95 && disk.greenComponent < 0.4)
        #expect(bitmap.colorAt(x: 1, y: 1)?.alphaComponent == 0)
        let toolLabels = [uiText("开始截图", "Take Screenshot"), uiText("贴到桌面", "Pin to Desktop"), uiText("延时截图", "Timed Capture"), uiText("快捷面板", "Quick Panel")]
        let tools = toolLabels.compactMap { label in buttons.first { $0.accessibilityLabel() == label } }
        #expect(tools.count == 4)
        #expect(tools.allSatisfy { $0.isHidden })

        _ = ball.perform(NSSelectorFromString("toggleTools"))
        #expect(ball.frame.size == CGSize(width: 186, height: 42))
        #expect(tools.allSatisfy { !$0.isHidden && $0.frame.size == CGSize(width: 34, height: 34) })
        if let glass {
            #expect(glass.isHidden == NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
        } else {
            #expect(ball.contentView?.layer?.backgroundColor != nil)
        }
        #expect(handle.accessibilityLabel() == uiText("收起桌面工具", "Hide desktop tools"))
        let tool = tools[0]
        let point = tool.convert(CGPoint(x: tool.bounds.midX, y: tool.bounds.midY), to: ball.contentView)
        #expect(ball.contentView?.hitTest(point) === tool || ball.contentView?.superview?.hitTest(point) === tool)

        ball.canDelayCapture = { true }
        _ = ball.perform(NSSelectorFromString("toggleCountdown"))
        #expect(ball.frame.size == CGSize(width: 186, height: 42))
        let countdown = try #require(buttons.first { $0 !== handle && ($0.accessibilityLabel() ?? "").contains(uiText("取消延时截图", "Cancel Timed Capture")) })
        #expect(handle.accessibilityLabel() == uiText("取消延时截图", "Cancel Timed Capture"))
        #expect(!countdown.isHidden)
        #expect(countdown.title.contains(uiText("秒", "s · Cancel")))
        countdown.sendAction(countdown.action, to: countdown.target)
        #expect(countdown.isHidden)
        if let glass { #expect(glass.isHidden) }
        ball.applyWorkspaceTheme(theme, glass: false)
        _ = ball.perform(NSSelectorFromString("toggleTools"))
        if let glass { #expect(glass.isHidden) }
        #expect(ball.contentView?.layer?.backgroundColor != nil)
        ball.hide()
        ball.show()
        #expect(ball.frame.width == 42 && tools.allSatisfy { $0.isHidden })
    }

    @Test func windowPointerEffectsFollowTheWindowUnderTheMouse() {
        let target = RecordingWindow(id: 42, processID: 2, name: "测试窗口")
        let recorder = CaptureRecording(displayID: 0, rect: .zero, pixelSize: .zero,
                                        directory: FileManager.default.temporaryDirectory, windowTarget: target)
        let config = SCStreamConfiguration()
        for cursor in [true, false] {
            for clicks in [true, false] {
                recorder.showsCursor = cursor
                recorder.showMouseClicks = clicks
                for hit: Int? in [nil, 42, 43, 0, 42] {
                    recorder.applyPointerOptions(to: config, hitWindow: hit)
                    #expect(config.showsCursor == (cursor && hit == 42))
                    #expect(config.showMouseClicks == (clicks && hit == 42))
                    let changed = recorder.applyPointerOptions(to: config, hitWindow: hit)
                    #expect(!changed)
                }
            }
        }
        let area = CaptureRecording(displayID: 0, rect: .zero, pixelSize: .zero,
                                    directory: FileManager.default.temporaryDirectory)
        area.showMouseClicks = true
        area.applyPointerOptions(to: config, hitWindow: nil)
        #expect(config.showsCursor && config.showMouseClicks)
    }

    @Test func restoringWindowResumesOnlyAutomaticPauses() {
        for manuallyPaused in [false, true] {
            var visibility = CaptureRecording.WindowVisibility.visible
            let paused = visibility.update(visible: false, paused: manuallyPaused)
            #expect(paused && visibility.hint != nil)
            let stillPaused = visibility.update(visible: false, paused: paused)
            #expect(stillPaused)
            let restored = visibility.update(visible: true, paused: stillPaused)
            #expect(restored == manuallyPaused)
            #expect(visibility.hint == nil)
        }
    }

    @Test func windowRecordingDefaultsToWindowAndCanSwitchBackToArea() throws {
        let frame = CGRect(x: -20_000, y: -19_800, width: 200, height: 100)
        let target = RecordingWindow(id: 42, processID: ProcessInfo.processInfo.processIdentifier, name: "应用 · 标题")
        let recorder = CaptureRecording(displayID: 0, rect: frame, pixelSize: frame.size,
                                        directory: FileManager.default.temporaryDirectory, windowTarget: target)
        recorder.show(near: frame)
        defer { recorder.cancel() }
        let bar = try #require(recorder.panel?.contentView as? NativeRecordingBar)
        let mode = try #require(bar.subviews.compactMap { $0 as? NSSegmentedControl }.first)
        let name = try #require(bar.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == target.name })
        bar.layoutSubtreeIfNeeded()
        #expect(recorder.recordsWindow && mode.selectedSegment == 0 && !mode.isHidden)
        #expect(!name.isHidden && name.frame.minX > mode.frame.maxX && bar.bounds.contains(name.frame))
        mode.selectedSegment = 1
        mode.sendAction(mode.action, to: mode.target)
        #expect(!recorder.recordsWindow && name.isHidden)
        mode.selectedSegment = 0
        mode.sendAction(mode.action, to: mode.target)
        #expect(recorder.recordsWindow && !name.isHidden)
        bar.update(theme: .native, phase: .paused, systemAudio: true, microphone: false, showMouseClicks: false,
                   clock: "00:05", message: uiText("请先恢复窗口", "Restore the window first"), recordsWindow: true, windowUnavailable: true)
        #expect(mode.isHidden && !name.isHidden)
        let resume = try #require(bar.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == uiText("继续", "Resume") })
        #expect(!resume.isEnabled)
    }

    @Test func nativeRecordingBarDrivesRecorderAndCancelsOnce() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let recorder = CaptureRecording(displayID: 0, rect: CGRect(x: 0, y: 0, width: 100, height: 100),
                                        pixelSize: CGSize(width: 100, height: 100), directory: directory)
        var canceled = 0
        recorder.canceled = { canceled += 1 }
        defer { recorder.stop() }
        recorder.show(near: CGRect(x: -20_000, y: -19_800, width: 100, height: 100))
        let window = try #require(recorder.panel)
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let otherPanel = NSPanel(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
        otherPanel.orderFrontRegardless()
        defer { otherPanel.orderOut(nil) }
        let excluded = Set(recorder.excludedWindowNumbers)
        #expect(excluded.count == 2)
        #expect(excluded.contains(window.windowNumber))
        #expect(!excluded.contains(otherPanel.windowNumber))
        let bar = try #require(window.contentView as? NativeRecordingBar)
        let ready = window.frame.size
        #expect(ready == bar.intrinsicContentSize && ready.width < 520 && ready.height == 48)
        recorder.message = uiText("请先关闭录屏准备窗口再截图", "Close recording setup before taking a screenshot")
        #expect(window.frame.height > ready.height && window.frame.height < 80)
        let singleLine = window.frame.height
        recorder.message = "无法开始录屏。\n请检查屏幕录制权限。"
        #expect(window.frame.height > singleLine && window.frame.height <= 89)
        recorder.message = nil
        #expect(window.frame.size == ready)
        bar.layoutSubtreeIfNeeded()
        #expect(recorder.systemAudio)
        let systemAudio = try #require(descendants(bar).compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == uiText("系统声音", "System Audio") })
        systemAudio.state = .off
        systemAudio.sendAction(systemAudio.action, to: systemAudio.target)
        #expect(!recorder.systemAudio)
        let cursor = try #require(bar.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == uiText("显示指针", "Pointer") })
        let clicks = try #require(bar.subviews.compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == uiText("显示点击", "Clicks") })
        #expect(cursor.state == .on && clicks.state == .off)
        #expect(cursor.frame.maxX < clicks.frame.minX)
        cursor.state = .off
        cursor.sendAction(cursor.action, to: cursor.target)
        #expect(!recorder.showsCursor && !recorder.showMouseClicks)
        clicks.state = .on
        clicks.sendAction(clicks.action, to: clicks.target)
        #expect(!recorder.showsCursor && recorder.showMouseClicks && cursor.state == .off)
        #expect(recorder.phase == .ready)
        let cancel = try #require(descendants(bar).compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == uiText("取消", "Cancel") })
        cancel.sendAction(cancel.action, to: cancel.target)
        #expect(canceled == 1)
        #expect(!window.isVisible)
    }

    @Test func nativeRecordingBarUpdatesPhaseAndFiresEachActionOnce() throws {
        let bar = NativeRecordingBar(frame: .zero)
        let host = NSWindow(contentRect: CGRect(origin: CGPoint(x: -20_000, y: -20_000), size: bar.intrinsicContentSize),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        host.contentView = bar
        host.orderFrontRegardless()
        defer { host.orderOut(nil); host.contentView = nil }
        var actions = [String]()
        bar.onStart = { actions.append("start") }
        bar.onCancel = { actions.append("cancel") }
        bar.onPause = { actions.append("pause") }
        bar.onStop = { actions.append("stop") }
        func button(_ label: String) throws -> NSButton {
            try #require(descendants(bar).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == label })
        }
        bar.update(theme: .native, phase: .ready, systemAudio: true, microphone: false,
                   showMouseClicks: false, clock: "00:00", message: "")
        bar.layoutSubtreeIfNeeded()
        let start = try button(uiText("开始录屏", "Record"))
        #expect(start.isEnabled)
        #expect(try button(uiText("暂停", "Pause")).isHidden)
        start.sendAction(start.action, to: start.target)
        #expect(actions == ["start"])

        bar.update(theme: .light, phase: .starting, systemAudio: true, microphone: false,
                   showMouseClicks: false, clock: "00:00", message: "启动失败")
        bar.layoutSubtreeIfNeeded()
        let starting = try button(uiText("开始录屏", "Record"))
        #expect(!starting.isEnabled)
        let cancel = try button(uiText("取消", "Cancel"))
        #expect(!cancel.isEnabled)
        let message = try #require(descendants(bar).compactMap { $0 as? NSTextField }
            .first { $0.stringValue == "启动失败" })
        #expect(!message.isHidden)
        #expect(message.textColor == WorkspaceTheme.light.nsDanger)

        bar.update(theme: .native, phase: .paused, systemAudio: true, microphone: false,
                   showMouseClicks: false, clock: "00:12", message: "")
        bar.layoutSubtreeIfNeeded()
        #expect(bar.intrinsicContentSize.width < 300 && bar.intrinsicContentSize.height == 48)
        let resume = try button(uiText("继续", "Resume"))
        #expect(!resume.isHidden)
        resume.sendAction(resume.action, to: resume.target)
        #expect(actions == ["start", "pause"])
        let stop = try button(uiText("停止", "Stop"))
        #expect(stop.isEnabled)
        stop.sendAction(stop.action, to: stop.target)
        #expect(actions == ["start", "pause", "stop"])

        bar.update(theme: .native, phase: .finishing, systemAudio: true, microphone: false,
                   showMouseClicks: false, clock: "00:12", message: "")
        bar.layoutSubtreeIfNeeded()
        let stopping = try button(uiText("停止", "Stop"))
        #expect(!stopping.isEnabled)
        let title = try #require(descendants(bar).compactMap { $0 as? NSTextField }
            .first { $0.stringValue == uiText("正在保存…", "Saving…") })
        #expect(!title.isHidden)
    }

    @Test func nativePlaybackControlsFollowPlayerAndExposeLabels() async throws {
        _ = NSApplication.shared
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("native-source.mov")
        try await CaptureTestSupport.makeVideo(at: source)
        let playback = RecordingPlayback(source: source)
        defer { playback.stop() }
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        playback.show()
        let window = try #require(NSApp.windows.first {
            $0.title == uiText("录屏回放", "Recording Playback") && !existing.contains(ObjectIdentifier($0))
        })
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        #expect(window.contentView?.bounds.size == CGSize(width: 700, height: 528))
        #expect(window.minSize == CGSize(width: 435, height: 360))
        try await waitUntil { playback.duration >= 0.01 }
        let bar = try #require(descendants(window.contentView).compactMap { $0 as? NativePlaybackBar }.first)
        bar.layoutSubtreeIfNeeded()
        func button(_ label: String) -> NSButton? {
            descendants(bar).compactMap { $0 as? NSButton }.first { $0.accessibilityLabel() == label }
        }
        func slider(_ label: String) -> NSSlider? {
            descendants(bar).compactMap { $0 as? NSSlider }.first { $0.accessibilityLabel() == label }
        }
        let track = try #require(bar.subviews.compactMap { $0 as? ClipTrack }.first)
        #expect(track.isHidden)
        #expect(bar.bounds.height == 92)
        #expect(slider(uiText("音量", "Volume")) != nil)
        #expect(button(uiText("切换全屏", "Toggle Full Screen")) != nil)
        #expect(button(uiText("画中画", "Picture in Picture")) != nil)
        let format = try #require(descendants(bar).compactMap { $0 as? NSPopUpButton }.first)
        #expect(format.accessibilityLabel() == uiText("导出格式", "Export format"))
        #expect(format.itemTitles == ["MP4", "GIF", "WebP"])
        #expect(try #require(button(uiText("导出…", "Export…"))).isEnabled)

        window.setFrame(NSRect(x: -20000, y: -20000, width: 435, height: 360), display: true)
        try await waitUntil { bar.bounds.width == 435 }
        let position = try #require(slider(uiText("播放位置", "Playback position")))
        position.doubleValue = 0.25
        position.sendAction(position.action, to: position.target)
        try await waitUntil { abs(playback.player.currentTime().seconds - 0.25) < 0.03 }
        let trim = try #require(button(uiText("裁剪", "Trim")))
        trim.sendAction(trim.action, to: trim.target)
        try await waitUntil { !track.isHidden && bar.bounds.height == 154 }
        func edit(_ name: String, _ text: String) throws {
            let field = try #require(bar.subviews.compactMap { $0 as? NSTextField }.first { $0.accessibilityLabel() == name })
            field.stringValue = text
            field.sendAction(field.action, to: field.target)
        }
        try edit(uiText("裁剪起点", "Trim start"), "00:00.23")
        try edit(uiText("裁剪终点", "Trim end"), "0.80")
        #expect(abs(playback.start - 0.23) < 0.001)
        #expect(abs(playback.end - 0.80) < 0.001)
        #expect(NativePlaybackBar.seconds("01:60") == nil)
        #expect(NativePlaybackBar.seconds("nan") == nil)
        trim.sendAction(trim.action, to: trim.target)
        try await waitUntil { track.isHidden && bar.bounds.height == 92 }
        #expect(bar.subviews.compactMap { $0 as? NSTextField }.contains { !$0.isHidden && $0.stringValue == uiText("已裁剪 00:00.57", "Trimmed 00:00.57") })
        trim.sendAction(trim.action, to: trim.target)
        try await waitUntil { !track.isHidden }
        let reset = try #require(button(uiText("重置", "Reset")))
        reset.sendAction(reset.action, to: reset.target)
        #expect(playback.start == 0 && playback.end == playback.duration)
        try await waitUntil { track.end == playback.duration && track.start == 0 }
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            let location = track.convert(NSPoint(x: x, y: track.bounds.midY), to: nil)
            return try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        track.mouseDown(with: try mouse(.leftMouseDown, x: track.bounds.width - 6))
        track.mouseDragged(with: try mouse(.leftMouseDragged, x: 18 + (track.bounds.width - 24) * 0.8 / playback.duration))
        #expect(abs(playback.end - 0.8) < 0.001)
        playback.setClipStart(12)
        #expect(abs(playback.start - 0.79) < 0.001)
        playback.setClipEnd(-1)
        #expect(abs(playback.end - 0.8) < 0.001)
        playback.setClipStart(0)
        format.selectItem(at: 1)
        format.sendAction(format.action, to: format.target)
        #expect(playback.format == .gif)

        playback.message = "导出失败示例"
        try await waitUntil {
            descendants(bar).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "导出失败示例" }
        }
        #expect(descendants(bar).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "导出失败示例" })

        let play = try #require(button(uiText("播放", "Play")))
        play.sendAction(play.action, to: play.target)
        try await waitUntil { playback.player.rate != 0 }
        try await waitUntil { button(uiText("暂停", "Pause")) != nil }
        let pause = try #require(button(uiText("暂停", "Pause")))
        pause.sendAction(pause.action, to: pause.target)
        try await waitUntil { playback.player.rate == 0 }
    }

    @Test func nativeOCRFooterReflectsSelectionAndCopies() async throws {
        var copied: String?
        var favorited: String?
        let result = CaptureOCRResult(words: [
            CaptureWord(text: "示例文字", box: CGRect(x: 0.1, y: 0.4, width: 0.8, height: 0.2), line: 0)
        ])
        let window = CaptureOCRWindow(recognize: { _ in result },
                                      copyText: { copied = $0 }, favoriteText: { favorited = $0 })
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        window.orderFrontRegardless()
        let image = try #require(MarkupDocument.bitmap(width: 100, height: 80)?.makeImage())
        await window.load(image).value
        #expect(window.footerModel.statusText == uiText("识别结果 · 1 行", "Recognized text · 1 line"))
        #expect(window.footerModel.lineCount == 1)
        #expect(!window.footerModel.hasSelection)
        window.textView.setSelectedRange(NSRange(location: 0, length: 2))
        window.textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification))
        #expect(window.footerModel.hasSelection)
        window.footerModel.onCopySelection?()
        #expect(copied == "示例")
        #expect(window.footerModel.completed == .selection)
        window.footerModel.onCopyAll?()
        #expect(copied == "示例文字")
        window.footerModel.onFavorite?()
        #expect(favorited == "示例")
        window.textView.setSelectedRange(NSRange(location: 0, length: 0))
        window.textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification))
        window.footerModel.onFavorite?()
        #expect(favorited == "示例文字")
        #expect(window.footerModel.completed == .favorite)
        window.footerModel.perform(.all) { throw CocoaError(.fileWriteUnknown) }
        #expect(window.footerModel.completed == nil)
        #expect(window.footerModel.failure?.contains(uiText("复制失败", "Copy failed")) == true)
        #expect(window.textView.string == "示例文字")
        window.applyWorkspaceTheme(.dark)
        #expect(window.footerModel.theme == .dark)
        #expect(window.appearance?.name == .darkAqua)

        let empty = CaptureOCRWindow(recognize: { _ in CaptureOCRResult(words: []) },
                                     copyText: { _ in }, favoriteText: { _ in })
        defer { empty.close() }
        empty.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        empty.orderFrontRegardless()
        await empty.load(image).value
        #expect(empty.footerModel.statusText == uiText("识别未完成", "Recognition incomplete"))
        #expect(empty.footerModel.lineCount == 0)
    }

    @Test func nativeImagePinOpensWithoutSelectingTitleButtons() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shelf = PinShelf(directory: directory)
        defer {
            shelf.stop()
            try? FileManager.default.removeItem(at: directory)
        }
        let image = try #require(MarkupDocument.bitmap(width: 420, height: 260)?.makeImage())
        for restored in [false, true] {
            let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
            if restored { shelf.restoreLast() }
            else { try shelf.openImage(image, marks: [], near: nil) }
            let panel = try #require(NSApp.windows.first {
                $0.title == uiText("Zavebar 贴图", "Zavebar Pin") && !existing.contains(ObjectIdentifier($0))
            })
            panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
            await Task.yield()
            let chrome = try #require(descendants(panel.contentView).compactMap { $0 as? PinChromeView }.first)
            let buttons = chrome.subviews.compactMap { $0 as? NSButton }
            #expect(!chrome.isHidden && buttons.filter { !$0.isHidden }.count == 5)
            let body = try #require(panel.contentView as? PinBody)
            let canvas = try #require(body.body)
            let original = canvas.frame
            for type in [NSEvent.EventType.mouseEntered, .mouseExited] {
                let event = try #require(NSEvent.enterExitEvent(with: type, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
                if type == .mouseEntered { body.mouseEntered(with: event) }
                else { body.mouseExited(with: event) }
                #expect(canvas.frame == original)
                if !NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
                    #expect(chrome.alphaValue == (type == .mouseEntered ? 1 : 0))
                }
            }
            #expect(!buttons.contains { $0 === panel.firstResponder })
            let menu = try #require(buttons.first { $0.accessibilityLabel() == uiText("贴图菜单", "Pin Menu") })
            if menu.acceptsFirstResponder {
                #expect(panel.makeFirstResponder(menu))
                #expect(panel.firstResponder === menu)
            }
            panel.close()
        }
    }

    @Test func nativePinChromeSupportsActionsDragRegionsAndLiveSource() throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let shelf = PinShelf(directory: directory)
        defer {
            shelf.stop()
            try? FileManager.default.removeItem(at: directory)
        }
        let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
        try #require(try shelf.open(.text("原生贴图正文")))
        let window = try #require(NSApp.windows.first {
            $0.title == uiText("Zavebar 贴图", "Zavebar Pin") && !existing.contains(ObjectIdentifier($0))
        })
        defer { window.close() }
        window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        let body = try #require(window.contentView as? PinBody)
        body.layoutSubtreeIfNeeded()
        #expect(window.alphaValue == 1 && !window.ignoresMouseEvents)
        let chrome = try #require(descendants(body).compactMap { $0 as? PinChromeView }.first)
        #expect(!chrome.isHidden)
        #expect(chrome.frame == body.bounds)
        let chromeButtons = descendants(chrome).compactMap { $0 as? NSButton }
        let menu = try #require(chromeButtons.first { $0.accessibilityLabel() == uiText("贴图菜单", "Pin Menu") })
        let close = try #require(chromeButtons.first { $0.accessibilityLabel() == uiText("关闭", "Close") })
        #expect(!menu.isHidden && !close.isHidden)
        #expect(menu.frame.size == CGSize(width: 32, height: 32))
        #expect(close.frame.size == CGSize(width: 32, height: 32))
        let pin = try #require(chromeButtons.first { $0.accessibilityLabel() == uiText("取消置顶", "Unpin") })
        let fold = try #require(chromeButtons.first { $0.accessibilityLabel() == uiText("折叠", "Collapse") })
        #expect(menu.frame.maxX <= pin.frame.minX && pin.frame.maxX <= fold.frame.minX && fold.frame.maxX <= close.frame.minX)
        pin.sendAction(pin.action, to: pin.target)
        #expect(window.level == .normal)
        let original = window.frame
        fold.sendAction(fold.action, to: fold.target)
        #expect(window.frame.height < original.height && window.frame.maxY == original.maxY)
        fold.sendAction(fold.action, to: fold.target)
        #expect(window.frame == original)
        #expect(body.canDragWindow(at: CGPoint(x: 200, y: body.bounds.height - 25)))
        #expect(!body.canDragWindow(at: CGPoint(x: menu.frame.midX, y: menu.frame.midY)))
        #expect(!body.canDragWindow(at: CGPoint(x: close.frame.midX, y: close.frame.midY)))
        #expect(!body.canDragWindow(at: CGPoint(x: 20, y: body.bounds.height - 25)))

        for theme in WorkspaceTheme.allCases {
            shelf.workspaceTheme = theme
            #expect(menu.contentTintColor == theme.nsInk)
            #expect(close.contentTintColor == theme.nsInk)
        }
        close.sendAction(close.action, to: close.target)
        #expect(!window.isVisible)

        let png = try samplePNG().base64EncodedString()
        let live = PinChromeView(frame: CGRect(x: 0, y: 0, width: 460, height: 260))
        for width in [460, 385, 305] {
            live.setFrameSize(CGSize(width: width, height: 260))
            live.update(theme: .light, passesMouse: false, live: true,
                        appName: "Microsoft Edge <em>Test</em>", sourceTitle: "A & B \"title\"", iconPNG: png)
            live.layoutSubtreeIfNeeded()
            let labels = descendants(live).compactMap { $0 as? NSTextField }
            let source = try #require(labels.first { $0.stringValue == "Microsoft Edge <em>Test</em>" })
            #expect(source.toolTip == "A & B \"title\"")
            #expect(!labels.contains { $0.stringValue.contains(uiText("画中画", "Picture in Picture")) })
            #expect(source.frame.width > 20)
            let liveButtons = descendants(live).compactMap { $0 as? NSButton }
            #expect(!liveButtons.contains { $0.accessibilityLabel() == uiText("关闭", "Close") && !$0.isHidden })
            let liveMenu = try #require(liveButtons.first { $0.accessibilityLabel() == uiText("贴图菜单", "Pin Menu") })
            #expect(liveMenu.frame.maxX <= live.bounds.width)
            #expect(descendants(live).compactMap { $0 as? NSImageView }.contains { $0.image != nil })
        }
        for theme in WorkspaceTheme.allCases {
            live.update(theme: theme, passesMouse: true, live: true, appName: "Example", sourceTitle: "", iconPNG: png)
            live.layoutSubtreeIfNeeded()
            let children = live.subviews.filter { !$0.isHidden }
            let source = try #require(children.compactMap { $0 as? NSTextField }.first { $0.stringValue == "Example" })
            #expect(source.frame.width >= 60)
            #expect(children.allSatisfy { live.bounds.contains($0.frame) })
            #expect(children.allSatisfy { $0 === source || !$0.frame.intersects(source.frame) })
        }
        live.update(theme: .light, passesMouse: true, live: false, appName: "", sourceTitle: "", iconPNG: "")
        live.layoutSubtreeIfNeeded()
        let passLabels = descendants(live).compactMap { $0 as? NSTextField }
        #expect(passLabels.contains { $0.stringValue == uiText("鼠标穿透已开启 · 从菜单栏解除", "Click-through on · Disable in menu bar") })
        #expect(descendants(live).compactMap { $0 as? NSButton }.allSatisfy { $0.isHidden })
        #expect(!live.interceptsMouse(at: CGPoint(x: live.bounds.width - 29, y: 25)))
        #expect(live.theme == .light)
    }

    @Test func playbackExportStatusFitsMinimumWidth() throws {
        let bar = NativePlaybackBar(frame: CGRect(x: 0, y: 0, width: 435, height: 116))
        let error = "导出失败，无法写入选中的文件夹，请检查文件夹权限后重试。"
        for busy in [true, false] {
            bar.update(theme: .light, duration: 60, position: 0, playing: false, start: 2, end: 50,
                       format: .webp, exporting: busy, hasExport: true, message: busy ? "" : error)
            bar.layoutSubtreeIfNeeded()
            let buttons = bar.subviews.compactMap { $0 as? NSButton }
            let export = try #require(buttons.first { $0.title == (busy ? uiText("正在导出…", "Exporting…") : uiText("导出…", "Export…")) })
            #expect(export.isEnabled == !busy)
            #expect(bar.bounds.maxY - export.frame.maxY >= 8)
            let row = bar.subviews.filter { !$0.isHidden && $0.frame.midY == export.frame.midY }
                .sorted { $0.frame.minX < $1.frame.minX }
            #expect(row.count == 5)
            #expect(row.allSatisfy { bar.bounds.contains($0.frame) && $0.frame.width > 0 })
            #expect(zip(row, row.dropFirst()).allSatisfy { $0.frame.maxX <= $1.frame.minX })
            if !busy {
                let message = try #require(bar.subviews.first { $0.toolTip == error })
                #expect(message.frame.maxY < export.frame.minY)
            }
        }
    }

    @Test func ocrFailureRetryAndCloseDiscardPendingResult() async throws {
        var attempts = 0
        let window = CaptureOCRWindow(recognize: { _ in
            attempts += 1
            if attempts == 1 { throw URLError(.cannotDecodeContentData) }
            return CaptureOCRResult(words: [CaptureWord(text: "成功", box: .zero, line: 0)])
        }, copyText: { _ in }, favoriteText: { _ in })
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        let image = try #require(MarkupDocument.bitmap(width: 50, height: 50)?.makeImage())
        let first = window.load(image)
        #expect(window.footerModel.lineCount == 0)
        await first.value
        let retry = try #require(descendants(window.contentView).compactMap { $0 as? NSButton }.first { $0.title == uiText("重试", "Retry") })
        #expect(!retry.isHidden)
        retry.sendAction(retry.action, to: retry.target)
        try await waitUntil { window.footerModel.lineCount == 1 }
        #expect(retry.isHidden && attempts == 2)
        let pending = window.load(image)
        window.close()
        await pending.value
        #expect(window.footerModel.lineCount == 0 && window.textView.string.isEmpty)
    }

    @Test func imagePinDragRegionsAndFrameAcrossTitleBarThreshold() throws {
        let pin = PinBody(frame: CGRect(x: 0, y: 0, width: 620, height: 158))
        let chrome = PinChromeView()
        pin.addSubview(chrome)
        pin.chrome = chrome
        let image = NSView()
        pin.addSubview(image)
        pin.body = image
        pin.imageSize = pin.bounds.size
        pin.theme = .light
        pin.layoutSubtreeIfNeeded()
        #expect(!pin.showsChrome)
        #expect(image.frame == pin.bounds)
        #expect(pin.canDragWindow(at: CGPoint(x: 310, y: 79)))
        #expect(!pin.canDragWindow(at: CGPoint(x: 16, y: 142)))

        pin.setFrameSize(CGSize(width: 620, height: 242))
        pin.needsLayout = true
        pin.layoutSubtreeIfNeeded()
        #expect(pin.showsChrome)
        #expect(image.frame.minX == 1 && image.frame.maxX == 619)
        #expect(pin.canDragWindow(at: CGPoint(x: 310, y: 220)))
        #expect(pin.canDragWindow(at: CGPoint(x: 310, y: 100)))
        #expect(!pin.canDragWindow(at: CGPoint(x: 550, y: 220)))
        for point in [CGPoint(x: 310, y: 241), CGPoint(x: 310, y: 1),
                      CGPoint(x: 1, y: 120), CGPoint(x: 619, y: 120)] {
            #expect(!pin.canDragWindow(at: point))
        }
        let tools = CaptureToolbar(frame: .zero, embedded: true)
        pin.addSubview(tools)
        pin.tools = tools
        #expect(!pin.canDragWindow(at: CGPoint(x: 310, y: 100)))
    }

    @Test func screenshotHoverFadesAcrossBothTargets() async throws {
        let main = CaptureToolbarButton(uiText("画笔", "Brush"), width: 32) { _ in }
        let dropdown = CaptureToolbarButton(uiText("画笔选项", "Brush options"), width: 18) { _ in }
        let group = CaptureToolGroup(main: main, dropdown: dropdown)
        let host = NSWindow(contentRect: CGRect(x: -20000, y: -20000, width: 50, height: 38),
                            styleMask: [.borderless], backing: .buffered, defer: false)
        defer { host.orderOut(nil); host.contentView = nil }
        host.contentView = group
        host.orderFrontRegardless()
        let event = try #require(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: host.windowNumber, context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        main.mouseEntered(with: event)
        try await waitUntil { abs(main.hoverOpacity - 0.06) < 0.001 }
        let tint = dropdown.contentTintColor
        main.mouseExited(with: event)
        dropdown.mouseEntered(with: event)
        #expect(dropdown.contentTintColor != tint)
        try await Task.sleep(for: .milliseconds(150))
        #expect(abs(main.hoverOpacity - 0.06) < 0.001)
        dropdown.mouseExited(with: event)
        try await waitUntil { main.hoverOpacity == 0 }
    }

    @Test func screenshotSurfacesResolveColorsInTheirOwnAppearance() throws {
        let toolbar = CaptureToolbar(frame: CGRect(x: 0, y: 0, width: 800, height: 460))
        let surfaces = toolbar.subviews.compactMap { $0 as? CaptureToolbarSurface }
        #expect(surfaces.count == 3)
        for dark in [false, true] {
            let expected: WorkspaceTheme = dark ? .dark : .light
            let other = try #require(NSAppearance(named: dark ? .aqua : .darkAqua))
            toolbar.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            other.performAsCurrentDrawingAppearance {
                toolbar.liquidGlassEnabled = false
                for surface in surfaces { surface.applyTheme(.native) }
            }
            for surface in surfaces {
                #expect(surface.layer?.backgroundColor == expected.nsCanvas.cgColor)
                #expect(surface.layer?.borderColor == expected.nsLine.cgColor)
            }
        }
    }

    @Test func screenshotToolbarKeepsNativeBackgroundAcrossThemes() throws {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 460)
        let pixels = try #require(MarkupDocument.bitmap(width: 800, height: 460)?.makeImage())
        let selection = CaptureSelection(displayID: 0, frame: frame, snapshot: pixels, windowRects: [])
        let host = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        defer { host.orderOut(nil); host.contentView = nil }
        host.contentView = selection
        host.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        host.orderFrontRegardless()
        selection.select(CGRect(x: 45, y: 40, width: 640, height: 260))
        let toolbar = try #require(selection.subviews.compactMap { $0 as? CaptureToolbar }.first)
        toolbar.layoutSubtreeIfNeeded()
        let effect = try #require(descendants(toolbar).compactMap { $0 as? CaptureToolbarButton }.first {
            $0.accessibilityLabel() == uiText("截图阴影与边框", "Screenshot shadow and border")
        })
        let badge = try #require(effect.superview as? CaptureToolbarSurface)
        #expect(badge.subviews.contains { ($0 as? NSTextField)?.stringValue == "640 × 260 px" })
        #expect(badge.bounds.contains(effect.frame))
        let center = CGPoint(x: effect.bounds.midX, y: effect.bounds.midY)
        #expect(toolbar.hitTest(effect.convert(center, to: selection)) === effect)
        let row = try #require(toolbar.subviews.flatMap { $0.subviews }.compactMap { $0 as? NSStackView }.first {
            $0.arrangedSubviews.last?.accessibilityLabel() == uiText("复制 (⌘C)", "Copy (⌘C)")
        })
        let surface = try #require(row.superview)
        let copy = try #require(row.arrangedSubviews.last as? NSButton)
        let labels = row.arrangedSubviews.compactMap { $0.accessibilityLabel() }
        #expect(labels.suffix(7) == [uiText("撤销 (⌘Z)", "Undo (⌘Z)"), uiText("更多操作", "More Actions"),
                                     uiText("识别文字 (⇧C)", "Recognize Text (⇧C)"), uiText("贴到桌面 (⌘T)", "Pin to Desktop (⌘T)"),
                                     uiText("保存到本地 (⌘S)", "Save As (⌘S)"), uiText("退出截图 (Esc)", "Exit Capture (Esc)"),
                                     uiText("复制 (⌘C)", "Copy (⌘C)")])
        for theme in WorkspaceTheme.allCases {
            selection.workspaceTheme = theme
            #expect((surface.layer?.backgroundColor?.alpha ?? 0) > 0)
            selection.liquidGlassEnabled = false
            #expect((surface.layer?.backgroundColor?.alpha ?? 0) == 1)
            if #available(macOS 26.0, *) {
                let glass = try #require(surface.subviews.compactMap { $0 as? NSGlassEffectView }.first)
                #expect(glass.isHidden)
                selection.liquidGlassEnabled = true
                #expect(glass.isHidden == NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency)
            } else {
                selection.liquidGlassEnabled = true
                #expect((surface.layer?.backgroundColor?.alpha ?? 0) == 1)
            }
        }
        selection.workspaceTheme = .native
        #expect(copy.contentTintColor == WorkspaceTheme.native.nsOnAccent)
        #expect(surface.layer?.cornerRadius == 15)
    }

    // MARK: - Helpers

    private func descendants(_ view: NSView?) -> [NSView] {
        guard let view else { return [] }
        return view.subviews + view.subviews.flatMap { descendants($0) }
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<120 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        Issue.record("Condition was not met in time")
    }
}
