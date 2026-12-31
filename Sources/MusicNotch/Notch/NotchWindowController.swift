import AppKit
import SwiftUI

/// A borderless panel that floats over the menu bar and takes focus only while
/// the playlist search is open. Being non-activating, it gets the typing without
/// pulling the app in front of the one you're using.
@MainActor
final class NotchPanel: NSPanel {
    init() {
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        level = .mainMenu + 3
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        appearance = NSAppearance(named: .darkAqua)
        ignoresMouseEvents = true
    }

    var acceptsTyping = false

    override var canBecomeKey: Bool { acceptsTyping }
    override var canBecomeMain: Bool { false }
}

/// Lets the first click land on a button even though the panel is never key.
/// (Not generic: a generic NSHostingView subclass crashes the Swift 6.3 optimizer.)
@MainActor
final class NotchHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Positions the panel over the notch and turns pointer movement into
/// closed → peek → open → closed.
@MainActor
final class NotchWindowController {
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?

    private let model: NotchViewModel
    private let panel = NotchPanel()
    private let pinnedOpen: Bool
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var trackingTimer: Timer?
    private var dwellTask: Task<Void, Never>?
    private var outsideSince: Date?

    /// Space around the open notch for its shadow.
    private static let shadowInset: CGFloat = 40
    /// The least time the pointer spends on the notch before it opens.
    private static let dwell: Duration = .milliseconds(120)
    /// How often the pointer's speed is measured while it's on the notch.
    private static let speedSample: Duration = .milliseconds(60)
    /// Points per second. Anything faster is just passing by, so it doesn't wake the notch.
    private static let passingSpeed: CGFloat = 250
    /// Forgives a pointer that slips out of the open notch for a moment.
    private static let closeGrace: TimeInterval = 0.22

    init(model: NotchViewModel, rootView: some View, pinnedOpen: Bool = false) {
        self.model = model
        self.pinnedOpen = pinnedOpen

        let hosting = NotchHostingView(rootView: AnyView(rootView))
        hosting.sizingOptions = []
        panel.contentView = hosting

        reposition()
        panel.orderFrontRegardless()
        installMonitors()

        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.panel.orderFrontRegardless() }
        })

        if pinnedOpen { open() }
        observeSearch()
    }

    func close() {
        guard model.state != .closed, !pinnedOpen else { return }
        cancelDwell()
        stopTracking()
        model.isSearching = false
        model.searchQuery = ""
        panel.ignoresMouseEvents = true
        setState(.closed)
        onClose?()
    }

    // MARK: Search

    private func observeSearch() {
        withObservationTracking {
            _ = model.isSearching
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.searchChanged()
                self?.observeSearch()
            }
        }
    }

    private func searchChanged() {
        panel.acceptsTyping = model.isSearching
        if model.isSearching {
            panel.makeKey()
        } else if panel.isKeyWindow {
            panel.resignKey()
        }
    }

    // MARK: Layout

    private func reposition() {
        guard let screen = NotchGeometry.preferredScreen else { return }
        let geometry = NotchGeometry(screen: screen)
        if model.geometry != geometry { model.geometry = geometry }

        let size = CGSize(
            width: NotchViewModel.openWidth + Self.shadowInset * 2,
            height: model.openSize.height + Self.shadowInset
        )
        let frame = CGRect(
            x: screen.frame.midX - size.width / 2,
            y: screen.frame.maxY - size.height,
            width: size.width,
            height: size.height
        )
        panel.setFrame(frame, display: true)
    }

    /// The area that wakes the notch: the notch itself and a little below it.
    private var hotZone: CGRect {
        let frame = model.geometry.screenFrame
        let width = model.closedSize.width + 16
        let height = model.notchSize.height + 8
        return CGRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height + 1)
    }

    private var openZone: CGRect {
        let frame = model.geometry.screenFrame
        let width = model.openSize.width + 16
        let height = model.openSize.height + 14
        return CGRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height + 1)
    }

    // MARK: Pointer

    private func installMonitors() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved() }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func pointerMoved() {
        guard model.state != .open else { return }
        if hotZone.contains(NSEvent.mouseLocation) {
            if dwellTask == nil { waitForPointerToSettle() }
        } else {
            cancelDwell()
            setState(.closed)
        }
    }

    /// Peeks once the pointer slows down on the notch, and opens if it's still
    /// slow after the dwell. A pointer sweeping across never triggers either.
    private func waitForPointerToSettle() {
        dwellTask = Task { [weak self] in
            let clock = ContinuousClock()
            let entered = clock.now
            var lastTime = entered
            var lastLocation = NSEvent.mouseLocation
            while true {
                try? await Task.sleep(for: Self.speedSample)
                guard !Task.isCancelled, let self else { return }
                let now = clock.now
                let location = NSEvent.mouseLocation
                guard self.hotZone.contains(location) else {
                    self.cancelDwell()
                    self.setState(.closed)
                    return
                }
                let distance = hypot(location.x - lastLocation.x, location.y - lastLocation.y)
                let isSettled = distance / ((now - lastTime) / .seconds(1)) < Self.passingSpeed
                if isSettled, now - entered >= Self.dwell {
                    self.open()
                    return
                }
                if isSettled { self.setState(.peek) }
                lastTime = now
                lastLocation = location
            }
        }
    }

    private func cancelDwell() {
        dwellTask?.cancel()
        dwellTask = nil
    }

    private func open() {
        guard model.state != .open else { return }
        cancelDwell()
        panel.ignoresMouseEvents = false
        setState(.open)
        startTracking()
        onOpen?()
    }

    /// While open, sample the pointer directly: once it's over our own panel,
    /// mouse-moved events may not reach the global monitor.
    private func startTracking() {
        outsideSince = nil
        trackingTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackOpenPointer() }
        }
        RunLoop.main.add(timer, forMode: .common)
        trackingTimer = timer
    }

    private func stopTracking() {
        trackingTimer?.invalidate()
        trackingTimer = nil
    }

    private func trackOpenPointer() {
        let dragging = NSEvent.pressedMouseButtons & 1 != 0
        if openZone.contains(NSEvent.mouseLocation) || dragging || pinnedOpen {
            outsideSince = nil
            return
        }
        let since = outsideSince ?? Date()
        outsideSince = since
        if Date().timeIntervalSince(since) >= Self.closeGrace { close() }
    }

    private func setState(_ state: NotchViewModel.State) {
        guard model.state != state else { return }
        let animation: Animation = if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            .easeOut(duration: 0.18)
        } else {
            switch state {
            // Grows out of the notch with a whisper of overshoot, settles back without one.
            case .open: .spring(response: 0.42, dampingFraction: 0.86)
            case .peek: .spring(response: 0.3, dampingFraction: 0.9)
            case .closed: .spring(response: 0.36, dampingFraction: 1)
            }
        }
        withAnimation(animation) { model.state = state }
    }
}
