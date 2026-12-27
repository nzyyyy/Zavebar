import SwiftUI

/// 24-unit artwork from the Fold reference, shared by AppKit and SwiftUI.
struct FoldIcon: View {
    private let name: String
    private let size: CGFloat
    private static var cache: [String: NSImage] = [:]

    init(_ name: String, size: CGFloat = 18) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image(nsImage: Self.image(name))
            .renderingMode(.template).resizable().scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    static func image(_ name: String) -> NSImage {
        if let image = cache[name] { return image }
        guard !path(name).isEmpty else {
            return NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
        }
        let paint: String
        switch name {
        case "record.circle", "checkmark.square.fill", "xmark.circle.fill", "spotlight.fill":
            paint = #"fill="black" fill-rule="evenodd""#
        case "shape.shade.fill":
            paint = #"fill="black" fill-rule="evenodd" stroke="black""#
        case "checkmark", "checkmark.circle", "square", "arrow.right", "shape.shade",
             "underline", "strikethrough", "link",
             "queue.reverse", "queue.skip", "queue.next",
             "chevron.left", "chevron.right", "chevron.up", "chevron.down",
             "arrow.up", "arrow.down", "arrow.uturn.backward", "arrow.uturn.forward", "arrow.clockwise",
             "arrow.up.right", "arrow.up.forward.app", "arrow.up.left.and.arrow.down.right",
             "tray.and.arrow.down", "arrow.down.to.line", "square.and.arrow.down", "square.and.arrow.up":
            paint = #"fill="none" stroke="black""#
        default:
            let fill = name.hasSuffix(".fill") ? "0.85" : "0.1"
            paint = #"fill="black" fill-opacity="\#(fill)" stroke="black""#
        }
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
        <path d="\(path(name))" \(paint)
        stroke-width="1.85" stroke-linecap="round" stroke-linejoin="round"/></svg>
        """
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage()
        image.isTemplate = true
        cache[name] = image
        return image
    }

    static func image(_ name: String, size: CGFloat) -> NSImage? {
        let result = image(name).copy() as? NSImage
        result?.size = NSSize(width: size, height: size)
        return result
    }

    static func path(_ name: String) -> String {
        switch name {
        case "square.stack.3d.up": "M3 5h7v6H3z M14 5h7v6h-7z M3 15h7v5H3z M14 15h7v5h-7z"
        case "star", "star.fill": "M12 2l3.1 6.3 6.9 1-5 4.9 1.2 6.8-6.2-3.2L5.8 21 7 14.2 2 9.3l6.9-1z"
        case "doc.text": "M4 7V4h16v3M12 4v16m-4 0h8"
        case "photo.badge.plus": "M12 5H3v15h18v-8M3 16l5-5 5 5 3-3 5 5M18 2v7m-3.5-3.5h7"
        case "doc.badge.plus": "M19 11V7l-5-5H5v20h7M14 2v6h5M18 14v8m-4-4h8"
        case "photo": "M3 4h18v16H3zM3 16l5-5 5 5 3-3 5 5M15 8h1v1h-1z"
        case "folder": "M5 2h9l5 5v15H5zM14 2v6h5M9 13h6m-6 4h4"
        case "note.badge.plus": "M12 3H4v18h10l6-6v-3M14 21v-6h6M18 2v7m-3.5-3.5h7M8 9h3m-3 4h3"
        case "note.text": "M4 3h16v12l-6 6H4zM14 21v-6h6M8 8h8m-8 4h5"
        case "trash.slash": "M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15M10 11l4 5m0-5-4 5"
        case "trash": "M3 6h18M9 6V3h6v3M6 6l1 15h10l1-15M10 10v7m4-7v7"
        case "gear", "gearshape": "M10.3 2h3.4l.6 2.5 1.5.6 2.2-1.3 2.2 2.2-1.3 2.2.6 1.5 2.5.6v3.4l-2.5.6-.6 1.5 1.3 2.2-2.2 2.2-2.2-1.3-1.5.6-.6 2.5h-3.4l-.6-2.5-1.5-.6L6 20.2 3.8 18l1.3-2.2-.6-1.5-2.5-.6v-3.4l2.5-.6.6-1.5L3.8 6 6 3.8l2.2 1.3 1.5-.6zM15.3 12a3.3 3.3 0 1 1-6.6 0 3.3 3.3 0 1 1 6.6 0"
        case "slider.horizontal.3": "M3 7h5m4 0h9M3 17h9m4 0h5M8 4h4v6H8zM12 14h4v6h-4z"
        case "sidebar.left", "rectangle.split.2x1": "M2 4h20v16H2zM9 4v16M5 8h1m-1 4h1"
        case "magnifyingglass": "M18 10a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0M16 16l5 5"
        case "plus": "M12 4v16M4 12h16"
        case "folder.badge.plus": "M3 6a2 2 0 0 1 2-2h5l3 3h6a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2ZM9 13h6m-3-3v6"
        case "doc.on.doc", "document.on.document": "M8 8h12v13H8zM4 16V3h11"
        case "desktop.pin": "M8 5H2v13h20v-4M12 18v3m-4 0h8M11 3h11v8H11z"
        case "pin", "pin.fill": "M10 3h10v10l-3-1-5 5 1 4L3 11l4 1 5-5zM8 16l-5 5"
        case "eye": "M2 12Q12 -3 22 12Q12 27 2 12zM15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0"
        case "rectangle.split.3x1": "M2 4h20v16H2zM8 4v16M11 9h8m-8 5h6"
        case "macwindow": "M10 5H2v13h20v-4M12 18v3m-4 0h8M13 2h9v7l-3 3h-6zM19 12V9h3"
        case "window.undock": "M3 3v18M12 5h9v14h-9M7 12h10m-4-4 4 4-4 4"
        case "bolt", "list.bullet.rectangle": "M13 2L4 14h7l-1 8 10-13h-8z"
        case "queue.reverse": "M7 20V4l-4 4m4-4 4 4M17 4v16l4-4m-4 4-4-4"
        case "queue.skip": "M4 12h12M10 6l6 6-6 6M20 5v14"
        case "queue.next": "M4 12h15M13 6l6 6-6 6"
        case "chevron.left": "M15 5l-7 7 7 7"
        case "arrow.uturn.backward": "M21 18v-4q0-6-6-6H3m6-5-6 5 6 5"
        case "arrow.up.left.and.arrow.down.right": "M4 11V4h7M4 4l6 6m4 4 6 6M13 20h7v-7"
        case "viewfinder": "M3 8V3h5m8 0h5v5m0 8v5h-5m-8 0H3v-5M16 12a4 4 0 1 1-8 0 4 4 0 1 1 8 0"
        case "crop": "M6 2v16h16M2 6h16v16M13 11l8-8"
        case "text.viewfinder": "M3 8V3h5m8 0h5v5m0 8v5h-5m-8 0H3v-5M7 9h10m-10 4h10m-10 4h6"
        case "record.circle": "M23 12a11 11 0 1 1-22 0 11 11 0 1 1 22 0M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0M17 12a5 5 0 1 1-10 0 5 5 0 1 1 10 0"
        case "video": "M3 5h13v14H3zM16 10l5-3v10l-5-3"
        case "play.fill": "M6 3l14 9-14 9z"
        case "pause.fill": "M7 4v16M17 4v16"
        case "stop.fill": "M5 5h14v14H5z"
        case "character.bubble": "M2 6h12M8 3v3m3 0Q10 15 3 17M5 9l6 6m1 6 5-13 5 13m-8-4h6"
        case "line.3.horizontal": "M3 5h18M3 12h12M3 19h18"
        case "grip.vertical": "M7 4h1v1H7zM16 4h1v1h-1zM7 11h1v1H7zM16 11h1v1h-1zM7 18h1v1H7zM16 18h1v1h-1z"
        case "tray.and.arrow.down", "arrow.down.to.line", "square.and.arrow.down": "M12 2v13m-5-5 5 5 5-5M3 14v7h18v-7"
        case "square.and.pencil", "pencil": "M3 21l1-6L17 2l5 5L9 20zM14 5l5 5"
        case "checkmark": "M5 12l5 5L19 6"
        case "checkmark.circle": "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M7 12l3.5 3.5L17 8.5"
        case "arrow.up.right", "arrow.up.forward.app": "M4 20L20 4H7m13 0v13"
        case "xmark.circle.fill": "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0M7 9l2-2 3 3 3-3 2 2-3 3 3 3-2 2-3-3-3 3-2-2 3-3z"
        case "xmark": "M5 5l14 14M5 19L19 5"
        case "arrow.up": "M12 20V4m-7 7 7-7 7 7"
        case "arrow.down": "M12 4v16m-7-7 7 7 7-7"
        case "chevron.down": "M5 9l7 7 7-7"
        case "chevron.right": "M9 5l7 7-7 7"
        case "chevron.up": "M5 15l7-7 7 7"
        case "timer": "M20 14a8 8 0 1 1-16 0 8 8 0 1 1 16 0M9 2h6m-3 0v4m6 2 2-2m-8 8 3-4"
        case "clock": "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M12 6v6l4 2"
        case "plus.magnifyingglass": "M18 10a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0M16 16l5 5M6 10h9m-4.5-4.5v9"
        case "minus.magnifyingglass": "M18 10a7.5 7.5 0 1 1-15 0 7.5 7.5 0 0 1 15 0M16 16l5 5M6 10h9"
        case "arrow.clockwise": "M19 16a8 8 0 1 1 0-8l2 2M21 4v6h-6"
        case "tray": "M3 13l3-9h12l3 9v7H3zM3 13h5l2 3h4l2-3h5"
        case "clipboard": "M8 5H5v16h14V5h-3M8 3h8v4H8zM9 12h6M9 16h4"
        case "mic": "M9 5a3 3 0 0 1 6 0v6a3 3 0 0 1-6 0zM5 10v1a7 7 0 0 0 14 0v-1M12 18v4M8 22h8"
        case "lock": "M5 10h14v11H5zM8 10V7a4 4 0 0 1 8 0v3M12 14v3"
        case "shield": "M12 2l9 4-1 9-8 7-8-7-1-9z"
        case "square": "M7 3h10q4 0 4 4v10q0 4-4 4H7q-4 0-4-4V7q0-4 4-4z"
        case "checkmark.square.fill": "M7 2h10q5 0 5 5v10q0 5-5 5H7q-5 0-5-5V7q0-5 5-5z M5 12l2-2 4 4 6-8 2 2-8 10z"
        case "sparkles": "M11 3l2 7 7 2-7 2-2 7-2-7-7-2 7-2zM19 2v5m-2-2h5"
        case "paintpalette": "M12 2a10 10 0 1 0 0 20v-6h6q4 0 4-5a10 10 0 0 0-10-9M7 9h1m4-3h1m3 4h1"
        case "rectangle": "M2 5h20v14H2z"
        case "rectangle.roundedtop": "M3 20V9q0-5 5-5h8q5 0 5 5v11z"
        case "circle": "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0"
        case "highlighter": "M5 16L15 3l6 5-10 12zM3 21l3-4 3 3zM11 9l5 4"
        case "textformat": "M2 6V4h13v2M8 4v16m-3 0h6M13 13v-2h9v2M17 11v9"
        case "1.circle": "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M10 10l3-2v8m-3 0h6"
        case "square.grid.3x3.fill": "M3 3h6v6H3zM15 3h6v6h-6zM9 9h6v6H9zM3 15h6v6H3zM15 15h6v6h-6z"
        case "auto.mosaic.fill": "M3 8V3h5m8 0h5v5m0 8v5h-5m-8 0H3v-5M7 7h3v3H7zM14 7h3v3h-3zM10.5 10.5h3v3h-3zM7 14h3v3H7zM14 14h3v3h-3z"
        case "point.3.connected.trianglepath.dotted": "M3 18l6-12 6 10 6-11M2 17h2v2H2zM20 4h2v2h-2z"
        case "eraser": "M3 14L14 3l7 7-10 11H9zM8 9l7 7M11 21h10"
        case "spotlight.fill": "M2 4h20v16H2zM17 12a5 5 0 1 0-10 0 5 5 0 1 0 10 0"
        case "watermark": "M2 4h20v16H2zM7 13l7-6m-3.5 3 5 6m-2 1.5 4-3"
        case "square.on.square": "M3 3h14v13H3zM8 19v2h13V8h-1"
        case "shape.shade", "shape.shade.fill": "M3 3h18v18H3zM3 21L21 3H3z"
        case "stack": "M2 8l10-5 10 5-10 5zM2 12l10 5 10-5M2 16l10 5 10-5"
        case "arrow.right": "M3 12h18m-7-7 7 7-7 7"
        case "ellipsis": "M4 11h1v1H4zM11 11h1v1h-1zM18 11h1v1h-1z"
        case "bold": "M6 4h8a4 4 0 0 1 0 8H6zM6 12h9a4 4 0 0 1 0 8H6z"
        case "underline": "M5 3v8a7 7 0 0 0 14 0V3M4 21h16"
        case "strikethrough": "M18 6c-2-4-12-4-12 1 0 2 2 3 4 4M4 12h16M14 13c3 1 4 2 4 4 0 5-11 5-13 0"
        case "link": "M10 13a5 5 0 0 0 7 0l3-3a5 5 0 0 0-7-7l-2 2M14 11a5 5 0 0 0-7 0l-3 3a5 5 0 0 0 7 7l2-2"
        case "italic": "M11 4h9M4 20h9M15 4L9 20"
        case "arrow.uturn.forward": "M3 18v-4q0-6 6-6h12m-6-5 6 5-6 5"
        case "hourglass": "M5 3h14L5 21h14z"
        case "square.and.arrow.up": "M12 16V2m-5 5 5-5 5 5M4 11v10h16V11"
        case "sun.max": "M17 12a5 5 0 1 1-10 0 5 5 0 0 1 10 0M12 1v3m0 16v3M1 12h3m16 0h3M4 4l2 2m12 12 2 2M4 20l2-2M18 6l2-2"
        case "exclamationmark.circle", "photo.badge.exclamationmark": "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M12 7v6m0 3v1"
        case "mark.top.left": "M2 3h20v18H2zM5 6h4v3h-4z"
        case "mark.top": "M2 3h20v18H2zM10 6h4v3h-4z"
        case "mark.top.right": "M2 3h20v18H2zM15 6h4v3h-4z"
        case "mark.bottom.left": "M2 3h20v18H2zM5 15h4v3h-4z"
        case "mark.bottom": "M2 3h20v18H2zM10 15h4v3h-4z"
        case "mark.bottom.right": "M2 3h20v18H2zM15 15h4v3h-4z"
        case "mark.center": "M2 3h20v18H2zM10 10.5h4v3h-4z"
        case "speaker.wave.2": "M3 9h4l5-4v14l-5-4H3zM15 9q3 3 0 6m3-9q6 6 0 12"
        case "pip": "M22 10V4H2v16h6M11 12h11v8H11z"
        case "scissors": "M9 6a3 3 0 1 1-6 0 3 3 0 1 1 6 0M9 18a3 3 0 1 1-6 0 3 3 0 1 1 6 0M8 8l13 12M8 16L21 4"
        case "minus": "M4 12h16"
        case "line.diagonal": "M4 20L20 4"
        case "line.dotted": "M4 20l1-1m3-3 1-1m3-3 1-1m3-3 1-1m3-3h.1"
        case "rectangle.on.rectangle": "M2 4h13v10H2zM9 17v3h13V10h-4"
        case "rectangle.inset.filled": "M2 4h20v16H2zM6 8h12v8H6z"
        case "square.grid.3x3": "M3 3h18v18H3zM9 3v18m6 0V3M3 9h18m0 6H3"
        case "paintbrush.pointed": "M9 13l9-10q3-2 3 1l-8 12zM9 13q-4 0-4 4l-2 4q10 1 10-5"
        case "blur": "M12 2Q4 12 4 15a8 7 0 0 0 16 0Q20 12 12 2zM8 15q0 3 3 3"
        case "eraser.line.dashed": "M3 13L13 3l7 7-9 9H9zM8 8l7 7M3 22h3m4 0h3m4 0h3"
        case "pip.enter": "M3 5h18v14H3zM12 11h9v8h-9z"
        case "globe": "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0M3 12h18M12 3q-8 9 0 18 8-9 0-18"
        case "apple.logo": "M3 4h18v13H3zM8 21h8m-4 0v-4"
        case "character.book.closed": "M5 3h14v18H5zM5 17h14M9 8h6m-3 0v5"
        default: ""
        }
    }
}
