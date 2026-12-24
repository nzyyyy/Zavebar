import AppKit
import Carbon
import ImageIO
import SwiftData
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import ZavebarKit

@Suite(.serialized) @MainActor
struct ClipboardMonitorTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    @Test func clipboardChangeTrackerSuppressesOwnWritesAndAllowsLaterUserCopies() {
        var tracker = ClipboardChangeTracker(initialCount: 1)
        #expect(tracker.shouldCapture(changeCount: 1) == false)
        #expect(tracker.shouldCapture(changeCount: 2) == true)
        tracker.didWrite(changeCount: 3)
        #expect(tracker.shouldCapture(changeCount: 3) == false)
        #expect(tracker.shouldCapture(changeCount: 4) == true)
        #expect(tracker.shouldCapture(changeCount: 4) == false)
    }

    @Test func clipboardPrivacyDefaultsOffAndRetainsExclusionsWhenDisabled() {
        let defaults = MemoryDefaults()
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.clipboardTextFilter.enabled)
        #expect(settings.clipboardTextFilter.rules.count == 4)
        #expect(settings.clipboardTextFilter.rules.filter { !$0.enabled }.map(\.id) == ["digits"])
        defaults.set(["digits", "privateKey"], forKey: "clipboardTextFilters")
        #expect(settings.ignoredClipboardMarkers.isEmpty)
        #expect(!settings.excludeClipboardApps)
        #expect(settings.excludedClipboardApps.isEmpty)
        settings.ignoredClipboardMarkers = [.concealed, .generated]
        settings.excludeClipboardApps = true
        settings.excludedClipboardApps = ["test.private"]
        let restored = AppSettings(defaults: defaults)
        #expect(restored.ignoredClipboardMarkers == [.concealed, .generated])
        #expect(restored.clipboardTextFilter.enabled)
        #expect(restored.clipboardTextFilter.rules.filter(\.enabled).map(\.id) == ["digits", "privateKey"])
        #expect(restored.excludeClipboardApps)
        #expect(restored.disabledClipboardExclusions.isEmpty)
        restored.disabledClipboardExclusions.insert("test.private")
        restored.excludeClipboardApps = false
        let disabled = AppSettings(defaults: defaults)
        #expect(!disabled.excludeClipboardApps)
        #expect(disabled.excludedClipboardApps == ["test.private"])
        disabled.excludeClipboardApps = true
        #expect(disabled.disabledClipboardExclusions == ["test.private"])
        disabled.excludedClipboardApps.removeAll()
        disabled.excludedClipboardApps.append("test.private")
        #expect(AppSettings(defaults: defaults).disabledClipboardExclusions.isEmpty)
    }

    @Test func textFiltersDistinguishContextNumericCodesAndKeyFormats() {
        func matches(_ text: String) -> [ClipboardTextPreset] {
            ClipboardTextPreset.allCases.filter { ClipboardTextFilter(legacy: [$0.rawValue]).check(text) == .skip }
        }
        let samples: [(ClipboardTextPreset, String)] = [
            (.verificationCode, "您的验证码为 836291，5 分钟内有效"),
            (.verificationCode, "Your verification code is 836291"),
            (.verificationCode, "1234 is your security code."),
            (.verificationCode, "OTP: 12345678"),
            (.digits, " 123456\n"),
            (.privateKey, "-----BEGIN OPENSSH PRIVATE KEY-----\nexample"),
            (.privateKey, "-----BEGIN PRIVATE KEY-----"),
            (.privateKey, "-----BEGIN PGP PRIVATE KEY BLOCK-----"),
            (.apiKey, "KEY=sk-proj-" + String(repeating: "a", count: 24)),
            (.apiKey, "sk_live_" + String(repeating: "a", count: 24)),
            (.apiKey, "AIza" + String(repeating: "x", count: 35)),
        ]
        for (expected, text) in samples {
            #expect(matches(text) == [expected])
        }
        for text in ["订单号 123456", "2026-12-24", "验证码已发送，订单号 123456", "OTP: 123456789",
                     "123", "123456789", "abc@123456", "-----BEGIN PUBLIC KEY-----", "sk-example", "let code = 123456"] {
            #expect(matches(text).isEmpty)
        }
    }

    @Test func customRulesAndDeletedPresetsSurviveDisablingAndRestarting() {
        let defaults = MemoryDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.clipboardTextFilter.enabled = true
        settings.clipboardTextFilter.rules.removeAll()
        let rule = ClipboardTextRule(name: "Example", pattern: #"ID-\d{3}"#)
        settings.clipboardTextFilter.rules.append(rule)
        #expect(settings.clipboardTextFilter.check("text ID-321") == .skip)
        settings.clipboardTextFilter.rules[0].enabled = false
        #expect(settings.clipboardTextFilter.check("text ID-321") == .allow)
        settings.clipboardTextFilter.rules[0].pattern = "new"
        settings.clipboardTextFilter.rules[0].enabled = true
        settings.clipboardTextFilter.enabled = false
        let restored = AppSettings(defaults: defaults)
        #expect(restored.clipboardTextFilter == settings.clipboardTextFilter)
        #expect(restored.clipboardTextFilter.check("new") == .allow)
        restored.clipboardTextFilter.enabled = true
        #expect(restored.clipboardTextFilter.check("new") == .skip)
        #expect(restored.clipboardTextFilter.check("ID-321") == .allow)
        restored.clipboardTextFilter.rules.removeAll()
        #expect(AppSettings(defaults: defaults).clipboardTextFilter.rules.isEmpty)
        #expect(ClipboardTextRule(pattern: "  ").expression == nil)
        #expect(ClipboardTextRule(pattern: "(").expression == nil)
    }

    @Test func textFiltersOnlyAffectNewHistoryAndSkipRetries() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let board = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let monitor = ClipboardMonitor(store: store, pasteboard: board)
        func copy(_ text: String) throws {
            board.clearContents()
            try #require(board.setString(text, forType: .string))
        }
        try copy("验证码：111111")
        monitor.poll()
        library.settings.clipboardTextFilter = ClipboardTextFilter(legacy: ["verificationCode"])
        try copy("验证码：222222")
        monitor.resumeByUser()
        #expect(try monitor.readTranslationText() == "验证码：222222")
        try copy("333333")
        monitor.poll()
        library.settings.clipboardTextFilter = ClipboardTextFilter(legacy: ["digits"])
        try copy("444444")
        monitor.poll()
        library.settings.clipboardTextFilter.enabled = false
        monitor.resumeByUser()
        #expect(Set(store.records.map(\.body)) == ["验证码：111111", "333333"])
        try copy("444444")
        monitor.poll()
        #expect(store.records.contains { $0.body == "444444" })
    }

    @Test func markersOnlySkipEnabledTypesAndLeaveExplicitReadsAvailable() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let board = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let monitor = ClipboardMonitor(store: store, pasteboard: board)
        for marker in ClipboardMarker.allCases {
            func copy(_ text: String) throws {
                let item = NSPasteboardItem()
                try #require(item.setString(text, forType: .string))
                try #require(item.setData(Data(), forType: .init(marker.rawValue)))
                board.clearContents()
                try #require(board.writeObjects([item]))
            }
            library.settings.ignoredClipboardMarkers = [marker]
            try copy("hidden")
            monitor.resumeByUser()
            try copy("hidden again")
            monitor.poll()
            #expect(try monitor.readTranslationText() == "hidden again")
            library.settings.ignoredClipboardMarkers = Set(ClipboardMarker.allCases).subtracting([marker])
            monitor.resumeByUser()
            #expect(!store.records.contains { $0.body.hasPrefix("hidden") })
            try copy(marker.rawValue)
            monitor.poll()
            #expect(store.records.contains { $0.body == marker.rawValue })
        }
    }

    @Test func disablingOneExclusionAllowsCopiesOnlyFromThatApp() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let board = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let settings = library.settings
        settings.excludeClipboardApps = true
        settings.excludedClipboardApps = ["test.first", "test.second"]
        settings.disabledClipboardExclusions.insert("test.first")
        var active = "test.first"
        let monitor = ClipboardMonitor(store: store, pasteboard: board, frontmostID: { active })
        func copy(_ text: String, from app: String) throws {
            board.clearContents()
            try #require(board.setString(text, forType: .string))
            try #require(board.setString(app, forType: .init("org.nspasteboard.source")))
            monitor.applicationDeactivated(app)
            monitor.poll()
        }
        try copy("allowed", from: active)
        active = "test.second"
        try copy("other app", from: active)
        settings.disabledClipboardExclusions.remove("test.first")
        active = "test.first"
        try copy("excluded again", from: active)
        #expect(store.records.map(\.body) == ["allowed"])
    }

    @Test func excludedAppsSkipSourceTagsForegroundAndCopiesBeforeSwitching() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let board = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        let excluded = "test.private"
        var active = excluded
        let monitor = ClipboardMonitor(store: store, pasteboard: board, frontmostID: { active })
        library.settings.excludedClipboardApps = [excluded]
        library.settings.excludeClipboardApps = true
        board.clearContents()
        try #require(board.setString("foreground", forType: .string))
        monitor.poll()
        active = "test.other"
        monitor.resumeByUser()
        board.clearContents()
        try #require(board.setString("fast switch", forType: .string))
        monitor.applicationDeactivated(excluded)
        monitor.poll()
        monitor.resumeByUser()
        board.clearContents()
        try #require(board.setString("tagged", forType: .string))
        try #require(board.setString(excluded, forType: .init("org.nspasteboard.source")))
        monitor.poll()
        #expect(store.records.isEmpty)
        board.clearContents()
        try #require(board.setString("allowed", forType: .string))
        monitor.poll()
        library.settings.excludeClipboardApps = false
        active = excluded
        board.clearContents()
        try #require(board.setString("disabled", forType: .string))
        monitor.poll()
        #expect(Set(store.records.map(\.body)) == ["allowed", "disabled"])
    }

    @Test func pauseSkipsSecretsAcrossRestartExpiryPermissionAndSelection() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let board = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { board.releaseGlobally() }
        func monitor() -> ClipboardMonitor {
            ClipboardMonitor(store: store, pasteboard: board, accessPolicy: { .allowed })
        }
        let first = monitor()
        first.setPause(.indefinite)
        board.clearContents()
        #expect(board.setString("secret", forType: .string))
        first.resumeByUser()
        let second = monitor()
        #expect(second.pause == .indefinite)
        second.suspendCapture()
        second.resumeCapture()
        second.poll()
        second.setPause(.none)
        second.resumeByUser()
        second.poll()
        #expect(store.records.isEmpty)
        second.setPause(.until(now))
        board.clearContents()
        #expect(board.setString("code", forType: .string))
        let third = monitor()
        third.poll(now: now)
        #expect(third.pause == .none)
        third.poll()
        monitor().resumeByUser()
        #expect(store.records.isEmpty)
        board.clearContents()
        #expect(board.setString("public", forType: .string))
        third.poll()
        #expect(store.records.map(\.body) == ["public"])
        third.setPause(.until(.now.addingTimeInterval(-60)))
        board.clearContents()
        #expect(board.setString("skip on launch", forType: .string))
        let relaunched = monitor()
        #expect(relaunched.pause == .none)
        relaunched.poll()
        relaunched.resumeByUser()
        #expect(store.records.map(\.body) == ["public"])
    }

    @Test func suspendedClipboardCaptureIgnoresTemporaryCopies() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let pasteboard = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard, accessPolicy: { .allowed })

        monitor.suspendCapture()
        pasteboard.clearContents()
        #expect(pasteboard.setString("forced copy", forType: .string))
        monitor.poll()
        #expect(store.records.isEmpty)
        monitor.resumeCapture()
        monitor.poll()
        #expect(store.records.isEmpty)

        pasteboard.clearContents()
        #expect(pasteboard.setString("user copy", forType: .string))
        monitor.poll()
        #expect(store.records.count == 1)
    }

    @Test func clipboardRoundTripSupportsTextImageAndFileGroups() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let pasteboard = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard)
        let text = try store.capture(.text("text\n链接 https://example.com"))
        #expect(monitor.copy(text))
        #expect(pasteboard.string(forType: .string) == text.body)
        if case .text(let value) = try ClipboardMonitor.read(from: pasteboard) { #expect(value == text.body) }
        else { Issue.record("Expected a text clipboard snapshot") }
        monitor.poll()
        #expect(store.records.count == 1)
        let png = try samplePNG()
        let image = try store.capture(.image(png))
        #expect(monitor.copy(image))
        #expect(pasteboard.data(forType: .png) == png)
        if case .image(let data) = try ClipboardMonitor.read(from: pasteboard) { #expect(data == png) }
        else { Issue.record("Expected an image clipboard snapshot") }
        let folder = library.root.appendingPathComponent("folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = try [library.file("文件 with spaces.txt"), library.file("two.txt"), folder]
        let files = try store.capture(.files(urls))
        let copiedFiles = monitor.copy(files)
        #expect(copiedFiles)
        let pasted = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(pasted?.map { $0.standardizedFileURL.resolvingSymlinksInPath().path } == urls.map(\.path))
        if case .files(let files) = try ClipboardMonitor.read(from: pasteboard) {
            #expect(files.map { $0.standardizedFileURL.resolvingSymlinksInPath().path } == urls.map(\.path))
        } else { Issue.record("Expected a grouped file clipboard snapshot") }
        #expect(monitor.copy(files, pathsOnly: true))
        #expect(pasteboard.string(forType: .string) == urls.map(\.path).joined(separator: "\n"))
    }

    @Test func notesDoNotWriteToClipboard() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let note = try #require(store.newNote())
        let pasteboard = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard, accessPolicy: { .allowed })
        pasteboard.setString("保留剪贴板", forType: .string)
        let changeCount = pasteboard.changeCount
        store.updateNote(note, title: "标题", body: "正文\n第二行")
        #expect(!monitor.copy(note))
        #expect(pasteboard.changeCount == changeCount)
        #expect(pasteboard.string(forType: .string) == "保留剪贴板")
    }

    @Test func invalidCopyDoesNotEraseCurrentClipboard() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let pasteboard = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("keep clipboard", forType: .string)
        let file = try library.file()
        let record = try #require(store.addFiles([file]))
        try FileManager.default.removeItem(at: file)
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard)
        #expect(!monitor.copy(record))
        #expect(pasteboard.string(forType: .string) == "keep clipboard")
    }

    @Test func unreadableFileCopyPreservesClipboardAndRecoversWhenAccessReturns() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let file = try library.file()
        let record = try #require(store.addFiles([file]))
        let pasteboard = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("keep clipboard", forType: .string)
        let changeCount = pasteboard.changeCount
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard, accessPolicy: { .allowed })
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        try #require(!FileManager.default.isReadableFile(atPath: file.path))
        let copiedWithoutAccess = monitor.copy(record)
        #expect(!copiedWithoutAccess)
        #expect(pasteboard.changeCount == changeCount)
        #expect(pasteboard.string(forType: .string) == "keep clipboard")
        #expect(store.notice != nil)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(monitor.copy(record))
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        #expect(urls?.map { $0.standardizedFileURL.resolvingSymlinksInPath().path } == [file.path])
        monitor.poll()
        #expect(store.records.count == 1)
    }

    @Test func deniedAndAskPoliciesNeverReadAutomaticallyAndCanRecover() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let pasteboard = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        var policy: ClipboardMonitor.AccessPolicy = .denied
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard, accessPolicy: { policy })
        pasteboard.clearContents()
        pasteboard.setString("not yet", forType: .string)
        monitor.poll()
        #expect(monitor.state == .denied)
        #expect(store.records.isEmpty)
        policy = .ask
        monitor.poll()
        #expect(monitor.state == .needsConsent)
        #expect(store.records.isEmpty)
        policy = .allowed
        monitor.poll()
        #expect(monitor.state == .running)
        #expect(store.records.first?.body == "not yet")
    }

    @Test func capturedClipboardOutputUsesExistingHistoryPermission() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let pasteboard = NSPasteboard(name: .init("ZavebarCaptureTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        var policy: ClipboardMonitor.AccessPolicy = .denied
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard, accessPolicy: { policy })
        try monitor.copyCapture(.text("OCR result"))
        #expect(pasteboard.string(forType: .string) == "OCR result")
        monitor.poll()
        #expect(store.records.isEmpty)
        policy = .allowed
        monitor.poll()
        #expect(store.records.first?.body == "OCR result")
    }

    @Test func explicitCopyUpdatesCopyTimeWithoutReorderingAndFailurePreservesIt() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store(inMemory: false)
        let captured = Date.now.addingTimeInterval(-60)
        let text = try store.capture(.text("copy timestamp"), now: captured)
        let originalTouch = text.touchedAt
        let pasteboard = NSPasteboard(name: .init("ZavebarTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard)
        #expect(monitor.copy(text))
        #expect(try #require(text.lastCopiedAt) > captured)
        #expect(text.touchedAt == originalTouch)
        let persistedCopyTime = try #require(text.lastCopiedAt)
        let reopened = try library.store(inMemory: false)
        #expect(reopened.records.first { $0.id == text.id }?.lastCopiedAt == persistedCopyTime)
        monitor.poll()
        #expect(store.records.count == 1)

        let file = try library.file()
        let files = try store.capture(.files([file]), now: captured)
        let failedCopyTime = files.lastCopiedAt
        try FileManager.default.removeItem(at: file)
        #expect(!monitor.copy(files))
        #expect(files.lastCopiedAt == failedCopyTime)
    }

    @Test func translationUsesPlainTextAndCopyStaysOutOfClipboardHistory() throws {
        let library = try TestLibrary(); defer { library.clean() }
        let store = try library.store()
        let pasteboard = NSPasteboard(name: .init("ZavebarTranslationTests-" + UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let monitor = ClipboardMonitor(store: store, pasteboard: pasteboard, accessPolicy: { .allowed })
        #expect(pasteboard.setString("Original text", forType: .string))
        #expect(try monitor.readTranslationText() == "Original text")
        #expect(store.records.isEmpty)
        try monitor.copyTextWithoutHistory("译文")
        #expect(pasteboard.string(forType: .string) == "译文")
        monitor.poll()
        #expect(store.records.isEmpty)
        let denied = ClipboardMonitor(store: store, pasteboard: pasteboard, accessPolicy: { .denied })
        #expect(throws: CocoaError.self) { try denied.readTranslationText() }
    }
}
