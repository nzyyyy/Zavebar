import AppKit

@MainActor
extension CaptureToolbar {
    func showStyles(from button: NSView) {
        presentOptions(from: button) { [weak self] options in
            if let tool = self?.canvas?.tool { options.heading(tool.title + uiText("样式", "Style")) }
            self?.buildStyleOptions(options)
        }
    }

    func buildStyleOptions(_ options: CaptureOptions) {
        guard let canvas, let tool = canvas.tool else { return }
        let style = canvas.styledAnnotation?.appearance ?? canvas.toolStyle
        let palette = palette(for: tool)
        let fallback = palette.indices.contains(canvas.color) ? palette[canvas.color] : NSColor.systemRed
        let ink = canvas.styledAnnotation?.ink ?? style.color?.appKit ?? fallback
        func choose<T: CaptureStyleOption>(_ title: String, _ key: WritableKeyPath<CaptureStyle, T?>, _ value: T,
                                           allowed: [T]? = nil, rebuild: Bool = false) {
            options.choices(title, style[keyPath: key] ?? value, options: allowed, rebuild: rebuild) { value in
                canvas.updateAppearance { $0[keyPath: key] = value }
            }
        }
        func toggle(_ title: String, _ key: WritableKeyPath<CaptureStyle, Bool?>, _ value: Bool = false, rebuild: Bool = false) {
            options.toggle(title, style[keyPath: key] ?? value, rebuild: rebuild) { value in
                canvas.updateAppearance { $0[keyPath: key] = value }
            }
        }
        func slider(_ title: String, _ key: WritableKeyPath<CaptureStyle, CGFloat?>, _ value: CGFloat,
                    _ range: ClosedRange<CGFloat>, decimals: Int = 0) {
            options.slider(title, style[keyPath: key] ?? value, range, decimals: decimals) { value in
                canvas.updateAppearance { $0[keyPath: key] = value }
            }
        }
        func line() { choose(uiText("线型", "Line style"), \.line, .solid) }
        func radius() { slider(uiText("圆角", "Corner radius"), \.radius, 0, 0...50, decimals: 1) }
        func opacity(default value: CGFloat = 1) {
            options.slider(uiText("不透明度 %", "Opacity %"), (style.alpha ?? value) * 100, 0...100) { value in
                canvas.updateAppearance { $0.alpha = value / 100 }
            }
        }

        switch tool {
        case .rectangle, .ellipse:
            if let selected = canvas.selectedAnnotation {
                options.menu(uiText("形状", "Shape"), items: [uiText("矩形", "Rectangle"), uiText("椭圆", "Ellipse")], selected: selected.tool == .ellipse ? 1 : 0, rebuild: true) {
                    canvas.tool = $0 == 0 ? .rectangle : .ellipse
                }
            }
            toggle(uiText("填充", "Fill"), \.fill, rebuild: true)
            if style.fill != true { line() }
            if (canvas.selectedAnnotation?.tool ?? tool) == .rectangle { radius() }
            else {
                slider(uiText("起始角度", "Start angle"), \.arcStart, 0, -180...360)
                slider(uiText("扇区角度", "Sweep angle"), \.arcSweep, 360, 1...360)
                options.slider(uiText("内径 %", "Inner diameter %"), (style.innerRadius ?? 0) * 100, 0...98) { value in
                    canvas.updateAppearance { $0.innerRadius = value / 100 }
                }
            }
            opacity()
        case .arrow:
            choose(uiText("箭头外形", "Arrow style"), \.arrow, .classic, rebuild: true)
            if style.arrow != .filled { line() }
            opacity()
            if canvas.selectedAnnotation != nil, !canvas.editingNote {
                options.button(style.note?.isEmpty == false ? uiText("修改箭头说明", "Edit Arrow Label") : uiText("添加箭头说明", "Add Arrow Label")) { [weak self] in
                    self?.closeOptions()
                    canvas.editNote()
                }
            }
            if style.note != nil || canvas.editingNote {
                toggle(uiText("说明始终水平", "Keep label horizontal"), \.noteHorizontal)
                slider(uiText("说明字号 %", "Label size %"), \.noteSize, 3, 1...30, decimals: 1)
                options.button(uiText("说明使用自动字号", "Auto-size label")) { canvas.updateAppearance { $0.noteSize = nil } }
                textOptions(options, canvas: canvas, style: style.textStyle, wrapping: false)
                options.color(uiText("说明颜色", "Label color"), style.foreground ?? CaptureColor(ink)) { color in canvas.updateAppearance { $0.foreground = color } }
            }
        case .line:
            choose(uiText("绘制方式", "Drawing mode"), \.lineMode, .straight, rebuild: true)
            if style.lineMode != .fill {
                line()
                choose(uiText("开始端点", "Start cap"), \.firstEndpoint, .none)
                choose(uiText("结束端点", "End cap"), \.lastEndpoint, .none)
                toggle(uiText("尖角连接", "Miter joins"), \.sharpJoin)
                toggle(uiText("方形端点", "Square caps"), \.squareCap)
            }
            opacity()
        case .pencil:
            line()
            opacity()
            toggle(uiText("平滑笔迹", "Smooth strokes"), \.smooth, true)
        case .highlight:
            if canvas.highlightShape == .rectangle || canvas.selectedAnnotation?.highlightShape == .rectangle { radius() }
            toggle(uiText("正片叠底", "Multiply"), \.multiply)
            opacity(default: style.highlightAlpha)
        case .text:
            textOptions(options, canvas: canvas, style: style.textStyle, wrapping: true)
            opacity()
            if canvas.selectedAnnotation != nil {
                options.button(style.pointer == nil ? uiText("添加指向箭头", "Add Pointer") : uiText("隐藏指向箭头", "Hide Pointer"), rebuild: true) { canvas.togglePointer() }
            }
        case .number:
            let format = style.numberFormat ?? .decimal
            options.choices(uiText("编号形式", "Number format"), format, rebuild: true) { value in
                if !canvas.updateSelectedAnnotation({
                    let number = $0.number ?? 1
                    $0.appearance.numberFormat = value
                    $0.setNumber(number)
                }) {
                    canvas.updateAppearance { $0.numberFormat = value }
                }
            }
            choose(uiText("编号外观", "Number style"), \.badge, .solid)
            options.field(uiText("下一个编号", "Next number"), String(canvas.nextNumber)) { if let value = Int($0) { canvas.setNextNumber(value) } }
            options.button(uiText("重置接下来的编号", "Reset Counter"), rebuild: true) { canvas.setNextNumber(nil) }
            slider(uiText("编号文字比例", "Number text scale"), \.numberScale, 1, 0.4...2, decimals: 1)
            slider(uiText("箭头粗细比例", "Arrow width scale"), \.arrowScale, 1, 0.4...2, decimals: 1)
            choose(uiText("箭头端点", "Arrow tip"), \.lastEndpoint, .triangle)
            options.color(uiText("编号前景色", "Number color"), style.foreground ?? CaptureColor(.white)) { color in canvas.updateAppearance { $0.foreground = color } }
            if let mark = canvas.selectedAnnotation, let current = mark.number {
                options.field(uiText("当前编号", "Current number"), String(current)) { value in
                    if let number = Int(value), (0...999_999).contains(number) {
                        canvas.updateSelectedAnnotation { $0.setNumber(number) }
                    }
                }
                options.button(style.pointer == nil ? uiText("添加指向箭头", "Add Pointer") : uiText("隐藏指向箭头", "Hide Pointer"), rebuild: true) { canvas.togglePointer() }
                options.button(uiText("编辑序号说明", "Edit Number Label")) { [weak self] in self?.closeOptions(); canvas.editNote() }
            }
            toggle(uiText("说明导向线", "Leader line"), \.noteGuide)
            slider(uiText("说明字号 %", "Label size %"), \.noteSize, 3, 1...30, decimals: 1)
            textOptions(options, canvas: canvas, style: style.textStyle, wrapping: true)
        case .mosaic, .autoMosaic:
            if tool == .mosaic { choose(uiText("覆盖方式", "Area mode"), \.area, .rectangle, allowed: [.rectangle, .brush], rebuild: true) }
            choose(uiText("处理效果", "Effect"), \.redaction, .pixelate, allowed: tool == .mosaic ? nil : [.pixelate, .blur], rebuild: true)
            if style.redaction == .blur { slider(uiText("模糊强度", "Blur strength"), \.blurStrength, 12, 1...100) }
            else if style.redaction != .repair { slider(uiText("像素化强度", "Pixel size"), \.pixelStrength, 14, 1...100) }
            if tool == .mosaic, style.area != .brush { radius() }
            if tool == .autoMosaic {
                options.toggle(uiText("同步相同内容", "Match identical content"), CaptureAnnotationPreferences.current.syncRedactions) {
                    CaptureAnnotationPreferences.current.syncRedactions = $0
                    canvas.needsDisplay = true
                }
            }
            return
        case .eraser:
            choose(uiText("擦除方式", "Eraser mode"), \.area, .brush, allowed: [.rectangle, .brush], rebuild: true)
            if style.area == .rectangle { radius() }
            options.button(uiText("清除全部标注", "Clear All Annotations")) { [weak self] in self?.closeOptions(); canvas.clearAnnotations() }
            return
        case .spotlight:
            choose(uiText("亮区形状", "Spotlight shape"), \.area, .rectangle, allowed: [.rectangle, .ellipse], rebuild: true)
            if style.area != .ellipse { radius() }
            toggle(uiText("描边", "Stroke"), \.fill)
            opacity(default: 0.7)
        case .magnifier:
            choose(uiText("取样形状", "Sample shape"), \.area, .rectangle, allowed: [.rectangle, .ellipse], rebuild: true)
            if style.area != .ellipse { radius() }
            slider(uiText("放大倍率", "Magnification"), \.magnification, 2, 1...8, decimals: 1)
            choose(uiText("连线", "Connector"), \.link, .line)
            toggle(uiText("包含下层标注", "Include annotations below"), \.sampleMarks)
            toggle(uiText("显示像素边缘", "Show pixel edges"), \.pixelated)
            toggle(uiText("放大区阴影", "Magnifier shadow"), \.shadow)
        case .watermark:
            let text = canvas.document.marks.last(where: { $0.tool == .watermark })?.text ?? ""
            options.field(uiText("水印内容", "Watermark text"), text) { canvas.updateWatermark($0) }
            options.button(uiText("插入截图时间", "Insert Capture Time"), rebuild: true) {
                let value = canvas.document.marks.last(where: { $0.tool == .watermark })?.text ?? ""
                canvas.updateWatermark(value + "$yyyy-MM-dd HH:mm:ss$")
            }
            choose(uiText("排列位置", "Position"), \.watermarkPosition, .tiled, rebuild: true)
            if style.watermarkPosition == nil || style.watermarkPosition == .tiled {
                slider(uiText("平铺间距", "Tile spacing"), \.gap, 20, 0...100)
                slider(uiText("平铺角度", "Tile angle"), \.watermarkAngle, -30, -90...90)
            }
            textOptions(options, canvas: canvas, style: style.textStyle, wrapping: false, watermark: true)
            opacity(default: 0.3)
            options.button(uiText("清除水印", "Clear Watermark"), rebuild: true) { canvas.updateWatermark("") }
        }
        options.color(tool == .spotlight ? uiText("描边颜色", "Stroke color") : uiText("自定义颜色", "Custom color"), CaptureColor(ink)) { canvas.updateInk(canvas.color, custom: $0) }
    }

