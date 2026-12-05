import AppKit
import QuickLookThumbnailing
import SwiftUI

/// Where a point on the wheel lands.
enum WheelHit: Equatable {
    case none
    case hub
    case segment(ring: Int, index: Int)
    case chip(WheelKind)
}

/// Keeps pointer motion local to the glass reflections and file thumbnail.
@MainActor
final class WheelPointer: ObservableObject {
    @Published private(set) var offset = CGSize.zero

    func update(_ point: CGPoint?, geometry: WheelGeometry) {
        var target = CGSize.zero
        if let point {
            let dx = point.x - geometry.center.x
            let dy = point.y - geometry.center.y
            let distance = max(hypot(dx, dy), geometry.ring0Outer)
            // Quantize the decorative motion to half-points.
            target = CGSize(width: (dx / distance * 10).rounded() / 2,
                            height: (dy / distance * 10).rounded() / 2)
        }
        if offset != target { offset = target }
    }
}

/// Geometry of the dial, in points, origin at the dial centre, y pointing down,
/// angles measured clockwise from 12 o'clock.
struct WheelGeometry {
    var scale: CGFloat

    var hubRadius: CGFloat { 50 * scale }
    var ring0Inner: CGFloat { 57 * scale }
    var ring0Outer: CGFloat { 134 * scale }
    var ring1Inner: CGFloat { 140 * scale }
    var ring1Outer: CGFloat { 186 * scale }
    var gap: CGFloat { 3 * scale }
    var margin: CGFloat { 22 * scale }
    var chipsHeight: CGFloat { 34 * scale }
    var chipsSpacing: CGFloat { 16 * scale }

    /// The panel always has room for the outer ring, so switching wheels never moves it.
    /// The outer ring only grows upward (at most five segments around 12 o'clock), so the
    /// wheel chips sit right under the inner ring.
    var dialRadius: CGFloat { ring1Outer }
    var size: CGSize {
        CGSize(width: (dialRadius + margin) * 2, height: center.y + ring0Outer + chipsSpacing + chipsHeight + margin / 2)
    }
    var center: CGPoint { CGPoint(x: dialRadius + margin, y: dialRadius + margin) }
    var chipsRect: CGRect {
        CGRect(x: 0, y: center.y + ring0Outer + chipsSpacing, width: (dialRadius + margin) * 2, height: chipsHeight)
    }

    /// AppKit screen coordinates are y-up. Keep room for the outer commands even when
    /// the first wheel opened at the pointer doesn't use them.
    func panelFrame(around point: CGPoint, in visibleFrame: CGRect?) -> CGRect {
        var frame = CGRect(x: point.x - center.x, y: point.y - (size.height - center.y),
                           width: size.width, height: size.height)
        if let visibleFrame {
            let transparentInset = margin - 2 * scale
            frame.origin.x = min(max(frame.minX, visibleFrame.minX - transparentInset),
                                 visibleFrame.maxX - frame.width + transparentInset)
            frame.origin.y = min(max(frame.minY, visibleFrame.minY),
                                 visibleFrame.maxY - frame.height + transparentInset)
        }
        return frame
    }

    /// Ring 0 is divided evenly; ring 1 uses 45° steps grouped around 12 o'clock.
    static let outerStep = Double.pi / 4

    func angles(ring: Int, count: Int) -> [Double] {
        guard count > 0 else { return [] }
        if ring == 0 {
            let step = 2 * Double.pi / Double(count)
            return (0..<count).map { Double($0) * step }
        }
        let first = -Double(count - 1) / 2 * Self.outerStep
        return (0..<count).map { first + Double($0) * Self.outerStep }
    }

    func span(ring: Int, count: Int) -> Double {
        ring == 0 ? 2 * Double.pi / Double(max(count, 1)) : Self.outerStep
    }

    func point(angle: Double, radius: CGFloat) -> CGPoint {
        CGPoint(x: center.x + radius * CGFloat(sin(angle)), y: center.y - radius * CGFloat(cos(angle)))
    }

    func hit(_ p: CGPoint, ring0: Int, ring1: Int, chips: [CGRect]) -> WheelHit {
        if let i = chips.firstIndex(where: { $0.contains(p) }) { return .chip(WheelKind.allCases[i]) }
        let dx = Double(p.x - center.x), dy = Double(p.y - center.y)
        let r = CGFloat((dx * dx + dy * dy).squareRoot())
        if r <= ring0Inner - gap { return .hub }
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        if r <= ring0Outer + gap / 2, ring0 > 0 {
            let step = 2 * Double.pi / Double(ring0)
            return .segment(ring: 0, index: Int((angle / step).rounded()) % ring0)
        }
        if r <= ring1Outer + gap * 3, ring1 > 0 {
            var a = angle
            if a > .pi { a -= 2 * .pi }
            let first = -Double(ring1 - 1) / 2 * Self.outerStep
            let i = Int(((a - first) / Self.outerStep).rounded())
            if (0..<ring1).contains(i) { return .segment(ring: 1, index: i) }
        }
        return .none
    }
}

