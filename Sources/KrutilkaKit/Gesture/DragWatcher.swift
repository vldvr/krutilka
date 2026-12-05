import AppKit
import Carbon.HIToolbox

/// A recognized key press can arrive before the drag pasteboard supplies the files.
struct DragModifiers {
    let firstEventTime: TimeInterval
    private var lastFlags: NSEvent.ModifierFlags
    private var pendingWheel: WheelKind?

    init(firstEventTime: TimeInterval, initialFlags: NSEvent.ModifierFlags, heldWheel: WheelKind? = nil) {
        self.firstEventTime = firstEventTime
        lastFlags = initialFlags
        pendingWheel = heldWheel
    }

    /// AppKit can deliver mouse-down after a drag or modifier event from the same press.
    func isFollowedByNewPress(at timestamp: TimeInterval) -> Bool { timestamp > firstEventTime }

    mutating func observeKey(_ key: NSEvent.ModifierFlags, in flags: NSEvent.ModifierFlags,
                            wheelFor: (NSEvent.ModifierFlags) -> WheelKind?) {
        defer { lastFlags = flags }
        if flags.contains(key), !lastFlags.contains(key), let wheel = wheelFor(flags) {
            pendingWheel = wheel
        }
    }

    mutating func observe(_ flags: NSEvent.ModifierFlags, wheelFor: (NSEvent.ModifierFlags) -> WheelKind?) {
        defer { lastFlags = flags }
        if !flags.subtracting(lastFlags).isEmpty, let wheel = wheelFor(flags) {
            pendingWheel = wheel
        }
    }

    mutating func takeWheel() -> WheelKind? {
        defer { pendingWheel = nil }
        return pendingWheel
    }
}

/// Notices file drags and modifier taps without Accessibility permission. When global
/// modifier events are unavailable, the timer samples the current modifier state.
@MainActor
final class DragWatcher {
    var onWheel: ((WheelKind, [URL]) -> Void)?
    var onDragEnded: (() -> Void)?

    private var monitors: [Any] = []
    private var timer: Timer?
    private let pasteboard = NSPasteboard(name: .drag)
    // Keep the last known generation. A delayed mouse-down callback can already see the new file URLs.
    private var lastDragChangeCount = 0
    private var files: [URL]?
    private var modifiers: DragModifiers?

    func start() {
        lastDragChangeCount = pasteboard.changeCount
        let mouseEvents: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        let mouse = NSEvent.addGlobalMonitorForEvents(matching: mouseEvents) { [weak self] event in
            MainActor.assumeIsolated { self?.mouseEvent(event) }
        }
        let localMouse = NSEvent.addLocalMonitorForEvents(matching: mouseEvents) { [weak self] event in
            MainActor.assumeIsolated { self?.mouseEvent(event) }
            return event
        }
        let flags = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated { self?.flagsChanged(event) }
        }
        let localFlags = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
                MainActor.assumeIsolated { self?.flagsChanged(event) }
            return event
        }
        monitors = [mouse, localMouse, flags, localFlags].compactMap { $0 }
        DebugLog.write("watcher started, mouse monitor: \(mouse != nil), flags monitor: \(flags != nil)")
    }

    private func mouseEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            guard NSEvent.pressedMouseButtons & 1 == 1 else { return }
            if let modifiers {
                guard modifiers.isFollowedByNewPress(at: event.timestamp) else { return }
                // The old mouse-up was missed. The pasteboard may already hold the new drag.
                finish(refreshBaseline: false)
            }
            let flags = KeyCombo(event.modifierFlags).flags
            let prefs = Prefs.shared
            let heldWheel: WheelKind? = prefs.openOnShiftHeld && prefs.wheel(for: flags) == .convert ? .convert : nil
            begin(DragModifiers(firstEventTime: event.timestamp, initialFlags: flags, heldWheel: heldWheel))
        case .leftMouseDragged:
            guard NSEvent.pressedMouseButtons & 1 == 1 else { return }
            if modifiers == nil {
                // A native drag may already own the pasteboard when we first see it.
                begin(DragModifiers(firstEventTime: event.timestamp, initialFlags: []))
                update(flags: event.modifierFlags)
            }
            update(flags: NSEvent.modifierFlags)
        case .leftMouseUp:
            guard let modifiers, event.timestamp >= modifiers.firstEventTime else { return }
            finish()
        default:
            break
        }
    }

    private func flagsChanged(_ event: NSEvent) {
        guard NSEvent.pressedMouseButtons & 1 == 1 else { return }
        let flags = KeyCombo(event.modifierFlags).flags
        let changedKey: NSEvent.ModifierFlags
        switch Int(event.keyCode) {
        case kVK_Shift, kVK_RightShift: changedKey = .shift
        case kVK_Option, kVK_RightOption: changedKey = .option
        case kVK_Control, kVK_RightControl: changedKey = .control
        case kVK_Command, kVK_RightCommand: changedKey = .command
        default: return
        }
        if modifiers == nil {
            begin(DragModifiers(firstEventTime: event.timestamp, initialFlags: flags.subtracting(changedKey)))
        }
        guard let modifiers, event.timestamp >= modifiers.firstEventTime else { return }
        self.modifiers?.observeKey(changedKey, in: flags, wheelFor: Prefs.shared.wheel(for:))
        openPendingWheel()
    }

    private func begin(_ modifiers: DragModifiers) {
        self.modifiers = modifiers
        DebugLog.write("watching mouse press, pasteboard baseline=\(lastDragChangeCount)")
        // The global keyboard monitor can be unavailable. Sample short taps while the button is down.
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.update(flags: NSEvent.modifierFlags) }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func update(flags: NSEvent.ModifierFlags) {
        guard modifiers != nil else { return }
        guard NSEvent.pressedMouseButtons & 1 == 1 else { finish(); return }
        modifiers?.observe(KeyCombo(flags).flags, wheelFor: Prefs.shared.wheel(for:))
        openPendingWheel()
    }

    private func openPendingWheel() {
        let changeCount = files == nil ? pasteboard.changeCount : lastDragChangeCount
        if changeCount != lastDragChangeCount {
            let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                              options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            // The source can clear the pasteboard before it publishes its URLs.
            if !urls.isEmpty {
                files = urls
                lastDragChangeCount = changeCount
                DebugLog.write("drag detected, \(urls.count) files")
            }
        }
        guard let files, let kind = modifiers?.takeWheel() else { return }
        DebugLog.write("open wheel \(kind.rawValue)")
        onWheel?(kind, files)
    }

    private func finish(refreshBaseline: Bool = true) {
        if refreshBaseline { lastDragChangeCount = pasteboard.changeCount }
        timer?.invalidate()
        timer = nil
        modifiers = nil
        let hadFiles = files != nil
        files = nil
        if hadFiles { onDragEnded?() }
    }
}
