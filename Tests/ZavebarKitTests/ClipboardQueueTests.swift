import AppKit
import Carbon
import SwiftUI
import Testing
@testable import ZavebarKit

@Suite(.serialized) @MainActor
struct ClipboardQueueTests {
    @Test(arguments: [false, true])
    func queueTransitionsClearAutomaticFocus(compact: Bool) async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let queue = ClipboardQueue(clipboard: env.controller.clipboard) { _, _ in {} }
        defer { queue.close() }
        queue.append(["A"])
        queue.start()
        queue.setCompact(compact)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 328),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        queue.panel = panel
        let host = NSHostingView(rootView: ClipboardQueueView(queue: queue))
        panel.contentView = host
        let control = NSButton()
        host.addSubview(control)
        host.layoutSubtreeIfNeeded()
        await Task.yield()

        func checkTransition(_ change: () -> Void) async throws {
            try #require(panel.makeFirstResponder(control))
            try #require(panel.firstResponder === control)
            change()
            host.layoutSubtreeIfNeeded()
            await Task.yield()
            #expect(panel.firstResponder === panel)
        }

        try await checkTransition { queue.setCompact(!compact) }
        try await checkTransition { queue.setCompact(compact) }
        try await checkTransition { queue.pause() }
        try await checkTransition { queue.start() }
        try await checkTransition { queue.skip() }
        try await checkTransition { queue.collect() }
        try await checkTransition { queue.clear() }
        #expect(panel.makeFirstResponder(control))
        await Task.yield()
        #expect(panel.firstResponder === control)
    }

    @Test func collectsEachAllowedCopyBeforeHistoryDeduplication() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let monitor = env.controller.clipboard
        var pressCopy: (@MainActor () -> Void)?
        let queue = ClipboardQueue(clipboard: monitor) { key, action in
            #expect(key == kVK_ANSI_C)
            pressCopy = action
            return { pressCopy = nil }
        }
        defer { queue.close() }
        queue.collect()
        func copy(_ text: String) throws {
            env.pasteboard.clearContents()
            try #require(env.pasteboard.setString(text, forType: .string))
            monitor.poll()
        }
        pressCopy?()
        try copy("A")
        try copy("A")
        #expect(queue.items.count == 1)
        pressCopy?()
        try copy("A")
        try copy("A")
        #expect(env.store.records.count == 1)
        env.store.settings.clipboardTextFilter = ClipboardTextFilter(legacy: ["verificationCode"])
        try copy("验证码：222222")
        monitor.setPause(.indefinite)
        try copy("private")
        monitor.setPause(.none)
        try copy("B")
        #expect(queue.items.map(\.text) == ["A", "A", "B"])
        #expect(Set(queue.items.map(\.id)).count == 3)
        queue.reverse()
        #expect(queue.items.map(\.text) == ["B", "A", "A"])
        queue.move([0], to: 2)
        #expect(queue.items.map(\.text) == ["A", "B", "A"])
        queue.remove(queue.items[2].id)
        #expect(queue.items.map(\.text) == ["A", "B"])
        queue.close()
        #expect(pressCopy == nil)
        try copy("C")
        #expect(queue.items.isEmpty)
    }

    @Test func oneShortcutAllowsOnlyOneItemAcrossDelayedRewritesAndPanelChanges() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let monitor = env.controller.clipboard
        var shortcuts: [Int: @MainActor () -> Void] = [:]
        let queue = ClipboardQueue(clipboard: monitor) { key, action in
            shortcuts[key] = action
            return { shortcuts[key] = nil }
        }
        defer { queue.close() }
        func write(_ text: String) throws {
            env.pasteboard.clearContents()
            try #require(env.pasteboard.setString(text, forType: .string))
            monitor.poll()
        }
        queue.collect()
        shortcuts[kVK_ANSI_C]?()
        try write("A")
        try await Task.sleep(for: .milliseconds(1100))
        try write("A")
        try write("B")
        queue.reverse()
        try write("B")
        #expect(queue.items.map(\.text) == ["B", "A"])
        shortcuts[kVK_ANSI_C]?()
        try write("B")
        try write("B")
        #expect(queue.items.map(\.text) == ["B", "A", "B"])
        queue.start()
        #expect(shortcuts[kVK_ANSI_C] == nil)
        #expect(shortcuts[kVK_ANSI_V] != nil)
        queue.close()
        #expect(shortcuts.isEmpty)
    }

    @Test func pausingAndClearingCollectionDoesNotPauseHistoryOrBackfill() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let monitor = env.controller.clipboard
        var listening = false
        let queue = ClipboardQueue(clipboard: monitor) { _, _ in
            listening = true
            return { listening = false }
        }
        defer { queue.close() }
        func write(_ text: String) throws {
            env.pasteboard.clearContents()
            try #require(env.pasteboard.setString(text, forType: .string))
        }
        queue.collect()
        try write("A")
        queue.pause()
        #expect(!listening && queue.phase == .collectionPaused)
        #expect(queue.items.map(\.text) == ["A"])
        try write("B")
        queue.collect()
        #expect(listening && queue.items.count == 1)
        #expect(env.store.records.contains { $0.body == "B" })
        try write("C")
        queue.clear()
        monitor.poll()
        #expect(queue.items.isEmpty && queue.phase == .collecting)
        #expect(env.pasteboard.string(forType: .string) == "C")
        #expect(env.store.records.count == 3)
        try write("D")
        monitor.poll()
        #expect(queue.items.map(\.text) == ["D"])
        queue.pause()
        queue.clear()
        #expect(queue.items.isEmpty && queue.phase == .collectionPaused && !listening)
    }

    @Test func manualPastePauseCancelsPendingAdvanceAndResumesAtCurrentItem() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        var listening = false
        let queue = ClipboardQueue(clipboard: env.controller.clipboard) { _, _ in
            listening = true
            return { listening = false }
        }
        defer { queue.close() }
        queue.append(["A", "B", "C"])
        queue.start()
        queue.skip()
        queue.setCompact(true)
        queue.pastePressed()
        queue.pause()
        queue.pastePressed()
        queue.clear()
        try await Task.sleep(for: .milliseconds(230))
        #expect(!listening && queue.phase == .interrupted && queue.index == 1)
        #expect(queue.items.count == 3 && queue.isCompact)
        #expect(env.pasteboard.string(forType: .string) == "B")
        queue.start()
        #expect(listening && queue.phase == .pasting && queue.index == 1)
        queue.pause()
        queue.undo()
        #expect(!listening && queue.phase == .interrupted && queue.index == 0)
        queue.start()
        #expect(env.pasteboard.string(forType: .string) == "A")
    }

    @Test func onlyPlainCommandShortcutsMatchWithoutAutoRepeat() {
        let v = Int64(kVK_ANSI_V)
        let c = Int64(kVK_ANSI_C)
        #expect(QueueKeyListener.matches(kVK_ANSI_C, key: c, flags: .maskCommand, repeated: false))
        #expect(!QueueKeyListener.matches(kVK_ANSI_C, key: v, flags: .maskCommand, repeated: false))
        #expect(!QueueKeyListener.matches(kVK_ANSI_C, key: c, flags: .maskCommand, repeated: true))
        #expect(QueueKeyListener.matches(kVK_ANSI_V, key: v, flags: .maskCommand, repeated: false))
        #expect(!QueueKeyListener.matches(kVK_ANSI_V, key: v, flags: .maskCommand, repeated: true))
        #expect(!QueueKeyListener.matches(kVK_ANSI_V, key: v, flags: [.maskCommand, .maskShift], repeated: false))
        #expect(!QueueKeyListener.matches(kVK_ANSI_V, key: v, flags: [], repeated: false))
        #expect(!QueueKeyListener.matches(kVK_ANSI_V, key: Int64(kVK_ANSI_C), flags: .maskCommand, repeated: false))
    }

    @Test func advancesPerPressAndRestoresLastItemAfterCompletion() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        var press: (@MainActor () -> Void)?
        let queue = ClipboardQueue(clipboard: env.controller.clipboard) { key, action in
            #expect(key == kVK_ANSI_V)
            press = action
            return { press = nil }
        }
        defer { queue.close() }
        queue.append(["A", "B", "C"])
        queue.start()
        press?()
        press?()
        #expect(env.pasteboard.string(forType: .string) == "A")
        try await Task.sleep(for: .milliseconds(240))
        #expect(env.pasteboard.string(forType: .string) == "C")
        queue.undo()
        #expect(env.pasteboard.string(forType: .string) == "B")
        queue.skip()
        queue.skip()
        #expect(queue.phase == .finished)
        #expect(press == nil)
        queue.undo()
        #expect(queue.index == 2 && queue.phase == .pasting)
        #expect(press != nil)
        env.controller.clipboard.poll()
        #expect(env.store.records.isEmpty)
    }

    @Test func barSwitchPreservesPendingPasteAndReturningKeepsOriginalOrder() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let queue = ClipboardQueue(clipboard: env.controller.clipboard) { _, _ in {} }
        defer { queue.close() }
        queue.append(["A", "B", "B"])
        queue.setCompact(true)
        #expect(!queue.isCompact)
        let ids = queue.items.map(\.id)
        queue.start()
        queue.pastePressed()
        let count = env.pasteboard.changeCount
        queue.setCompact(true)
        #expect(queue.isCompact && queue.index == 0)
        #expect(env.pasteboard.changeCount == count)
        try await Task.sleep(for: .milliseconds(240))
        #expect(queue.index == 1 && queue.isCompact)
        queue.setCompact(false)
        #expect(queue.index == 1 && queue.phase == .pasting)
        queue.setCompact(true)
        queue.undo()
        #expect(queue.index == 0 && queue.isCompact)
        for _ in 0..<3 { queue.skip() }
        #expect(queue.phase == .finished && queue.isCompact)
        queue.collect()
        #expect(!queue.isCompact && queue.phase == .collecting)
        #expect(queue.index == 0 && queue.items.map(\.id) == ids)
        queue.start()
        #expect(env.pasteboard.string(forType: .string) == "A")
    }

    @Test func identicalRewritesDoNotPauseOrReenterHistoryEvenDuringAdvance() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let monitor = env.controller.clipboard
        let queue = ClipboardQueue(clipboard: monitor) { _, _ in {} }
        defer { queue.close() }
        queue.append(["A", "B"])
        queue.start()
        func rewrite() throws {
            env.pasteboard.clearContents()
            try #require(env.pasteboard.setString("A", forType: .string))
        }
        try rewrite()
        monitor.poll()
        #expect(queue.phase == .pasting && queue.index == 0)
        #expect(env.store.records.isEmpty)
        queue.pastePressed()
        try rewrite()
        try await Task.sleep(for: .milliseconds(240))
        #expect(queue.phase == .pasting && queue.index == 1)
        #expect(env.pasteboard.string(forType: .string) == "B")
        monitor.poll()
        #expect(env.store.records.isEmpty)
    }

    @Test func newCopyAndCloseInvalidateDelayedWrites() async throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let queue = ClipboardQueue(clipboard: env.controller.clipboard) { _, _ in {} }
        queue.append(["A", "B"])
        queue.start()
        queue.pastePressed()
        env.pasteboard.clearContents()
        try #require(env.pasteboard.setString("external", forType: .string))
        try await Task.sleep(for: .milliseconds(240))
        #expect(queue.phase == .interrupted && queue.index == 0)
        #expect(env.pasteboard.string(forType: .string) == "external")
        queue.start()
        queue.pastePressed()
        queue.close()
        try await Task.sleep(for: .milliseconds(240))
        #expect(env.pasteboard.string(forType: .string) == "A")
    }

    @Test func pollingStopsPlaybackOnExternalCopyAndResumeRestoresCurrentItem() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let monitor = env.controller.clipboard
        let queue = ClipboardQueue(clipboard: monitor) { _, _ in {} }
        defer { queue.close() }
        queue.append(["A", "B"])
        queue.start()
        env.pasteboard.clearContents()
        try #require(env.pasteboard.setString("external", forType: .string))
        monitor.poll()
        #expect(queue.phase == .interrupted)
        #expect(env.pasteboard.string(forType: .string) == "external")
        queue.start()
        #expect(env.pasteboard.string(forType: .string) == "A")
        #expect(queue.phase == .pasting)
    }

    @Test func onlyTextSelectionsOfferBatchQueueing() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let rows = try env.seedNativeBaseline()
        let texts = rows.filter { $0.kind == .text }
        let menu = RecordMenu()
        let batch = LibraryBatch(texts, trash: false)
        #expect(texts.count >= 2)
        #expect(menu.makeMenu(for: batch).items.contains { ($0.representedObject as? String) == "enqueue" })
        #expect(!LibraryBatch(rows, trash: false).canQueue)
        #expect(!LibraryBatch(texts, trash: true).canQueue)
    }

    @Test func deniedMonitoringLeavesClipboardUntouched() throws {
        let env = try TestEnvironment()
        defer { env.cleanUp() }
        let queue = ClipboardQueue(clipboard: env.controller.clipboard) { _, _ in nil }
        let original = env.pasteboard.changeCount
        queue.append(["A"])
        queue.start()
        #expect(queue.message != nil && queue.phase == .collecting)
        #expect(env.pasteboard.changeCount == original)
    }
}
