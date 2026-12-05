import AppKit
import SwiftUI

/// Glass on macOS 26 and later, a behind-window blur before that, a solid fill when the person
/// asked for it or turned on Reduce Transparency.
struct DialSurface<S: Shape>: View {
    var shape: S
    var solid: Bool
    var tint: Color? = nil

    var body: some View {
        if solid {
            shape.fill(Color(nsColor: Theme.ring))
                .overlay(shape.stroke(Color(nsColor: Theme.edge).opacity(0.55), lineWidth: 0.75))
        } else {
            glass
        }
    }

    // The glass API exists only in the macOS 26 SDK (Swift 6.2 toolchains); older toolchains
    // still build, with the blur for everyone.
    @ViewBuilder
    private var glass: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: shape)
        } else {
            blur
        }
        #else
        blur
        #endif
    }

    private var blur: some View {
        VisualEffect(material: .hudWindow).clipShape(shape)
            .overlay(shape.stroke(Color.white.opacity(0.18), lineWidth: 0.75))
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

struct WheelView: View {
    @ObservedObject var model: WheelModel
    @ObservedObject var prefs = Prefs.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Namespace private var modeSelection

    private var g: WheelGeometry { model.geometry }
    private var solid: Bool { prefs.wheelStyle == .solid || reduceTransparency }
    private var radius: CGFloat { model.operations.isEmpty ? g.hubRadius + 5 * g.scale : g.ring0Outer + 4 * g.scale }
    private var outline: LensOutline {
        LensOutline(geometry: g, radius: radius, upperArc: Double(model.rings[1].count) * WheelGeometry.outerStep)
    }
    private var plateMotion: Animation? {
        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.90)
    }
    private var target: Operation? { model.operation(at: model.hit) }
    private var accentInk: Color {
        guard prefs.accent == .system else { return Theme.mark }
        let neutral: NSColor = scheme == .dark ? .white : .black
        let ink = NSColor.controlAccentColor.blended(withFraction: 0.60, of: neutral)
        return Color(nsColor: ink ?? Theme.text)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            dial
                .scaleEffect(model.isOpen || reduceMotion ? 1 : (model.didCommit ? 0.79 : 0.88), anchor: collapseAnchor)
                .opacity(model.isOpen ? 1 : 0)
                .animation(reveal, value: model.isOpen)
            modes
                .offset(y: model.isOpen || reduceMotion ? 0 : -7 * g.scale)
                .opacity(model.isOpen ? 1 : 0)
                .animation(model.isOpen && !reduceMotion ? .easeOut(duration: 0.21) : .easeOut(duration: 0.12),
                           value: model.isOpen)
            acceptance
        }
        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
        .coordinateSpace(name: "wheel")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.kind.title)
    }

    private var reveal: Animation {
        if reduceMotion { return .easeOut(duration: 0.11) }
        if model.isOpen { return .spring(response: 0.31, dampingFraction: 0.81) }
        return .timingCurve(0.35, 0, 0.82, 0.35, duration: 0.16)
    }

    private var collapseAnchor: UnitPoint {
        let point = model.didCommit ? g.point(angle: model.focus.angle, radius: g.ring0Inner) : g.center
        return UnitPoint(x: point.x / g.size.width, y: point.y / g.size.height)
    }

    // MARK: Glass and engraving

    private var dial: some View {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                plate
                ZStack {
                    engraving
                    if !model.didCommit { focus }
                }
                .mask { plateMask }
            }
            .scaleEffect(model.isOpen || reduceMotion || model.didCommit ? 1 : 0.78, anchor: dialAnchor)
            .zIndex(0)

            ZStack(alignment: .topLeading) {
                captions
                    .id(model.kind)
                    .transition(captionTransition)
                    .zIndex(1)
            }
            .animation(.easeInOut(duration: 0.17), value: model.kind)
            .mask { captionReveal }
            .mask { plateMask }
            .zIndex(1)

            hub.zIndex(2)
        }
        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
    }

    private var dialAnchor: UnitPoint {
        UnitPoint(x: g.center.x / g.size.width, y: g.center.y / g.size.height)
    }

    private var plate: some View {
        return LensMaterial(shape: outline, scale: g.scale, solid: solid)
            .overlay {
                LensReflection(pointer: model.pointer, shape: outline, geometry: g)
            }
            .overlay {
                LensOutline(geometry: g, radius: radius - 4.5 * g.scale, upperArc: outline.upperArc)
                    .stroke(LensColor.engraving.opacity(0.20), lineWidth: 0.65 * g.scale)
                    .scaleEffect(0.985, anchor: dialAnchor)
            }
            .shadow(color: .black.opacity(scheme == .dark ? 0.27 : 0.15), radius: 10 * g.scale, y: 7 * g.scale)
            .animation(plateMotion, value: model.kind)
    }

    private var plateMask: some View {
        outline.fill(.white)
            .animation(plateMotion, value: model.kind)
    }

    private var captionReveal: some View {
        let fullRadius = g.dialRadius + 36 * g.scale
        let revealRadius = model.isOpen || reduceMotion || model.didCommit ? fullRadius : g.ring0Outer * 0.72
        return ZStack {
            Circle()
                .fill(RadialGradient(stops: [
                    .init(color: .white, location: 0.82),
                    .init(color: .clear, location: 1)
                ], center: .center, startRadius: 0, endRadius: revealRadius))
                .frame(width: revealRadius * 2, height: revealRadius * 2)
                .position(g.center)
        }
        .animation(reduceMotion ? nil : .timingCurve(0.2, 0.72, 0.21, 1, duration: 0.22), value: model.isOpen)
    }

    private var engraving: some View {
        Canvas { context, _ in
            var lines = Path()
            var ticks = Path()
            for ring in model.rings.indices {
                let count = model.rings[ring].count
                let angles = g.angles(ring: ring, count: count)
                let half = g.span(ring: ring, count: count) / 2
                let rim = ring == 0 ? g.ring0Outer : g.ring1Outer
                let inner = ring == 0 ? g.ring0Inner : g.ring1Inner
                for (index, angle) in angles.enumerated() {
                    ticks.move(to: g.point(angle: angle, radius: rim - 8 * g.scale))
                    ticks.addLine(to: g.point(angle: angle, radius: rim - 5 * g.scale))
                    if count > 1, ring == 0 || index < count - 1 {
                        lines.move(to: g.point(angle: angle + half, radius: inner + 10 * g.scale))
                        lines.addLine(to: g.point(angle: angle + half, radius: rim - 12 * g.scale))
                    }
                }
            }
            if !model.rings[1].isEmpty {
                let half = Double(model.rings[1].count) * WheelGeometry.outerStep / 2
                let boundary = g.ring0Outer + 3 * g.scale
                lines.move(to: g.point(angle: -half, radius: boundary))
                for step in 1...64 {
                    lines.addLine(to: g.point(angle: -half + Double(step) * half / 32, radius: boundary))
                }
            }
            context.stroke(lines, with: .color(LensColor.engraving.opacity(0.25)),
                           style: StrokeStyle(lineWidth: 0.75 * g.scale, lineCap: .round))
            context.stroke(ticks, with: .color(LensColor.engraving.opacity(0.48)),
                           style: StrokeStyle(lineWidth: 1.15 * g.scale, lineCap: .round))
        }
        .accessibilityHidden(true)
    }

    // MARK: Moving focus

    private var focus: some View {
        let active = target?.enabled == true
        let sector = focusSector(expanded: active || reduceMotion)
        let spatial = Animation.spring(response: 0.24, dampingFraction: 0.84)
        return illuminatedSector(sector, highlight: 0.19)
            .opacity(active ? 1 : 0)
            .animation(reduceMotion ? nil : spatial, value: model.focus)
            .animation(reduceMotion ? .easeOut(duration: 0.07) : spatial, value: active)
            .accessibilityHidden(true)
    }

    private var focusOuterRadius: CGFloat {
        model.focus.ring == 1 ? g.ring1Outer - 2 * g.scale : g.ring0Outer - 2.5 * g.scale
    }

    private func focusSector(expanded: Bool) -> LensSector {
        let outerRing = model.focus.ring == 1
        let inside = outerRing ? g.ring1Inner + 2 * g.scale : g.ring0Inner + 2 * g.scale
        let outside = focusOuterRadius
        let fullSpan = max(0.05, model.focus.span - 0.056)
        return LensSector(geometry: g, angle: model.focus.angle, span: expanded ? fullSpan : fullSpan * 0.29,
                          inner: inside, outer: expanded ? outside : inside + (outside - inside) * 0.52)
    }

    private func illuminatedSector(_ sector: LensSector, highlight: Double) -> some View {
        let light = g.point(angle: sector.angle, radius: focusOuterRadius)
        let edgePoint = UnitPoint(x: light.x / g.size.width, y: light.y / g.size.height)

        return sector
            .fill(RadialGradient(colors: [LensColor.pigment, LensColor.pigmentDepth], center: edgePoint,
                                 startRadius: 2 * g.scale, endRadius: 95 * g.scale))
            .overlay { sector.fill(.black.opacity(prefs.accent == .system ? 0.55 : 0.05)) }
            .overlay {
                sector.fill(RadialGradient(colors: [.white.opacity(highlight), .clear],
                                           center: edgePoint, startRadius: 0, endRadius: 42 * g.scale))
            }
            .overlay {
                sector.stroke(RadialGradient(colors: [.white.opacity(0.77), .white.opacity(0.24), .clear],
                                             center: edgePoint, startRadius: 8 * g.scale, endRadius: 98 * g.scale),
                              lineWidth: 1.25 * g.scale)
            }
    }

    @ViewBuilder
    private var acceptance: some View {
        if model.didCommit, let operation = target, case let .segment(ring, index) = model.hit {
            let pin = g.point(angle: model.focus.angle, radius: captionRadius(in: ring))
            let anchor = UnitPoint(x: pin.x / g.size.width, y: pin.y / g.size.height)
            WheelAcceptance(anchor: anchor) {
                ZStack(alignment: .topLeading) {
                    illuminatedSector(focusSector(expanded: true), highlight: 0.41)
                    caption(operation, ring: ring, index: index)
                }
                .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            }
            .transition(.identity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private var captionTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        if model.opensFromEmptyMode {
            return .asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.10).delay(0.14)),
                               removal: .opacity)
        }
        let center = UnitPoint(x: g.center.x / g.size.width, y: g.center.y / g.size.height)
        return .asymmetric(insertion: .scale(scale: 0.92, anchor: center).combined(with: .opacity),
                           removal: .scale(scale: 1.025, anchor: center).combined(with: .opacity))
    }

    private var captions: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.rings.indices, id: \.self) { ring in
                ForEach(Array(model.rings[ring].enumerated()), id: \.element.id) { index, operation in
                    if !model.didCommit || model.hit != .segment(ring: ring, index: index) {
                        caption(operation, ring: ring, index: index)
                    }
                }
            }
        }
        .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
    }

    private func caption(_ operation: Operation, ring: Int, index: Int) -> some View {
        let count = model.rings[ring].count
        let angle = g.angles(ring: ring, count: count)[index]
        let compact = ring == 1
        let distance = captionRadius(in: ring)
        let chord = 2 * distance * CGFloat(sin(min(g.span(ring: ring, count: count), .pi) / 2)) - 13 * g.scale
        let width = min(max(chord, 42 * g.scale), 88 * g.scale)
        let selected = operation.enabled && model.hit == .segment(ring: ring, index: index)

        return Group {
            if let symbol = operation.symbol {
                VStack(spacing: compact ? 2 * g.scale : 4 * g.scale) {
                    Image(systemName: symbol)
                        .font(.system(size: (compact ? 12 : 17) * g.scale, weight: .medium))
                        .frame(height: (compact ? 14 : 19) * g.scale)
                        .foregroundStyle(selected ? .white : LensColor.engraving)
                    Text(operation.title)
                        .font(.system(size: (compact ? 9.5 : 10.5) * g.scale, weight: .medium))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.83)
                }
            } else {
                Text(operation.title)
                    .font(.dialCode((compact ? 12 : 16) * g.scale, weight: .semibold))
                    .tracking(-0.15 * g.scale)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .foregroundStyle(selected ? Color.white : Color(nsColor: Theme.text))
        .shadow(color: selected ? LensColor.selectedDepth.opacity(0.82) : .clear, radius: 1.5 * g.scale)
        .opacity(operation.enabled ? 1 : 0.43)
        .frame(width: width)
        .position(g.point(angle: angle, radius: distance))
        .accessibilityElement()
        .accessibilityLabel(operation.title)
        .accessibilityHint(operation.enabled ? operation.hint : operation.disabledReason ?? operation.hint)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func captionRadius(in ring: Int) -> CGFloat {
        if ring == 1 { return (g.ring1Inner + g.ring1Outer) / 2 }
        return (g.ring0Inner + g.ring0Outer) / 2 + 1.5 * g.scale
    }

    // MARK: File and result preview

    private var hub: some View {
        let diameter = g.hubRadius * 2
        return ZStack {
            Circle()
                .fill(LensColor.chamber)
                .overlay {
                    Circle().strokeBorder(LinearGradient(colors: [LensColor.edge.opacity(0.48), .white.opacity(0.31)],
                                                         startPoint: .topLeading, endPoint: .bottomTrailing),
                                          lineWidth: g.scale)
                }
                .overlay {
                    Circle().strokeBorder(LensColor.engraving.opacity(0.20), lineWidth: 0.7 * g.scale)
                        .padding(3.5 * g.scale)
                }
            preview
                .frame(width: 82 * g.scale, height: 75 * g.scale)
                .id(target?.id)
                .transition(.opacity)
                .zIndex(1)
        }
        .frame(width: diameter, height: diameter)
        .position(g.center)
        .animation(.easeOut(duration: reduceMotion ? 0.07 : 0.13), value: target?.id)
    }

    @ViewBuilder
    private var preview: some View {
        if let target {
            let batchConversion = target.symbol == nil && model.files.count > 1 && target.enabled
            let inputCount = batchConversion ? model.conversionInputCount(for: target) : 0
            let unchanged = batchConversion ? model.files.count - inputCount : 0
            VStack(spacing: 3 * g.scale) {
                if let symbol = target.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 20 * g.scale, weight: .medium))
                        .foregroundStyle(accentInk)
                    Text(target.title)
                        .font(.system(size: 12.5 * g.scale, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                } else if batchConversion {
                    Text("\(filesCount(inputCount)) →")
                        .font(.system(size: 10.5 * g.scale, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(target.title)
                        .font(.dialCode(12.5 * g.scale, weight: .bold))
                        .foregroundStyle(accentInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                } else {
                    let route = model.files.count > 1 ? target.title : "\(model.fileTypeLabel) → \(target.title)"
                    Text(route)
                        .font(.dialCode(12.5 * g.scale, weight: .bold))
                        .foregroundStyle(accentInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }
                if unchanged > 0 {
                    previewDetail(trf("%d already in %@", unchanged, target.title))
                } else if prefs.showHints || !target.enabled {
                    previewDetail(target.enabled ? target.hint : target.disabledReason ?? "")
                }
            }
        } else if model.operations.isEmpty {
            VStack(spacing: 4 * g.scale) {
                Image(systemName: "slash.circle")
                    .font(.system(size: 14 * g.scale))
                    .foregroundStyle(Color(nsColor: Theme.textMuted))
                Text(emptyTitle)
                    .font(.system(size: 11 * g.scale, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                if let mode = model.adjacentMode(forward: true) {
                    previewDetail(trf("Try %@", mode.title))
                }
            }
        } else {
            let label = model.files.count > 1 ? filesCount(model.files.count) : model.fileTypeLabel
            LensFilePreview(pointer: model.pointer, thumbnails: model.thumbnails, label: label, scale: g.scale)
        }
    }

    private var emptyTitle: String {
        switch model.kind {
        case .convert: return model.files.count > 1 ? tr("No shared formats") : tr("No formats")
        case .tools: return model.files.count > 1 ? tr("No shared tools") : tr("No tools")
        case .actions: return tr("No actions")
        }
    }

    private func previewDetail(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 9.5 * g.scale))
            .foregroundStyle(Color(nsColor: Theme.textMuted))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.88)
    }

    // MARK: Mode switcher

    private var modes: some View {
        let y = model.operations.isEmpty
            ? g.center.y + radius + 10 * g.scale + g.chipsHeight / 2
            : g.chipsRect.midY
        return HStack(spacing: 1 * g.scale) {
            ForEach(WheelKind.allCases) { mode in
                modeButton(mode)
            }
        }
        .padding(3 * g.scale)
        // Keep the text, highlight and capsule in the same rendering layer as the rail moves.
        .background {
            LensMaterial(shape: Capsule(), scale: g.scale, solid: true)
                .opacity(solid ? 1 : 0.94)
        }
        .compositingGroup()
        .shadow(color: .black.opacity(0.14), radius: 5 * g.scale, y: 3 * g.scale)
        .position(x: g.center.x, y: g.chipsRect.midY)
        .offset(y: y - g.chipsRect.midY)
        .animation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.88), value: model.kind)
    }

    private func modeButton(_ mode: WheelKind) -> some View {
        let selected = model.kind == mode
        let hovered = model.hit == .chip(mode)
        let enabled = model.available.contains(mode)
        return HStack(spacing: 5 * g.scale) {
            Text(prefs.key(for: mode).glyphs)
                .font(.system(size: 11.5 * g.scale, weight: .semibold))
                .foregroundStyle(LensColor.engraving)
            Text(mode.title).font(.system(size: 11 * g.scale, weight: .medium))
        }
        .foregroundStyle(Color(nsColor: Theme.text))
        .padding(.horizontal, 10 * g.scale)
        .frame(height: 27 * g.scale)
        .background {
            if selected {
                Capsule().fill(LensColor.chamber)
                    .overlay { Capsule().strokeBorder(Theme.mark.opacity(0.27), lineWidth: 0.8 * g.scale) }
                    .matchedGeometryEffect(id: "selected wheel", in: modeSelection)
            } else if hovered && enabled {
                Capsule().strokeBorder(Theme.mark, lineWidth: g.scale)
            }
        }
        .opacity(enabled || selected ? 1 : 0.48)
        .background {
            GeometryReader { proxy in
                let frame = proxy.frame(in: .named("wheel"))
                Color.clear
                    .onAppear { model.chipFrames[mode] = frame }
                    .onChange(of: frame) { model.chipFrames[mode] = $0 }
            }
        }
    }
}

/// Keeps the chosen sector at the drop point while the rest of the dial falls away.
private struct WheelAcceptance<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled = false
    @State private var visible = true
    let anchor: UnitPoint
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .scaleEffect(settled && !reduceMotion ? 0.8 : 1, anchor: anchor)
            .opacity(visible ? 1 : 0)
            .onAppear {
                let fade: TimeInterval = 0.12
                if !reduceMotion {
                    withAnimation(.timingCurve(0.2, 0.6, 0.3, 1, duration: 0.19)) { settled = true }
                }
                withAnimation(.easeIn(duration: fade).delay(WheelModel.acceptanceDuration - fade - 0.015)) {
                    visible = false
                }
            }
    }
}

