import AppKit

enum NoteFile: Codable, Equatable {
    case copy(name: String, storedName: String, bytes: Int)
    case reference(FileReference)

    var name: String {
        switch self {
        case .copy(let name, _, _): name
        case .reference(let ref): ref.name
        }
    }

    var storedName: String? {
        if case .copy(_, let name, _) = self { name } else { nil }
    }

    var size: Int {
        if case .copy(_, _, let bytes) = self { bytes } else { 0 }
    }

    static func validExtension(_ suffix: String) -> Bool {
        (1...24).contains(suffix.count) && suffix.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    static func validName(_ name: String) -> Bool {
        let parts = name.components(separatedBy: ".")
        return parts.count == 3 && UUID(uuidString: parts[0]) != nil && parts[1] == "zf" && validExtension(parts[2])
    }

    var isValid: Bool {
        switch self {
        case .copy(_, let name, let bytes):
            Self.validName(name) && (0...HistoryLimits.maximumItemBytes).contains(bytes)
        case .reference(let ref):
            ref.path.hasPrefix("/") && !ref.path.contains("\0") && !ref.bookmark.isEmpty
        }
    }
}

@MainActor
final class NoteFileAttachment: NSTextAttachment {
    nonisolated let file: NoteFile

    init(_ file: NoteFile, width: CGFloat) {
        self.file = file
        super.init(data: nil, ofType: nil)
        render(width: width)
    }

    required init?(coder: NSCoder) { nil }

    var attributedTag: NSAttributedString {
        let tag = NSMutableAttributedString(attachment: self)
        tag.addAttribute(.toolTip, value: file.name, range: NSRange(location: 0, length: 1))
        return tag
    }

    func render(width: CGFloat) {
        let folder = if case .reference(let ref) = file { ref.isDirectory } else { false }
        let tag = Self.tagImage(name: file.name, folder: folder, reference: file.storedName == nil, width: width)
        guard tag.size != bounds.size else { return }
        // The bottom four points sit below the baseline, like a 14 pt body font's descender.
        bounds = NSRect(origin: NSPoint(x: 0, y: -4), size: tag.size)
        image = tag
    }

    private static func tagImage(name: String, folder: Bool, reference: Bool, width: CGFloat) -> NSImage {
        let font = NSFont.systemFont(ofSize: 12, weight: .medium)
        let title = name.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ") as NSString
        let trailing: CGFloat = reference ? 18 : 6
        let naturalWidth = ceil(title.size(withAttributes: [.font: font]).width) + 22 + trailing
        let size = NSSize(width: max(1, min(width.rounded(.down), naturalWidth, 210)), height: 18)
        let icon = NSWorkspace.shared.icon(for: folder ? .folder : .init(filenameExtension: title.pathExtension) ?? .data)
        return NSImage(size: size, flipped: false) { rect in
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 0), xRadius: 5, yRadius: 5)
            NSColor.labelColor.withAlphaComponent(0.09).setFill()
            shape.fill()
            icon.draw(in: NSRect(x: 5, y: 2, width: 14, height: 14))
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingMiddle
            title.draw(in: NSRect(x: 22, y: 1, width: max(0, rect.width - 22 - trailing), height: 16),
                       withAttributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph])
            if reference {
                ("↗" as NSString).draw(at: NSPoint(x: rect.width - 15, y: 2),
                                       withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium),
                                                        .foregroundColor: NSColor.secondaryLabelColor])
            }
            return true
        }
    }
}

struct NoteStyle: Codable, Equatable {
    enum Color: String, Codable, CaseIterable {
        case red, orange, green, blue, purple, yellow

        var value: NSColor {
            switch self {
            case .red: .systemRed
            case .orange: .systemOrange
            case .green: .systemGreen
            case .blue: .systemBlue
            case .purple: .systemPurple
            case .yellow: .systemYellow
            }
        }

        var title: String {
            switch self {
            case .red: uiText("红色", "Red")
            case .orange: uiText("橙色", "Orange")
            case .green: uiText("绿色", "Green")
            case .blue: uiText("蓝色", "Blue")
            case .purple: uiText("紫色", "Purple")
            case .yellow: uiText("黄色", "Yellow")
            }
        }
    }

    var size = 14
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    var ink: Color?
    var highlight: Color?
    var link: String?
    var alignment = NSTextAlignment.natural.rawValue

    init() {}

    static func webURL(_ string: String) -> URL? {
        guard let url = URL(string: string), ["https", "http"].contains(url.scheme?.lowercased()),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    @MainActor init(_ attributes: [NSAttributedString.Key: Any]) {
        if let font = attributes[.font] as? NSFont {
            let traits = NSFontManager.shared.traits(of: font)
            bold = traits.contains(.boldFontMask)
            italic = traits.contains(.italicFontMask) || (attributes[.obliqueness] as? NSNumber)?.doubleValue ?? 0 > 0
            size = font.pointSize >= 22 ? 22 : font.pointSize >= 17 ? 17 : 14
        }
        underline = (attributes[.underlineStyle] as? NSNumber)?.intValue ?? 0 != 0
        strike = (attributes[.strikethroughStyle] as? NSNumber)?.intValue ?? 0 != 0
        if let color = attributes[.foregroundColor] as? NSColor {
            ink = Color.allCases.first { $0.value == color }
        }
        if let color = attributes[.backgroundColor] as? NSColor {
            highlight = Color.allCases.first { $0.value.withAlphaComponent(0.28) == color || $0.value == color }
        }
        if let paragraph = attributes[.paragraphStyle] as? NSParagraphStyle { alignment = paragraph.alignment.rawValue }
        let address = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
        link = address.flatMap(Self.webURL)?.absoluteString
    }

    @MainActor var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 6
        paragraph.alignment = NSTextAlignment(rawValue: alignment) ?? .natural
        let font = NSFont.systemFont(ofSize: CGFloat([14, 17, 22].contains(size) ? size : 14), weight: bold ? .bold : .regular)
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
        if italic { attrs[.obliqueness] = 0.18 }
        if underline { attrs[.underlineStyle] = 1 }
        if strike { attrs[.strikethroughStyle] = 1 }
        attrs[.foregroundColor] = ink?.value ?? NSColor.textColor
        if let highlight { attrs[.backgroundColor] = highlight.value.withAlphaComponent(0.28) }
        if let url = link.flatMap(Self.webURL) { attrs[.link] = url }
        return attrs
    }
}