    func textOptions(_ options: CaptureOptions, canvas: CaptureCanvas, style: CaptureTextStyle,
                             wrapping: Bool, watermark: Bool = false) {
        func change(_ action: @escaping (inout CaptureTextStyle) -> Void) {
            canvas.updateAppearance { action(&$0.textStyle) }
        }
        let families = [uiText("系统字体", "System font")] + NSFontManager.shared.availableFontFamilies
        options.menu(uiText("字体", "Font"), items: families, selected: families.firstIndex(of: style.family ?? uiText("系统字体", "System font")) ?? 0) { index in
            change { $0.family = index == 0 ? nil : families[index] }
        }
        options.toggle(uiText("粗体", "Bold"), style.bold == true) { value in change { $0.bold = value } }
        options.toggle(uiText("斜体", "Italic"), style.italic == true) { value in change { $0.italic = value } }
        options.toggle(uiText("文字描边", "Text outline"), (style.outline ?? 0) > 0, rebuild: true) { value in change { $0.outline = value ? 0.3 : nil } }
        if (style.outline ?? 0) > 0 {
            options.slider(uiText("描边粗细 %", "Outline width %"), style.outline ?? 0.3, 0.1...3, decimals: 1) { value in change { $0.outline = value } }
            options.color(uiText("描边颜色", "Stroke color"), style.outlineColor ?? CaptureColor(.black)) { value in change { $0.outlineColor = value } }
        }
        if !watermark {
            options.toggle(uiText("文字背景", "Text background"), style.background != nil, rebuild: true) { value in
                change { $0.background = value ? CaptureColor(.black.withAlphaComponent(0.65)) : nil }
            }
            if let background = style.background {
                options.color(uiText("背景颜色", "Background color"), background) { value in change { $0.background = value } }
                options.slider(uiText("背景透明度 %", "Background opacity %"), (style.backgroundAlpha ?? background.alpha) * 100, 0...100) { value in
                    change { $0.backgroundAlpha = value / 100 }
                }
                options.slider(uiText("背景圆角", "Corner radius"), style.backgroundRadius ?? 0, 0...12, decimals: 1) { value in change { $0.backgroundRadius = value } }
                options.slider(uiText("背景内边距", "Padding"), style.padding ?? 1, 0...12, decimals: 1) { value in change { $0.padding = value } }
            }
        }
        if wrapping {
            options.choices(uiText("自动换行", "Text wrapping"), style.wrap ?? .word) { value in change { $0.wrap = value } }
        }
    }

