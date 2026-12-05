import CoreAudio
import Foundation
import Darwin
import Observation
import Synchronization

/// Listens to the player's own audio while something showing the cover is on screen,
/// so the cover's light can flare on each beat.
///
/// It uses a Core Audio process tap, which hears just Spotify or Music (not
/// notifications or other apps) and leaves their sound untouched. Nothing is recorded:
/// each buffer becomes a loudness value and is dropped. macOS asks once for permission.
@MainActor
@Observable
final class AudioPulse {
    /// True while the tap is running, so views know whether to animate.
    private(set) var isListening = false

    @ObservationIgnored let meter = PulseMeter()
    @ObservationIgnored private let tap = ProcessTap()
    @ObservationIgnored private var source: MusicSource?
    @ObservationIgnored private var checkTask: Task<Void, Never>?

    /// Starts listening to `source`, or stops with nil.
    func listen(to source: MusicSource?) {
        guard source != self.source else { return }
        self.source = source
        meter.reset()
        checkTask?.cancel()
        if let source {
            tap.start(bundleID: source.bundleID, meter: meter)
            checkTask = Task { [meter] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                // A tap without permission runs fine but delivers only silence.
                if meter.hasHeardSound {
                    Log.media.info("Hearing the music")
                } else {
                    Log.media.error("Only silence so far: is MusicNotch allowed under Screen & System Audio Recording?")
                }
            }
        } else {
            tap.stop()
        }
        isListening = source != nil
    }
}

/// Turns audio buffers into a 0…1 glow that follows the drums. Written from Core
/// Audio's queue, read on every frame.
///
/// It follows the bass, where kicks and big drums live, and measures each moment
/// against the song itself: its usual level counts as dark and its recent loudest
/// hit as full, so a big drum lights up all the way in quiet and loud songs alike.
final class PulseMeter: Sendable {
    private struct State {
        var lowPass1: Float = 0
        var lowPass2: Float = 0
        /// The bass's usual level over the last second or so.
        var floor: Float = 0
        /// The bass's loudest recent hit.
        var peak: Float = 0
        /// Where the latest buffer sits between `floor` and `peak`.
        var target: Float = 0
        var updatedAt: UInt64 = 0
        /// What's on screen, eased toward `target` frame by frame.
        var shown: Double = 0
        var shownAt: UInt64 = 0
    }

    private let state = Mutex(State())

    private static let bassCutoff = 120.0
    private static let silence: Float = 0.002
    /// Rises in about 30 ms so a hit lands with the drum, falls over about 300 ms
    /// so it glows out instead of blinking.
    private static let attack = 0.03
    private static let release = 0.28
    private static let hold: Float = 0.12

    func reset() {
        state.withLock { $0 = State() }
    }

    var hasHeardSound: Bool {
        state.withLock { $0.peak > Self.silence }
    }

    /// Takes one buffer of interleaved float samples.
    func process(_ samples: UnsafeBufferPointer<Float>, channels: Int, sampleRate: Double) {
        let channels = max(1, channels)
        let frames = samples.count / channels
        guard frames > 0, sampleRate > 0 else { return }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let alpha = Float(1 - exp(-2 * .pi * Self.bassCutoff / sampleRate))
        let duration = Float(Double(frames) / sampleRate)

        state.withLock { s in
            // Two low-pass stages keep just the thump, without vocals and hi-hats.
            var low1 = s.lowPass1, low2 = s.lowPass2, sum: Float = 0
            for frame in 0..<frames {
                var x: Float = 0
                for channel in 0..<channels { x += samples[frame * channels + channel] }
                x /= Float(channels)
                low1 += alpha * (x - low1)
                low2 += alpha * (low1 - low2)
                sum += low2 * low2
            }
            guard low1.isFinite, low2.isFinite else {
                s.lowPass1 = 0
                s.lowPass2 = 0
                return
            }
            s.lowPass1 = low1
            s.lowPass2 = low2
            let bass = (sum / Float(frames)).squareRoot()

            s.peak = max(bass, s.peak * exp(-duration / 3))
            s.floor += (bass - s.floor) * (1 - exp(-duration / 1.2))
            let range = s.peak - s.floor
            if s.peak > Self.silence, range > s.peak * 0.05 {
                let drive = min(1, max(0, (bass - s.floor) / range))
                // Small wobbles stay dark; only real hits climb. A hit is held for a
                // moment, since a drum is over before the light could reach full.
                s.target = max(pow(min(1, drive * 1.25), 1.4), s.target * exp(-duration / Self.hold))
            } else {
                s.target = 0
            }
            s.updatedAt = now
        }
    }