/// State of the wheel panel, observed by `WheelView`.
@MainActor
final class WheelModel: ObservableObject {
    static let acceptanceDuration: TimeInterval = 0.26

    let pointer = WheelPointer()
    @Published var kind: WheelKind = .convert
    @Published var files: [URL] = []
    @Published var rings: [[Operation]] = [[], []]
    @Published var hit: WheelHit = .none
    @Published var isOpen = false
    @Published private(set) var didCommit = false
    @Published var interactive = false
    @Published private(set) var thumbnails: [NSImage] = []
    @Published var available: Set<WheelKind> = []
    @Published private(set) var focus = WheelFocus()
    @Published var geometry = WheelGeometry(scale: 1)

    /// Chip rectangles in panel coordinates, reported by the view for hit-testing.
    var chipFrames: [WheelKind: CGRect] = [:]
    private(set) var fileTypeLabel = ""
    private(set) var opensFromEmptyMode = false

    private var byKind: [WheelKind: [Operation]] = [:]

    var operations: [Operation] { rings[0] + rings[1] }

    func load(files: [URL], kind: WheelKind) {
        pointer.update(nil, geometry: geometry)
        didCommit = false
        focus = WheelFocus()
        if files.count == 1, let file = files.first {
            switch FileKind.of(file) {
            case .folder: fileTypeLabel = tr("Folder")
            case .other: fileTypeLabel = tr("File")
            default: fileTypeLabel = FileKind.code(of: file)
            }
        } else {
            fileTypeLabel = ""
        }
        self.files = files
        byKind = [:]
        for k in WheelKind.allCases { byKind[k] = Catalog.operations(for: files, wheel: k) }
        available = Set(WheelKind.allCases.filter { !(byKind[$0] ?? []).isEmpty })
        show(kind)
        thumbnails = files.prefix(3).map { NSWorkspace.shared.icon(forFile: $0.path) }
        if let first = files.first { loadThumbnail(first) }
    }

    func show(_ kind: WheelKind) {
        opensFromEmptyMode = operations.isEmpty
        self.kind = kind
        let ops = byKind[kind] ?? []
        if ops.count <= 9 {
            rings = [ops, []]
        } else {
            rings = [Array(ops.prefix(8)), Array(ops.dropFirst(8).prefix(5))]
        }
        hit = .none
    }

    func operation(at hit: WheelHit) -> Operation? {
        guard case let .segment(ring, index) = hit, ring < rings.count, index < rings[ring].count else { return nil }
        return rings[ring][index]
    }

    var actionableOperation: Operation? {
        guard isOpen, let operation = operation(at: hit), operation.enabled else { return nil }
        return operation
    }

    func adjacentMode(forward: Bool) -> WheelKind? {
        let modes = WheelKind.allCases
        guard let current = modes.firstIndex(of: kind) else { return nil }
        for distance in 1..<modes.count {
            let index = (current + (forward ? distance : -distance) + modes.count) % modes.count
            if available.contains(modes[index]) { return modes[index] }
        }
        return nil
    }

    func conversionInputCount(for operation: Operation) -> Int {
        files.lazy.filter { !Catalog.isAlready($0, operation.id) }.count
    }

    func setHit(_ new: WheelHit) {
        guard new != hit else { return }
        hit = new
        if case let .segment(ring, index) = new {
            let count = rings[ring].count
            let target = geometry.angles(ring: ring, count: count)[index]
            // Unwrap the angle so the focus spring takes the shortest path across twelve o’clock.
            var delta = (target - focus.angle).truncatingRemainder(dividingBy: 2 * .pi)
            if delta > .pi { delta -= 2 * .pi }
            if delta < -.pi { delta += 2 * .pi }
            focus = WheelFocus(angle: focus.angle + delta, span: geometry.span(ring: ring, count: count), ring: ring)
        }
    }

    func dismiss(committing: Bool = false) {
        didCommit = committing
        isOpen = false
        // Keep the focus visible as the wheel folds back toward the chosen sector.
        if !committing { hit = .none }
    }

    private func loadThumbnail(_ url: URL) {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 96, height: 96),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                   representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let image = rep?.nsImage else { return }
            DispatchQueue.main.async {
                guard let self, self.files.first == url, !self.thumbnails.isEmpty else { return }
                self.thumbnails[0] = image
            }
        }
    }
}

struct WheelFocus: Equatable {
    var angle: Double = 0
    var span: Double = .pi / 4
    var ring: Int = 0
}
