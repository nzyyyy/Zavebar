import CoreGraphics
import Foundation

/// Feed upright frames serially. A rejected frame never replaces the last aligned viewport.
struct ScrollImageStitcher {
    enum Outcome: Equatable {
        case started
        case appended(Int)
        case unchanged
        case prepended(Int)
        case uncertain
        case sizeLimit
        case invalidFrame
    }

    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private static let format = CGImageAlphaInfo.premultipliedLast.rawValue
    private let pixelLimit: Int
    // The image grows at either end. Keep spare rows before the first pixel so
    // scrolling upward by a few pixels does not copy the entire long image each time.
    private var pixels = Data()
    private var firstRow = 0
    private var viewport: Frame?
    private var viewportTop = 0
    private(set) var height = 0

    init(pixelLimit: Int = 64_000_000) {
        self.pixelLimit = pixelLimit
    }

    mutating func append(_ image: CGImage) -> Outcome {
        let width = image.width
        guard width >= 16, image.height >= 64 else { return .invalidFrame }
        if let viewport, viewport.width != width || viewport.rows.count != image.height {
            return .invalidFrame
        }
        let maximumHeight = min(32_768, pixelLimit / width)
        guard width <= 32_768, image.height <= maximumHeight else { return .sizeLimit }
        guard let next = Frame(image) else { return .invalidFrame }
        guard let previous = viewport else {
            viewport = next
            pixels = next.pixels
            height = image.height
            return .started
        }
        if previous.rows == next.rows { return .unchanged }
        guard let (shift, seam) = previous.alignment(to: next) else { return .uncertain }
        let top = viewportTop + shift
        let above = max(0, -top)
        let below = max(0, top + image.height - height)
        guard height + above + below <= maximumHeight else { return .sizeLimit }
        viewport = next
        viewportTop = top + above
        // Even within the captured range, track the newest frame as the next anchor.
        guard above + below > 0 else { return .unchanged }

        let stride = width * 4
        if above > firstRow {
            let spare = min(maximumHeight - height, max(above, height / 2))
            var expanded = Data(count: spare * stride)
            expanded.append(pixels[(firstRow * stride)...])
            pixels = expanded
            firstRow = spare
        }
        if firstRow + height + below > maximumHeight {
            pixels = pixels.subdata(in: (firstRow * stride)..<pixels.count)
            firstRow = 0
        }
        firstRow -= above
        height += above + below
        // Replace the old fixed header or footer only up to the verified seam.
        let start = above > 0 ? 0 : seam
        let end = above > 0 ? seam : image.height
        let origin = (firstRow + viewportTop) * stride
        let destination = (origin + start * stride)..<min(pixels.count, origin + end * stride)
        pixels.replaceSubrange(destination, with: next.pixels[(start * stride)..<(end * stride)])
        return above > 0 ? .prepended(above) : .appended(below)
    }

    func preview() -> CGImage? {
        guard let frame = viewport else { return nil }
        let width = frame.width
        let scale = max(1, Double(width) / 440, Double(height) / 900)
        let w = max(1, Int(Double(width) / scale))
        let h = max(1, Int(Double(height) / scale))
        var bytes = Data(count: w * h * 4)
        bytes.withUnsafeMutableBytes { output in
            pixels.withUnsafeBytes { source in
                for y in 0..<h {
                    let start = (firstRow + y * height / h) * width
                    for x in 0..<w {
                        let offset = (start + x * width / w) * 4
                        let pixel = source.loadUnaligned(fromByteOffset: offset, as: UInt32.self)
                        output.storeBytes(of: pixel, toByteOffset: (y * w + x) * 4, as: UInt32.self)
                    }
                }
            }
        }
        return Self.image(bytes, width: w, height: h)
    }

    func mergedImage() -> CGImage? {
        guard let viewport else { return nil }
        let start = firstRow * viewport.width * 4
        return Self.image(pixels[start...], width: viewport.width, height: height)
    }