    func showImageEffect(from button: NSView) {
        presentOptions(from: button) { [weak self] options in
            guard let self, let canvas else { return }
            let effect = canvas.document.imageEffect
            @MainActor func update(_ action: (inout CaptureImageEffect) -> Void) {
                action(&canvas.document.imageEffect)
                if CaptureAnnotationPreferences.current.imageEffect != nil {
                    CaptureAnnotationPreferences.current.imageEffect = canvas.document.imageEffect
                }
                canvas.superview?.needsDisplay = true
                canvas.needsDisplay = true
                canvas.changed?()
                refreshTool()
            }
            options.choices(uiText("截图效果", "Screenshot effects"), effect.kind, rebuild: true) { kind in update { $0.kind = kind } }
            if effect.kind != .none {
                options.slider(uiText("强度", "Strength"), effect.strength, 1...100) { value in update { $0.strength = value } }
                options.color(uiText("颜色", "Color"), effect.color) { color in update { $0.color = color } }
            }
            options.toggle(uiText("每次截图都使用", "Apply to every screenshot"), CaptureAnnotationPreferences.current.imageEffect != nil) {
                CaptureAnnotationPreferences.current.imageEffect = $0 ? canvas.document.imageEffect : nil
            }
        }
    }

    func showPreferences(from button: NSView) {
        presentOptions(from: button) { [weak self] in self?.preferences.build($0) }
    }
}
