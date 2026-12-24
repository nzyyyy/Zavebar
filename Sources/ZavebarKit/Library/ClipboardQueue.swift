import AppKit
import Carbon
import SwiftUI

@MainActor @Observable
final class ClipboardQueue {
    struct Item: Identifiable {
        let id = UUID()
        let text: String
    }

    enum Phase { case collecting, collectionPaused, pasting, interrupted, finished }
    var isCollectingView: Bool { phase == .collecting || phase == .collectionPaused }
    let clipboard: ClipboardMonitor
    private(set) var items: [Item] = []
    private(set) var index = 0
    private(set) var phase = Phase.collecting
    private(set) var message: String?
    var isCompact = false
    @ObservationIgnored let preview = QueueTextPreview()
    @ObservationIgnored var panel: NSPanel?
    @ObservationIgnored private var writtenCount = 0
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var stopListening: (() -> Void)?
    @ObservationIgnored private var lastCopyID: UUID?
    @ObservationIgnored private var copyPressedAt: ContinuousClock.Instant?
    private let listen: @MainActor (Int, @escaping @MainActor () -> Void) -> (() -> Void)?

    init(clipboard: ClipboardMonitor,
         listen: @escaping @MainActor (Int, @escaping @MainActor () -> Void) -> (() -> Void)? = QueueKeyListener.start) {
        self.clipboard = clipboard
        self.listen = listen
    }

    isolated deinit { stopListening?() }

    func collect() {
        setCompact(false)
        index = 0
        stopPlayback()
        phase = .collecting
        message = nil
        // Flush any pending change to normal history before resuming the queue.
        clipboard.collectText = nil
        clipboard.poll()
        lastCopyID = nil
        copyPressedAt = nil
        stopListening = listen(kVK_ANSI_C) { [weak self] in
            self?.copyPressedAt = .now
        }
        clipboard.collectText = { [weak self] text in self?.capture(text) }
    }

    func pause() {
        switch phase {
        case .collecting:
            clipboard.poll()
            clipboard.collectText = nil
            phase = .collectionPaused
        case .pasting:
            phase = .interrupted
        default: return
        }
        stopPlayback()
        message = nil
    }

    func clear() {
        guard isCollectingView else { return }
        clipboard.poll()
        items.removeAll()
        lastCopyID = nil
        copyPressedAt = nil
        message = nil
        preview.hide()
    }

    private func capture(_ text: String) {
        // Consume each copy shortcut once. Rewrites without a new shortcut
        // cannot duplicate the preceding capture, even after a delay or click.
        let explicitCopy = copyPressedAt.map { ContinuousClock.now - $0 < .seconds(1) } ?? false
        copyPressedAt = nil
        if !explicitCopy, let id = lastCopyID, let last = items.first(where: { $0.id == id }),
           last.text == text { return }
        let item = Item(text: text)
        items.append(item)
        lastCopyID = item.id
    }

    func append(_ texts: [String]) {
        items.append(contentsOf: texts.map(Item.init(text:)))
        if phase == .finished, index < items.count { phase = .interrupted }
    }

    func remove(_ id: UUID) {
        guard isCollectingView else { return }
        items.removeAll { $0.id == id }
        index = min(index, items.count)
    }

    func move(_ offsets: IndexSet, to destination: Int) {
        guard isCollectingView else { return }
        items.move(fromOffsets: offsets, toOffset: destination)
    }

    func reverse() {
        guard isCollectingView else { return }
        items.reverse()
    }

    func start() {
        if phase == .collecting { clipboard.poll() }
        prepare(index)
    }

    func undo() {
        generation += 1
        if phase == .interrupted {
            index = max(0, index - 1)
        } else {
            prepare(index - 1)
        }
    }

    func skip() {
        generation += 1
        advance()
    }

    private func advance() {
        guard phase == .pasting else { return }
        if index + 1 == items.count {
            stopPlayback()
            index = items.count
            phase = .finished
            message = nil
        } else {
            prepare(index + 1)
        }
    }

    private func prepare(_ next: Int) {
        guard items.indices.contains(next) else { return }
        if phase != .pasting {
            guard let stopPaste = listen(kVK_ANSI_V, { [weak self] in self?.pastePressed() }) else {
                message = uiText("请在系统设置中允许输入监控，重新打开应用后再试。", "Allow Input Monitoring in System Settings, then reopen the app.")
                return
            }
            stopListening?()
            stopListening = stopPaste
        }
        do {
            try clipboard.copyTextWithoutHistory(items[next].text)
            clipboard.collectText = nil
            writtenCount = clipboard.changeCount
            clipboard.checkQueueClipboard = { [weak self] in self?.checkClipboard() }
            index = next
            phase = .pasting
            message = nil
        } catch {
            stopPlayback()
            phase = .interrupted
            clipboard.collectText = nil
            message = error.localizedDescription
        }
    }

    func pastePressed() {
        guard phase == .pasting else { return }
        // Let the receiving application read the old value before replacing it.
        Task { [weak self, generation] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard let self, generation == self.generation, phase == .pasting else { return }
            checkClipboard()
            advance()
        }
    }

    private func checkClipboard() {
        guard phase == .pasting, clipboard.changeCount != writtenCount else { return }
        if let count = clipboard.unchangedQueueTextCount(items[index].text) {
            writtenCount = count
            return
        }
        stopPlayback()
        phase = .interrupted
        message = uiText("剪贴板已更改，顺序粘贴已暂停。", "Clipboard changed. Pasting paused.")
    }

    private func stopPlayback() {
        clipboard.checkQueueClipboard = nil
        generation += 1
        stopListening?()
        stopListening = nil
    }

    func close() {
        stopPlayback()
        clipboard.collectText = nil
        preview.hide()
        panel?.orderOut(nil)
        panel = nil
        isCompact = false
        items.removeAll()
        index = 0
        phase = .collecting
        message = nil
    }
}

@MainActor
enum QueueKeyListener {
    private nonisolated static func receive(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent,
                                            _ context: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
        if type == .keyDown, let context {
            let handler = Unmanaged<Handler>.fromOpaque(context).takeUnretainedValue()
            if matches(handler.key, key: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags,
                       repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0) {
                MainActor.assumeIsolated { handler.action() }
            }
        }
        return Unmanaged.passUnretained(event)
    }

    nonisolated static func matches(_ expected: Int, key: Int64, flags: CGEventFlags, repeated: Bool) -> Bool {
        !repeated && key == expected && flags.intersection([.maskCommand, .maskControl, .maskShift, .maskAlternate]) == .maskCommand
    }

    private final class Handler: Sendable {
        let key: Int
        let action: @MainActor () -> Void
        init(_ key: Int, _ action: @escaping @MainActor () -> Void) {
            self.key = key
            self.action = action
        }
    }

    static func start(_ key: Int, _ action: @escaping @MainActor () -> Void) -> (() -> Void)? {
        guard CGPreflightListenEventAccess() || (key == kVK_ANSI_V && CGRequestListenEventAccess()) else { return nil }
        let handler = Handler(key, action)
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
            options: .listenOnly, eventsOfInterest: 1 << CGEventType.keyDown.rawValue,
            callback: { QueueKeyListener.receive($0, $1, $2, $3) }, userInfo: Unmanaged.passUnretained(handler).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return nil }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return { [handler] in
            withExtendedLifetime(handler) { CFMachPortInvalidate(tap) }
        }
    }
}