    /// How bright the light should be right now, eased so it swells and fades
    /// smoothly at any frame rate.
    func intensity() -> Double {
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        return state.withLock { s in
            func seconds(since time: UInt64) -> Double { Double(now &- time) / 1_000_000_000 }
            // No new audio (paused, or the tap stopped): let the light go out.
            let target = s.updatedAt > 0 && seconds(since: s.updatedAt) < 0.15 ? Double(s.target) : 0
            let elapsed = s.shownAt > 0 ? min(seconds(since: s.shownAt), 0.1) : 0
            let tau = target > s.shown ? Self.attack : Self.release
            s.shown += (target - s.shown) * (1 - exp(-elapsed / tau))
            s.shownAt = now
            return s.shown
        }
    }
}

/// A Core Audio process tap on one app, read through a private aggregate device.
/// Every Core Audio call happens on `queue`, off the main thread: creating the
/// devices takes long enough to stutter the notch opening.
private final class ProcessTap: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.ghalielouahdani.MusicNotch.tap", qos: .userInitiated)
    private let ioQueue = DispatchQueue(label: "com.ghalielouahdani.MusicNotch.tap-io", qos: .userInteractive)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?

    func start(bundleID: String, meter: PulseMeter) {
        queue.async { [self] in
            tearDown()
            do {
                try setUp(bundleID: bundleID, meter: meter)
                Log.media.info("Listening to \(bundleID, privacy: .public)")
            } catch {
                Log.media.error("Couldn't listen to \(bundleID, privacy: .public): \(error.localizedDescription, privacy: .public)")
                tearDown()
            }
        }
    }

    func stop() {
        queue.async { [self] in tearDown() }
    }

    private func setUp(bundleID: String, meter: PulseMeter) throws {
        // Spotify plays through helper processes too, so match every process of the app.
        let processes = Self.audioProcesses().filter { Self.bundleID(of: $0)?.hasPrefix(bundleID) == true }
        let description = processes.isEmpty
            // Not in Core Audio's list yet: hear everything, which is mostly the song.
            ? CATapDescription(stereoGlobalTapButExcludeProcesses: [])
            : CATapDescription(stereoMixdownOfProcesses: processes)
        description.name = "MusicNotch"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        try check(AudioHardwareCreateProcessTap(description, &tapID), "create the tap")
        var format = AudioStreamBasicDescription()
        try check(Self.read(tapID, kAudioTapPropertyFormat, into: &format), "read the tap format")
        guard format.mFormatID == kAudioFormatLinearPCM, format.mFormatFlags & kAudioFormatFlagIsFloat != 0 else {
            throw TapError(message: "unexpected tap format")
        }

        var outputID = AudioObjectID(kAudioObjectUnknown)
        try check(Self.read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultSystemOutputDevice, into: &outputID),
                  "find the output device")
        guard let outputUID = Self.string(of: outputID, kAudioDevicePropertyDeviceUID) else {
            throw TapError(message: "no output device")
        }

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MusicNotch Listener",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "create the listener device")

        let sampleRate = format.mSampleRate
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) { _, input, _, _, _ in
            let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            guard let buffer = buffers.first, let data = buffer.mData else { return }
            let samples = UnsafeBufferPointer(
                start: data.assumingMemoryBound(to: Float.self),
                count: Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            )
            meter.process(samples, channels: Int(buffer.mNumberChannels), sampleRate: sampleRate)
        }, "listen")
        try check(AudioDeviceStart(aggregateID, procID), "start listening")
    }

    private func tearDown() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    // MARK: Core Audio helpers

    private struct TapError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private func check(_ status: OSStatus, _ action: String) throws {
        guard status == noErr else { throw TapError(message: "couldn't \(action) (\(status))") }
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    private static func read<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, into value: inout T) -> OSStatus {
        var address = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) { AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0) }
    }

    private static func string(of object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var value: Unmanaged<CFString>?
        guard read(object, selector, into: &value) == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private static func bundleID(of process: AudioObjectID) -> String? {
        string(of: process, kAudioProcessPropertyBundleID)
    }

    /// Every process Core Audio knows about, which is those that have played or recorded sound.
    private static func audioProcesses() -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }
}
