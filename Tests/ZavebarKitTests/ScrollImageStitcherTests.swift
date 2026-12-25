import AppKit
import Foundation
import SwiftUI
import Testing
@testable import ZavebarKit

struct ScrollImageStitcherTests {
    // Synthetic document with blank line spacing, repeating margins and unique text-like strokes.
    private func frame(_ offset: Int, width: Int = 240, height: Int = 240, bars: Bool = false,
                       period: Int? = nil, movingBand: Range<Int>? = nil, tint: UInt32 = 0) throws -> CGImage {
        var pixels = [UInt32](repeating: .max, count: width * height)
        for y in 0..<height {
            let movement = movingBand?.contains(y) == false ? 0 : offset
            let row = (movement + y) % (period ?? Int.max)
            for x in 0..<width {
                if bars && (y < 34 || y >= height - 21) {
                    pixels[y * width + x] = y < 34 ? 0xff204080 : 0xff803010
                } else if row % 20 < 14, x > 12, x < width - 12 {
                    let value = (row * 1999 + x * 131) % 257
                    if value < 80 { pixels[y * width + x] = 0xff203040 }
                }
            }
        }
        if tint > 0 { pixels = pixels.map { $0 - tint } }
        let data = pixels.withUnsafeBytes { Data($0) }
        let provider = try #require(CGDataProvider(data: data as CFData))
        return try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                    bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func check(_ stitcher: ScrollImageStitcher, height: Int, bars: Bool = false) throws {
        let result = try #require(stitcher.mergedImage())
        let expected = try frame(0, height: height, bars: bars)
        #expect(result.height == height && result.width == expected.width)
        let actualBytes = try #require(result.dataProvider?.data) as Data
        let expectedBytes = try #require(expected.dataProvider?.data) as Data
        #expect(actualBytes.elementsEqual(expectedBytes))
    }

    @Test(arguments: [false, true])
    func variableScrollKeepsEveryPixelAndOnlyOnePairOfBars(bars: Bool) throws {
        var stitcher = ScrollImageStitcher()
        #expect(stitcher.mergedImage() == nil)
        #expect(try stitcher.append(frame(0, bars: bars)) == .started)
        var offset = 0
        for step in [1, 15, 87, 4, 120, 42, 1, 61, 98] {
            offset += step
            #expect(try stitcher.append(frame(offset, bars: bars)) == .appended(step))
        }
        try check(stitcher, height: 240 + offset, bars: bars)
    }

    @Test(arguments: [false, true])
    func scrollingUpPrependsRowsInReadingOrder(bars: Bool) throws {
        var stitcher = ScrollImageStitcher()
        var position = 445
        #expect(try stitcher.append(frame(position, bars: bars)) == .started)
        for step in [1, 15, 87, 4, 120, 42, 1, 61, 98, 16] {
            position -= step
            #expect(try stitcher.append(frame(position, bars: bars)) == .prepended(step))
        }
        try check(stitcher, height: 685, bars: bars)
    }

    @Test func reversingAcrossBothEndsExtendsOnlyUnseenRows() throws {
        var stitcher = ScrollImageStitcher(pixelLimit: 240 * 430)
        #expect(try stitcher.append(frame(60, bars: true)) == .started)
        #expect(try stitcher.append(frame(10, bars: true)) == .prepended(50))
        #expect(try stitcher.append(frame(35, bars: true)) == .unchanged)
        #expect(try stitcher.append(frame(100, bars: true)) == .appended(40))
        #expect(try stitcher.append(frame(0, bars: true)) == .prepended(10))
        #expect(try stitcher.append(frame(95, bars: true)) == .unchanged)
        #expect(try stitcher.append(frame(191, bars: true)) == .sizeLimit)
        #expect(try stitcher.append(frame(190, bars: true)) == .appended(90))
        try check(stitcher, height: 430, bars: true)
        let preview = try #require(stitcher.preview())
        #expect(preview.dataProvider?.data == stitcher.mergedImage()?.dataProvider?.data)
    }

    @Test func upwardColorChangesRefreshTheLivePreviewAndRespectTheLimit() throws {
        var stitcher = ScrollImageStitcher(pixelLimit: 240 * 300)
        #expect(try stitcher.append(frame(70)) == .started)
        #expect(try stitcher.append(frame(9, tint: 0x010101)) == .sizeLimit)
        #expect(try stitcher.append(frame(10, tint: 0x020202)) == .prepended(60))
        #expect(stitcher.preview()?.height == 300)
        #expect(stitcher.mergedImage()?.height == 300)
    }

    @Test func duplicateReverseAndSkippedFramesKeepTheLastGoodAnchor() throws {
        var stitcher = ScrollImageStitcher()
        #expect(try stitcher.append(frame(0)) == .started)
        #expect(try stitcher.append(frame(95)) == .appended(95))
        #expect(try stitcher.append(frame(95)) == .unchanged)
        #expect(try stitcher.append(frame(30)) == .unchanged)
        #expect(try stitcher.append(frame(320)) == .uncertain)
        #expect(try stitcher.append(frame(120, width: 242)) == .invalidFrame)
        try check(stitcher, height: 335)
        #expect(try stitcher.append(frame(160)) == .appended(65))
        try check(stitcher, height: 400)
    }

    @Test func slightColorChangesStillAllowScrollingInBothDirections() throws {
        var stitcher = ScrollImageStitcher()
        #expect(try stitcher.append(frame(0)) == .started)
        #expect(try stitcher.append(frame(38, tint: 0x020202)) == .appended(38))
        #expect(try stitcher.append(frame(25, tint: 0x010101)) == .unchanged)
        #expect(try stitcher.append(frame(102, tint: 0x030303)) == .appended(64))
        #expect(stitcher.height == 342)
    }

    @Test func changesInBrightnessCannotTurnRepeatedLinesIntoAScroll() throws {
        var stitcher = ScrollImageStitcher()
        #expect(try stitcher.append(frame(0, period: 40)) == .started)
        #expect(try stitcher.append(frame(13, period: 40, tint: 0x020202)) == .uncertain)
        #expect(stitcher.height == 240)
    }

    @Test func repeatedLinesDoNotInventMotion() throws {
        var stitcher = ScrollImageStitcher()
        #expect(try stitcher.append(frame(0, period: 40)) == .started)
        #expect(try stitcher.append(frame(13, period: 40)) == .uncertain)
        #expect(stitcher.height == 240)
    }

    @Test func aMovingBannerInsideAStationaryPageDoesNotExtendIt() throws {
        var stitcher = ScrollImageStitcher()
        #expect(try stitcher.append(frame(0)) == .started)
        #expect(try stitcher.append(frame(10, movingBand: 60..<150)) == .uncertain)
        try check(stitcher, height: 240)
    }

    @Test func pixelBudgetRejectsAnOversizedStepAndAllowsAnExactFit() throws {
        var stitcher = ScrollImageStitcher(pixelLimit: 240 * 300)
        #expect(try stitcher.append(frame(0)) == .started)
        #expect(try stitcher.append(frame(61)) == .sizeLimit)
        #expect(try stitcher.append(frame(60)) == .appended(60))
        try check(stitcher, height: 300)
    }

    @Test func previewKeepsCommittedRowsAndLatestContent() throws {
        var stitcher = ScrollImageStitcher()
        #expect(try stitcher.append(frame(0, bars: true)) == .started)
        #expect(try stitcher.append(frame(71, bars: true)) == .appended(71))
        #expect(try stitcher.append(frame(95, bars: true)) == .appended(24))
        try check(stitcher, height: 335, bars: true)
        let preview = try #require(stitcher.preview())
        let original = try #require(stitcher.mergedImage())
        #expect(preview.dataProvider?.data == original.dataProvider?.data)
    }

    @Test @MainActor func cancellingSaveResumesAtTheLastAcceptedFrame() async throws {
        var updates: [ScrollCaptureUpdate] = []
        let stream = ScrollCaptureStream { updates.append($0) } interrupted: { _ in Issue.record("Stream failed") }
        let images = try [0, 50, 115, 90].map { try frame($0) }
        stream.queue.async { stream.receive(images[0]); stream.receive(images[1]) }
        stream.setChoosingDestination(true)
        stream.queue.async { stream.receive(images[2]) }
        stream.setChoosingDestination(false)
        stream.queue.async { stream.receive(images[3]) }
        let data = try await withCheckedThrowingContinuation { continuation in
            stream.finish { continuation.resume(with: $0) }
        }
        #expect(updates.map { $0.height } == [240, 290, 330])
        let result = try MarkupDocument.decode(data)
        #expect(result.height == 330 && result.width == 240)
    }

    @Test @MainActor func controlsUseTheAvailableSideAndStayOnTheSelectedScreen() {
        let screen = CGRect(x: -1200, y: 100, width: 1200, height: 800)
        let left = CGRect(x: -1190, y: 120, width: 700, height: 300)
        let right = CGRect(x: -710, y: 120, width: 700, height: 300)
        for area in [left, right, screen] {
            let panel = ScrollCaptureSession.controlsFrame(near: area, visible: screen)
            #expect(screen.contains(panel))
            if area != screen { #expect(!area.intersects(panel)) }
        }
    }

    @Test @MainActor func scrollingShortcutRequiresASelectionAndLeavesModifiedKeysAlone() throws {
        let area = CGRect(x: 0, y: 0, width: 300, height: 160)
        let selection = CaptureSelection(displayID: CGMainDisplayID(), frame: area,
                                         snapshot: try CaptureTestSupport.image(width: 300, height: 160), windowRects: [])
        var calls = 0
        selection.onCommand = { if $0 == .scroll { calls += 1 } }
        func key(_ flags: NSEvent.ModifierFlags) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                         windowNumber: 0, context: nil, characters: "l", charactersIgnoringModifiers: "l",
                                         isARepeat: false, keyCode: 37))
        }
        _ = try selection.key(key([]))
        selection.select(area)
        _ = try selection.key(key(.command))
        #expect(calls == 0)
        #expect(try selection.key(key([])))
        #expect(calls == 1)
    }

    @Test @MainActor func previewRendersInBothAppearancesAndCopyUsesTheSessionPasteboard() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }
        let session = ScrollCaptureSession(theme: .light, clipboard: environment.controller.clipboard,
                                           pixels: CGSize(width: 240, height: 240))
        defer { session.close() }
        let receiver = session.receiver
        let images = try [60, 0].map { try frame($0) }
        receiver.queue.async { receiver.receive(images[0]); receiver.receive(images[1]) }
        for _ in 0..<100 where session.state?.height != 300 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(session.state?.height == 300)
        #expect(session.state?.preview?.height == 300)
        for theme in [WorkspaceTheme.light, .dark] {
            let controls = ScrollCaptureControls(session: session)
                .environment(\.workspaceTheme, theme)
                .environment(\.colorScheme, theme == .dark ? .dark : .light)
                .frame(width: 252, height: 440)
            let output = try #require(ImageRenderer(content: controls).cgImage)
            #expect(output.width == 252 && output.height == 440)
        }
        session.copy()
        for _ in 0..<100 where session.exporting { try await Task.sleep(for: .milliseconds(10)) }
        let copied = try #require(environment.pasteboard.data(forType: .png))
        #expect(try MarkupDocument.decode(copied).height == 300)
        #expect(!session.canExport)
    }

    @Test @MainActor func failedSavePreservesTheCaptureForRetry() async throws {
        let environment = try TestEnvironment()
        defer { environment.cleanUp() }
        let session = ScrollCaptureSession(theme: .light, clipboard: environment.controller.clipboard,
                                           pixels: CGSize(width: 240, height: 240))
        defer { session.close() }
        #expect(!session.canExport)
        let receiver = session.receiver
        let image = try frame(0)
        receiver.queue.async { receiver.receive(image) }
        for _ in 0..<100 where !session.canExport { try await Task.sleep(for: .milliseconds(10)) }
        try #require(session.canExport)
        session.save(to: environment.root.appendingPathComponent("missing/image.png"))
        for _ in 0..<100 where session.exporting { try await Task.sleep(for: .milliseconds(10)) }
        #expect(session.error != nil && session.canExport)
        let url = environment.root.appendingPathComponent("capture.png")
        session.save(to: url)
        #expect(try MarkupDocument.decode(Data(contentsOf: url)).height == 240)
        #expect(!session.canExport)
    }
}
