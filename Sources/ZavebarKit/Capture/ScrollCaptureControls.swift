import SwiftUI

struct ScrollCaptureControls: View {
    let session: ScrollCaptureSession
    @Environment(\.workspaceTheme) private var theme

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(uiText("滚动截图", "Scrolling Screenshot")).font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { session.close() } label: { FoldIcon("xmark", size: 16) }
                    .buttonStyle(CaptureControlButtonStyle(kind: .icon))
                    .accessibilityLabel(uiText("关闭", "Close"))
                    .help(uiText("关闭 (Esc)", "Close (Esc)"))
            }
            ZStack {
                theme.canvas
                if let preview = session.state?.preview {
                    Image(decorative: preview, scale: 1).resizable().scaledToFit()
                } else if session.error == nil {
                    ProgressView().controlSize(.small)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.line))
            if session.exporting {
                ProgressView().controlSize(.small)
            } else if let error = session.error {
                Text(error).foregroundStyle(theme.dangerColor).lineLimit(3).help(error)
            } else if session.unaligned {
                Text(uiText("未能拼接，仅保留预览内容", "Stitch failed. Only the preview is available."))
                    .foregroundStyle(theme.dangerColor)
            } else if let state = session.state {
                Text(verbatim: "\(Int(session.pixels.width)) × \(state.height)").monospacedDigit().foregroundStyle(theme.muted)
            }
            HStack(spacing: 8) {
                Button { session.save() } label: {
                    Text(uiText("保存到本地", "Save As…")).frame(maxWidth: .infinity)
                }
                .buttonStyle(CaptureControlButtonStyle())
                Button { session.copy() } label: {
                    Text(uiText("复制", "Copy")).frame(maxWidth: .infinity)
                }
                .buttonStyle(CaptureControlButtonStyle(prominent: true))
            }
            .disabled(!session.canExport)
        }
        .focusEffectDisabled(!session.keyboardNavigation)
        .font(.system(size: 12))
        .foregroundStyle(theme.ink)
        .padding(12)
        .background(theme.surface, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(theme.line))
    }
}
