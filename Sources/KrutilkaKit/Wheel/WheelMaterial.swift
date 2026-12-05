import SwiftUI

/// The outer formats are ground into the same plate as the inner wheel.
struct LensOutline: Shape {
    let geometry: WheelGeometry
    var radius: CGFloat
    var upperArc: Double

    var animatableData: AnimatablePair<CGFloat, Double> {
        get { AnimatablePair(radius, upperArc) }
        set {
            radius = newValue.first
            upperArc = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let half = upperArc / 2
        let closedRadius = geometry.hubRadius + 5 * geometry.scale
        let openRadius = geometry.ring0Outer + 4 * geometry.scale
        let spread = min(max((radius - closedRadius) / (openRadius - closedRadius), 0), 1)
        // The extra arc grows with the plate during the transition from an empty wheel.
        let extensionDepth = (geometry.ring1Outer + 1.5 * geometry.scale - openRadius) * spread * spread
        let shoulder = 0.32
        let steps = 256
        var path = Path()
        for index in 0..<steps {
            let angle = Double(index) * 2 * .pi / Double(steps) - .pi
            let transition = min(max((abs(angle) - half) / shoulder, 0), 1)
            let eased = transition * transition * transition * (transition * (6 * transition - 15) + 10)
            let lift = min(max(upperArc / WheelGeometry.outerStep, 0), 1) * (1 - eased)
            let point = geometry.point(angle: angle, radius: radius + extensionDepth * lift)
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}

/// Rounded annular glass. Angles start at twelve o’clock and increase clockwise.
struct LensSector: Shape {
    let geometry: WheelGeometry
    var angle: Double
    var span: Double
    var inner: CGFloat
    var outer: CGFloat

    typealias AnimatableData = AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<CGFloat, CGFloat>>

    var animatableData: AnimatableData {
        get { AnimatablePair(AnimatablePair(angle, span), AnimatablePair(inner, outer)) }
        set {
            angle = newValue.first.first
            span = newValue.first.second
            inner = newValue.second.first
            outer = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard span > 0, outer > inner, inner > 0 else { return Path() }
        let half = min(span, 2 * .pi - 0.012) / 2
        let rounding = min(9 * geometry.scale, (outer - inner) / 3)
        let innerRound = min(Double(rounding / inner), half / 2)
        let outerRound = min(Double(rounding / outer), half / 2)
        let start = angle - half
        let end = angle + half
        let steps = max(6, Int(half * 42))

        func point(_ angle: Double, _ radius: CGFloat) -> CGPoint {
            geometry.point(angle: angle, radius: radius)
        }

        var path = Path()
        func arc(from start: Double, to end: Double, radius: CGFloat) {
            for step in 1...steps {
                path.addLine(to: point(start + (end - start) * Double(step) / Double(steps), radius))
            }
        }

        path.move(to: point(start + outerRound, outer))
        arc(from: start + outerRound, to: end - outerRound, radius: outer)
        path.addQuadCurve(to: point(end, outer - rounding), control: point(end, outer))
        path.addLine(to: point(end, inner + rounding))
        path.addQuadCurve(to: point(end - innerRound, inner), control: point(end, inner))
        arc(from: end - innerRound, to: start + innerRound, radius: inner)
        path.addQuadCurve(to: point(start, inner + rounding), control: point(start, inner))
        path.addLine(to: point(start, outer - rounding))
        path.addQuadCurve(to: point(start + outerRound, outer), control: point(start, outer))
        path.closeSubpath()
        return path
    }
}

enum LensColor {
    static let face = Color(nsColor: Theme.dynamic(light: 0xF5FCFD, dark: 0x222C38))
    static let depth = Color(nsColor: Theme.dynamic(light: 0xCEDFE5, dark: 0x111921))
    static let edge = Color(nsColor: Theme.dynamic(light: 0x405C6B, dark: 0xB8DCE5))
    static let engraving = Color(nsColor: Theme.dynamic(light: 0x4E727D, dark: 0xAAC9D5))
    static let chamber = Color(nsColor: Theme.dynamic(light: 0xE2F0F1, dark: 0x131C25))
    static let selected = Color(nsColor: Theme.dynamic(light: 0x12675D, dark: 0x13796C))
    static let selectedDepth = Color(nsColor: Theme.dynamic(light: 0x124B47, dark: 0x12473F))

    static var pigment: Color { Prefs.shared.accent == .system ? Color.accentColor : selected }
    static var pigmentDepth: Color {
        Prefs.shared.accent == .system ? Color.accentColor : selectedDepth
    }
}

/// Soft backdrop detail remains visible through the plate. The fixed bevel keeps its silhouette
/// legible over light backgrounds, while the topcoat shows where the user's pointer is moving.
struct LensMaterial<S: Shape>: View {
    let shape: S
    let scale: CGFloat
    let solid: Bool

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        shape.fill(LinearGradient(colors: [LensColor.face, LensColor.depth], startPoint: .topLeading, endPoint: .bottomTrailing))
            .opacity(solid ? 1 : (scheme == .dark ? 0.82 : 0.70))
            .background {
                if !solid { VisualEffect(material: .hudWindow).clipShape(shape) }
            }
            .overlay {
                shape.stroke(LinearGradient(stops: [
                    .init(color: .white.opacity(scheme == .dark ? 0.46 : 0.88), location: 0),
                    .init(color: LensColor.edge.opacity(0.26), location: 0.53),
                    .init(color: LensColor.edge.opacity(0.59), location: 1)
                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9 * scale)
            }
    }
}

/// Only this layer observes the pointer. The geometry and text stay out of pointer-rate updates.
struct LensReflection<S: Shape>: View {
    @ObservedObject var pointer: WheelPointer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    let shape: S
    let geometry: WheelGeometry

    var body: some View {
        let offset = reduceMotion ? CGSize.zero : pointer.offset
        let scale = geometry.scale
        let light = UnitPoint(x: (geometry.center.x + (offset.width * 19 - 72) * scale) / geometry.size.width,
                              y: (geometry.center.y + (offset.height * 15 - 109) * scale) / geometry.size.height)
        let strong = scheme == .dark ? 0.28 : 0.63
        shape
            .fill(RadialGradient(colors: [.white.opacity(strong), .white.opacity(0.065), .clear],
                                 center: light, startRadius: 3 * scale, endRadius: 157 * scale))
            .overlay {
                shape.stroke(RadialGradient(colors: [.white.opacity(0.86), .white.opacity(0.21), .clear],
                                             center: light, startRadius: 2 * scale, endRadius: 133 * scale),
                             lineWidth: 1.9 * scale)
                    .mask { shape.fill(.white) }
            }
            .animation(reduceMotion ? nil : .interactiveSpring(response: 0.26, dampingFraction: 0.88), value: offset)
            .accessibilityHidden(true)
    }
}