    private static func image(_ bytes: Data, width: Int, height: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: bytes as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: Self.colorSpace, bitmapInfo: CGBitmapInfo(rawValue: Self.format),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private struct Frame {
        let width: Int
        let pixels: Data
        let rows: [Int]

        init?(_ image: CGImage) {
            let stride = image.width * 4
            var bytes = Data(count: stride * image.height)
            let rendered = bytes.withUnsafeMutableBytes { buffer -> Bool in
                guard let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height,
                                              bitsPerComponent: 8, bytesPerRow: stride, space: colorSpace,
                                              bitmapInfo: format) else { return false }
                context.setBlendMode(.copy)
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            guard rendered else { return nil }
            width = image.width
            pixels = bytes
            // Ignore narrow borders and scrollbars for matching, keeping full-width output.
            let inset = min(24, image.width / 40) * 4
            rows = bytes.withUnsafeBytes { buffer in
                (0..<image.height).map { y in
                    var hash = Hasher()
                    let range = (y * stride + inset)..<((y + 1) * stride - inset)
                    hash.combine(bytes: UnsafeRawBufferPointer(rebasing: buffer[range]))
                    return hash.finalize()
                }
            }
        }

        // Blank lines and repeated patterns cannot establish displacement. Each distinct
        // row has at most one vote, so a periodic page cannot win by matching itself.
        private func uniqueRows() -> [Int: Int] {
            var positions: [Int: Int] = [:]
            for (y, row) in rows.enumerated() {
                positions[row] = positions[row] == nil ? y : -1
            }
            return positions
        }

        // Match upper to lower in both directions, then express the cut in the incoming frame.
        func alignment(to next: Frame) -> (shift: Int, seam: Int)? {
            if let shift = displacement(to: next) {
                let upper = shift > 0 ? self : next
                let lower = shift > 0 ? next : self
                if let cut = upper.seam(with: lower, shift: abs(shift)) {
                    return (shift, cut + max(0, -shift))
                }
            }
            return edgeAlignment(to: next)
        }

        private func displacement(to next: Frame) -> Int? {
            let positions = uniqueRows()
            // A scrolling widget inside an otherwise stationary page is not a page scroll.
            let distinct = positions.values.filter { $0 >= 0 }
            let stationary = distinct.count { rows[$0] == next.rows[$0] }
            guard stationary * 2 < distinct.count else { return nil }
            var votes: [Int: Int] = [:]
            for (row, y) in next.uniqueRows() where y >= 0 {
                guard let old = positions[row], old >= 0, old != y else { continue }
                // The same glyph row may recur in a different paragraph. Require its
                // surrounding scanlines to move together before counting the vote.
                guard old >= 8, y >= 8, old + 8 < rows.count, y + 8 < rows.count,
                      rows[(old - 8)...(old + 8)].elementsEqual(next.rows[(y - 8)...(y + 8)]) else { continue }
                votes[old - y, default: 0] += 1
            }
            guard let best = votes.max(by: { $0.value < $1.value }),
                  best.value >= 8, best.value * 4 >= votes.values.reduce(0, +) * 3,
                  rows.count - abs(best.key) >= rows.count / 4 else { return nil }
            return best.key
        }

        // Sample vertical contrast rather than absolute color. Each bit represents one
        // column. Opposite contrast directions never contribute to a match.
        private struct Edges {
            var light: UInt64 = 0
            var dark: UInt64 = 0
            var count: Int { (light | dark).nonzeroBitCount }
            func shared(_ other: Edges) -> Int {
                ((light & other.light) | (dark & other.dark)).nonzeroBitCount
            }
        }

        private func edges() -> [Edges] {
            pixels.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                var result = [Edges](repeating: Edges(), count: rows.count - 2)
                for y in result.indices {
                    var row = Edges()
                    for column in 0..<64 {
                        let x = (column * 2 + 5) * width / 136
                        let i = (y * width + x) * 4
                        let j = i + width * 8
                        let delta = Int(bytes[i]) + 2 * Int(bytes[i + 1]) + Int(bytes[i + 2])
                            - Int(bytes[j]) - 2 * Int(bytes[j + 1]) - Int(bytes[j + 2])
                        if delta > 80 { row.light |= 1 << column }
                        if delta < -80 { row.dark |= 1 << column }
                    }
                    result[y] = row
                }
                return result
            }
        }

        private func edgeAlignment(to next: Frame) -> (Int, Int)? {
            var a = edges(), b = next.edges()
            let limit = a.count * 3 / 4
            let step = max(1, a.count / 320)
            var candidates: [(shift: Int, score: Double, support: Int)] = []
            for shift in -limit...limit {
                var shared = 0, total = 0, supporting = 0
                for y in stride(from: max(0, -shift), to: min(b.count, a.count - shift), by: step) {
                    let first = a[y + shift], second = b[y]
                    let count = first.count + second.count
                    guard count > 0 else { continue }
                    let common = first.shared(second)
                    total += count
                    shared += common
                    if common > 0 && common * 3 >= count { supporting += 1 }
                }
                guard supporting >= 12, shared >= 32, shared * 4 >= total else { continue }
                candidates.append((shift, 2 * Double(shared) / Double(total), supporting))
            }
            // Competing offsets far apart indicate a repeated page. Nearby offsets can
            // share antialiased edges and represent the same physical displacement.
            guard let best = candidates.max(by: { $0.score < $1.score }), best.score >= 0.72,
                  !candidates.contains(where: { other in
                      guard abs(other.shift - best.shift) > 2, other.score > best.score - 0.10 else { return false }
                      // A short partial resemblance cannot outweigh twice as many perfectly
                      // matching rows. Equally perfect periodic offsets remain ambiguous.
                      return best.score < 1 || other.score >= 0.98 || best.support < 2 * other.support
                  }) else { return nil }
            let shift = abs(best.shift)
            guard shift > 0 else { return (0, 0) }
            if best.shift < 0 { swap(&a, &b) }

            // Place the cut between agreeing rows, away from fixed headers and footers.
            let overlap = a.count - shift
            let matches = (0..<overlap).filter { y in
                let first = a[y + shift], second = b[y]
                let shared = first.shared(second)
                return shared > 0 && shared * 3 >= first.count + second.count
            }
            guard let first = matches.first, let last = matches.last, last - first >= overlap / 5 else { return nil }
            let middle = (first + last) / 2
            for distance in 0...(last - middle) {
                for y in [middle - distance, middle + distance] where first...last ~= y {
                    let old = a[y + shift], new = b[y]
                    if old.count + new.count == 2 * old.shared(new) {
                        return (best.shift, y + 1 + max(0, -best.shift))
                    }
                }
            }
            return nil
        }

        private func seam(with next: Frame, shift: Int) -> Int? {
            let overlap = rows.count - shift
            var start = 0
            var best = 0..<0
            for y in 0..<overlap {
                if rows[y + shift] != next.rows[y] {
                    start = y + 1
                } else if y + 1 - start > best.count {
                    best = start..<(y + 1)
                }
            }
            guard best.count >= max(12, overlap / 4), Set(next.rows[best]).count >= 8 else { return nil }
            return best.lowerBound + best.count / 2
        }
    }
}
