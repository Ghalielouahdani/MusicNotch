import AppKit
import SwiftUI

@MainActor
final class LockPlayerController: NSObject {
    let nowPlaying: NowPlayingController
    let settings: AppSettings
    let lyrics: LyricsController
    var visibilityChanged: () -> Void = {}
    private var controls: LockPanel?
    private var backdrop: LockPanel?
    private var locked = false
    private var playingAtSleep = false
    private var mode: LockMode = .compact
    private var shrinkTask: Task<Void, Never>?
    private var revealTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    var isVisible: Bool { controls != nil }
    var showsLyrics: Bool { isVisible && mode == .lyrics }

    init(nowPlaying: NowPlayingController, settings: AppSettings, lyrics: LyricsController) {
        self.nowPlaying = nowPlaying
        self.settings = settings
        self.lyrics = lyrics
    }

    func start() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            workspace.addObserver(self, selector: #selector(sleep), name: name, object: nil)
        }
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            workspace.addObserver(self, selector: #selector(wake), name: name, object: nil)
        }
        workspace.addObserver(self, selector: #selector(unlock), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        let session = DistributedNotificationCenter.default()
        session.addObserver(self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"),
                            object: nil, suspensionBehavior: .deliverImmediately)
        session.addObserver(self, selector: #selector(unlock), name: .init("com.apple.screenIsUnlocked"),
                            object: nil, suspensionBehavior: .deliverImmediately)
        NotificationCenter.default.addObserver(self, selector: #selector(reposition),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func sleep() {
        if !locked { playingAtSleep = playingAtSleep || nowPlaying.isPlaying }
    }

    @objc private func wake() {
        nowPlaying.scheduleRefresh()
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self,
                  let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return }
            if session["CGSSessionScreenIsLocked"] as? Bool == true {
                lock()
                reposition()
            } else {
                unlock()
            }
        }
    }

    @objc private func lock() {
        locked = true
        refresh()
    }

    @objc func unlock() {
        wakeTask?.cancel()
        playingAtSleep = false
        locked = false
        dismiss()
    }

    func refresh() {
        guard locked, settings.sleepWallpaper, nowPlaying.track != nil else {
            dismiss()
            return
        }
        // After a pause on the card keep it available to resume playback.
        guard !isVisible, nowPlaying.isPlaying || playingAtSleep,
              let screen = NotchGeometry.preferredScreen else { return }
        playingAtSleep = false
        mode = settings.lyricsOnNextLock ? .lyrics : .compact
        let wash = LockPanel(frame: screen.frame, background: true)
        let player = LockPanel(frame: frame(on: screen), background: false)
        controls = player
        backdrop = wash
        let view = LockBackground(nowPlaying: nowPlaying)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        wash.contentView = host
        wash.alphaValue = mode == .compact ? 0 : 1
        reposition()
        guard LockSpace.shared?.present([wash, player]) == true else {
            Log.media.error("The lock screen player could not be displayed.")
            unlock()
            return
        }
        Log.media.info("Lock player shown")
        settings.lyricsOnNextLock = false
        watchForUnlockIntent()
        visibilityChanged()
    }

    private func frame(on screen: NSScreen) -> CGRect {
        let scale = mode.scale(in: screen.frame.size)
        let width = mode.size.width * scale
        let height = mode.size.height * scale
        let bottom = mode == .lyrics ? screen.frame.midY - height / 2 : screen.frame.minY + screen.frame.height * 0.19
        return CGRect(x: screen.frame.midX - width / 2, y: bottom, width: width, height: height).integral
    }

    @objc private func reposition() {
        guard let controls, let screen = NotchGeometry.preferredScreen else { return }
        configure(controls, on: screen, rect: frame(on: screen))
    }

    private func configure(_ controls: LockPanel, on screen: NSScreen, rect: CGRect) {
        let scale = mode.scale(in: screen.frame.size)
        let view = LockPlayerView(nowPlaying: nowPlaying, lyrics: lyrics, mode: mode) { [weak self] newMode in
            self?.change(to: newMode)
        }
        .scaleEffect(scale)
        .frame(width: mode.size.width * scale, height: mode.size.height * scale)
        .frame(width: rect.width, height: rect.height, alignment: .bottom)
        controls.setFrame(rect, display: false)
        if let host = controls.contentView as? NotchHostingView {
            host.rootView = AnyView(view)
        } else {
            let host = NotchHostingView(rootView: AnyView(view))
            host.sizingOptions = []
            controls.contentView = host
        }
        backdrop?.setFrame(screen.frame, display: true)
    }

    private func change(to newMode: LockMode) {
        guard locked, let controls, let screen = NotchGeometry.preferredScreen else { return }
        shrinkTask?.cancel()
        let shrinking = mode == .cover && newMode == .compact
        mode = newMode
        if shrinking && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            // Keep the artwork in bounds until it has settled into the thumbnail.
            configure(controls, on: screen, rect: controls.frame)
            shrinkTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                self?.reposition()
            }
        } else {
            reposition()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.28
            backdrop?.animator().alphaValue = newMode == .compact ? 0 : 1
        }
        watchForUnlockIntent()
        visibilityChanged()
    }

    /// Return to the small card when the user starts unlocking. Read only
    /// elapsed idle time, never key events, characters, or the password field.
    private func watchForUnlockIntent() {
        revealTask?.cancel()
        guard mode != .compact else { return }
        revealTask = Task { [weak self] in
            let started = ProcessInfo.processInfo.systemUptime
            let initialPointer = NSEvent.mouseLocation
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self, let frame = backdrop?.frame else { return }
                let pointer = NSEvent.mouseLocation
                let nearLogin = pointer != initialPointer && frame.contains(pointer)
                    && abs(pointer.x - frame.midX) < 170 && pointer.y < frame.minY + frame.height * 0.13
                let elapsed = ProcessInfo.processInfo.systemUptime - started
                let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
                if nearLogin || idle < min(elapsed, 1) {
                    change(to: .compact)
                    return
                }
            }
        }
    }

    private func dismiss() {
        guard isVisible else { return }
        shrinkTask?.cancel()
        revealTask?.cancel()
        Log.media.info("Lock player hidden")
        controls?.orderOut(nil)
        backdrop?.orderOut(nil)
        controls = nil
        backdrop = nil
        visibilityChanged()
    }
}

struct LockPreview: View {
    let player: LockPlayerController
    @State var mode: LockMode

    var body: some View {
        let scale: CGFloat = mode == .lyrics ? 0.5 : 0.78
        ZStack(alignment: .bottom) {
            if mode == .compact {
                AlbumWash(nowPlaying: player.nowPlaying)
            } else {
                LockBackground(nowPlaying: player.nowPlaying)
            }
            if player.nowPlaying.track != nil {
                LockPlayerView(nowPlaying: player.nowPlaying, lyrics: player.lyrics, mode: mode) { next in
                    mode = next
                    player.settings.lyricsOnNextLock = next == .lyrics
                }
                .scaleEffect(scale)
                .frame(width: mode.size.width * scale, height: mode.size.height * scale)
                .padding(.bottom, mode == .lyrics ? 70 : 24)
            }
        }
        .frame(width: mode == .lyrics ? 760 : 438, height: mode == .lyrics ? 490 : 574)
        .clipped()
    }
}