private struct LensFilePreview: View {
    @ObservedObject var pointer: WheelPointer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let thumbnails: [NSImage]
    let label: String
    let scale: CGFloat

    var body: some View {
        let offset = reduceMotion ? CGSize.zero : pointer.offset
        let spread: [CGFloat] = [0, -13, 13]
        VStack(spacing: 6 * scale) {
            ZStack {
                ForEach(thumbnails.indices.reversed(), id: \.self) { index in
                    let distance = spread[index]
                    let depth = CGFloat(index)
                    Image(nsImage: thumbnails[index])
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 34 * scale, height: 34 * scale)
                        .padding(4 * scale)
                        .background(LensColor.face, in: RoundedRectangle(cornerRadius: 8 * scale))
                        .overlay {
                            RoundedRectangle(cornerRadius: 8 * scale)
                                .strokeBorder(LensColor.edge.opacity(0.26), lineWidth: 0.75 * scale)
                        }
                        .shadow(color: .black.opacity(0.22), radius: 3 * scale, y: 1.5 * scale)
                        .rotationEffect(.degrees(Double(distance) * 0.66))
                        .offset(x: (distance + offset.width * (0.62 - depth * 0.13)) * scale,
                                y: (-depth * 2 + offset.height * (0.62 - depth * 0.13)) * scale)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 72 * scale, height: 46 * scale)
            Text(label)
                .font(.system(size: 10.5 * scale, weight: .semibold))
                .foregroundStyle(Color(nsColor: Theme.textMuted))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .animation(reduceMotion ? nil : .interactiveSpring(response: 0.27, dampingFraction: 0.88), value: offset)
    }
}
