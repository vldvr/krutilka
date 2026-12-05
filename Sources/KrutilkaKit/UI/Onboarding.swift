import AppKit
import SwiftUI

@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 808, height: 486),
                             styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.contentViewController = NSHostingController(rootView: OnboardingView(close: { [weak w] in w?.close() }))
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        Prefs.shared.onboardingDone = true
        window = nil
    }
}

enum PracticeFile {
    static var folder: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Krutilka/Practice", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// A picture drawn here, so the practice file is ours and always exists.
    static func make() -> URL {
        let url = folder.appendingPathComponent(tr("Practice picture")).appendingPathExtension("png")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        let size = 900
        guard let ctx = CGContext(data: nil, width: size, height: size * 2 / 3, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return url }
        let w = CGFloat(size), h = CGFloat(size * 2 / 3)
        let colors = [NSColor(hex: 0x0B7366).cgColor, NSColor(hex: 0x9AD9CC).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: w, y: h), options: [])
        }
        ctx.setFillColor(NSColor(white: 1, alpha: 0.92).cgColor)
        ctx.fillEllipse(in: CGRect(x: w / 2 - 150, y: h / 2 - 150, width: 300, height: 300))
        ctx.setStrokeColor(NSColor(hex: 0x0B7366).cgColor)
        ctx.setLineWidth(22)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: w / 2, y: h / 2))
        ctx.addLine(to: CGPoint(x: w / 2 + 80, y: h / 2 + 80))
        ctx.strokePath()
        if let image = ctx.makeImage(), let data = ImageEngine.encode(image, uti: "public.png", quality: nil) {
            try? data.write(to: url)
        }
        return url
    }
}

struct OnboardingView: View {
    var close: () -> Void
    @ObservedObject var prefs = Prefs.shared
    @State private var practice = PracticeFile.make()
    @State private var selected = WheelKind.convert
    @StateObject private var demonstration = WheelModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            sample
                .frame(width: 352)
                .frame(maxHeight: .infinity)
                .background(LinearGradient(
                    colors: [Color(nsColor: NSColor(hex: 0x30414F)), Color(nsColor: NSColor(hex: 0x131C25))],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .environment(\.colorScheme, .dark)
            explanation
                .padding(.horizontal, 36)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
        .frame(width: 808, height: 486)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            guard demonstration.files.isEmpty else { return }
            demonstration.geometry = WheelGeometry(scale: 0.77)
            demonstration.load(files: [practice], kind: selected)
            demonstrate(selected)
            demonstration.isOpen = true
        }
    }

    private var sample: some View {
        VStack(spacing: 21) {
            WheelView(model: demonstration)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            HStack(spacing: 10) {
                Image(nsImage: NSImage(contentsOf: practice) ?? NSWorkspace.shared.icon(forFile: practice.path))
                    .resizable().aspectRatio(contentMode: .fit)
                    .frame(width: 38, height: 32)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .onDrag { NSItemProvider(contentsOf: practice) ?? NSItemProvider() }
                    .help(Text("Drag me"))
                    .accessibilityHidden(true)
                Text(practice.lastPathComponent).font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .minimumScaleFactor(0.82)
                Spacer(minLength: 4)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([practice]) }
                    .controlSize(.small)
                    .buttonStyle(.bordered)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(LensColor.chamber, in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.18), lineWidth: 1) }
            .padding(.horizontal, 26)
        }
        .padding(.top, 16)
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Work with files in Finder").font(.system(size: 27, weight: .bold))
                Text(trf("Start dragging the sample in Finder. Tap %@, then drop it on %@.",
                         prefs.key(for: selected).glyphs, targetTitle))
                    .font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: Theme.textMuted))
                    .frame(minHeight: 34, alignment: .topLeading)
            }
            VStack(spacing: 5) {
                scenario(.convert, title: "Save as JPG", symbol: "photo", result: "A copy in JPG")
                scenario(.tools, title: "Compress", symbol: "arrow.down.right.and.arrow.up.left", result: "A compressed copy")
                scenario(.actions, title: "Copy path", symbol: "link", result: "The file path in the clipboard")
            }
            HStack(spacing: 12) {
                if prefs.hotkeyEnabled {
                    Text(trf("Without the mouse: select files in Finder and press %@.", HotKey.Preset.named(prefs.hotkeyPreset).label))
                        .font(.system(size: 11))
                        .foregroundStyle(Color(nsColor: Theme.textMuted))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Done", action: close)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.top, 16)
    }

    private var targetTitle: String {
        switch selected {
        case .convert: return "JPG"
        case .tools: return tr("Compress")
        case .actions: return tr("Copy path")
        }
    }

    private func demonstrate(_ kind: WheelKind) {
        demonstration.show(kind)
        let targetID: String
        switch kind {
        case .convert: targetID = "jpeg"
        case .tools: targetID = "compress"
        case .actions: targetID = "path"
        }
        for (ring, operations) in demonstration.rings.enumerated() {
            if let index = operations.firstIndex(where: { $0.id == targetID }) {
                demonstration.setHit(.segment(ring: ring, index: index))
                break
            }
        }
    }

    private func scenario(_ kind: WheelKind, title: LocalizedStringKey, symbol: String,
                          result: LocalizedStringKey) -> some View {
        let active = selected == kind
        let border = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) { selected = kind }
            demonstrate(kind)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 22)
                    .foregroundStyle(active ? Theme.mark : Color(nsColor: Theme.textMuted))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(result).font(.system(size: 11)).foregroundStyle(Color(nsColor: Theme.textMuted))
                }
                Spacer()
                Text(prefs.key(for: kind).glyphs)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(active ? Theme.mark : Color(nsColor: Theme.text))
                    .padding(.horizontal, 7)
                    .frame(minWidth: 32, minHeight: 28)
                    .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(.horizontal, 11)
            .frame(minHeight: 50)
            .background(active ? Theme.mark.opacity(0.09) : .clear, in: border)
            .overlay(border.strokeBorder(active ? Theme.mark.opacity(0.38) : .clear, lineWidth: 1))
            .contentShape(border)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
