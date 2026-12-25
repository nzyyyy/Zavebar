import Foundation
import ScreenCaptureKit
import VideoToolbox

struct ScrollCaptureUpdate: Sendable {
    let outcome: ScrollImageStitcher.Outcome
    let height: Int
    let preview: CGImage?
}

// ScreenCaptureKit callbacks and all mutations of the stitcher run on the same serial queue.
final class ScrollCaptureStream: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "Zavebar.ScrollCapture", qos: .userInitiated)
    private var stitcher = ScrollImageStitcher()
    private var cachedPreview: CGImage?
    private var choosingDestination = false
    private var finished = false
    private let update: @MainActor @Sendable (ScrollCaptureUpdate) -> Void
    private let interrupted: @MainActor @Sendable (Error) -> Void

    init(update: @escaping @MainActor @Sendable (ScrollCaptureUpdate) -> Void,
         interrupted: @escaping @MainActor @Sendable (Error) -> Void) {
        self.update = update
        self.interrupted = interrupted
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { self.interrupted(error) }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !choosingDestination, !finished, type == .screen,
              let info = (CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              info[.status] as? Int == SCFrameStatus.complete.rawValue,
              let buffer = sample.imageBuffer else { return }
        var image: CGImage?
        guard VTCreateCGImageFromCVPixelBuffer(buffer, options: nil, imageOut: &image) == noErr, let image else {
            finished = true
            DispatchQueue.main.async { self.interrupted(LibraryError.invalidImage) }
            return
        }
        receive(image)
    }

    func receive(_ image: CGImage) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !choosingDestination, !finished else { return }
        let outcome = stitcher.append(image)
        switch outcome {
        case .appended, .prepended: cachedPreview = nil
        default: break
        }
        if outcome == .sizeLimit || outcome == .invalidFrame { finished = true }
        if cachedPreview == nil { cachedPreview = stitcher.preview() }
        let state = ScrollCaptureUpdate(outcome: outcome, height: stitcher.height, preview: cachedPreview)
        DispatchQueue.main.async { self.update(state) }
    }

    // Keep the save sheet out of the captured region. Cancelling it resumes the same capture.
    func setChoosingDestination(_ choosing: Bool) {
        queue.async { self.choosingDestination = choosing }
    }

    func finish(_ completion: @escaping @MainActor @Sendable (Result<Data, Error>) -> Void) {
        queue.async {
            self.finished = true
            let result = Result<Data, Error> {
                guard let image = self.stitcher.mergedImage() else { throw LibraryError.invalidImage }
                return try MarkupDocument.png(image)
            }
            if case .success = result { self.stitcher = ScrollImageStitcher() }
            DispatchQueue.main.async { completion(result) }
        }
    }
}
