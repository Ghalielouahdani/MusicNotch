import AppKit

/// SkyLight is private to macOS. Isolate it to these two non-key panels and
/// fail closed if it becomes unavailable. No login or keyboard handling here.
/// Space API reference: https://github.com/Lakr233/SkyLightWindow
@MainActor
final class LockSpace {
    private typealias Connection = @convention(c) () -> Int32
    private typealias Create = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias Show = @convention(c) (Int32, CFArray) -> Void
    private typealias Attach = @convention(c) (Int32, UInt64, CFArray, Int32) -> Void
    private typealias Spaces = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?

    static let shared = LockSpace()
    private let connection: Int32
    private let space: UInt64
    private let attach: Attach
    private let spaces: Spaces

    private init?() {
        guard let library = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let main = dlsym(library, "SLSMainConnectionID"),
              let create = dlsym(library, "SLSSpaceCreate"),
              let level = dlsym(library, "SLSSpaceSetAbsoluteLevel"),
              let show = dlsym(library, "SLSShowSpaces"),
              let query = dlsym(library, "SLSCopySpacesForWindows"),
              let add = dlsym(library, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        connection = unsafeBitCast(main, to: Connection.self)()
        space = unsafeBitCast(create, to: Create.self)(connection, 1, 0)
        spaces = unsafeBitCast(query, to: Spaces.self)
        attach = unsafeBitCast(add, to: Attach.self)
        // Notification layer at screen lock. Reuse the same space across lock cycles.
        guard space != 0,
              unsafeBitCast(level, to: SetLevel.self)(connection, space, 400) == 0 else { return nil }
        unsafeBitCast(show, to: Show.self)(connection, [NSNumber(value: space)] as CFArray)
    }

    func present(_ panels: [LockPanel]) -> Bool {
        let ids = panels.map { NSNumber(value: $0.windowNumber) }
        attach(connection, space, ids as CFArray, 7)
        panels.forEach { $0.orderFrontRegardless() }
        // Include system spaces when verifying both windows, not just desktop spaces.
        return ids.allSatisfy { id in
            let list = spaces(connection, 15, [id] as CFArray)?.takeRetainedValue() as? [NSNumber]
            return list?.contains(NSNumber(value: space)) == true
        }
    }
}

final class LockPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init(frame: CGRect, background: Bool) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        hidesOnDeactivate = false
        isMovable = false
        isOpaque = false
        hasShadow = false
        backgroundColor = .clear
        ignoresMouseEvents = background
        canBecomeVisibleWithoutLogin = true
        level = .init(rawValue: NSWindow.Level.screenSaver.rawValue + (background ? 1 : 2))
        collectionBehavior = [.stationary, .ignoresCycle, .fullScreenAuxiliary]
    }
}
