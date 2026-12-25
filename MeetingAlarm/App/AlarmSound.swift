import AVFoundation
import Foundation
#if os(iOS)
import ActivityKit
#endif

/// How loud alarms are on this device. iOS plays them at its own alarm volume
/// and gives apps no say in it, so Low and Medium are quieter copies of the
/// sounds there. The Mac app plays its sound itself, at these same levels.
enum AlarmVolume: String, CaseIterable, Identifiable {
    case low, medium, high

    var id: String { rawValue }

    var name: String { rawValue.capitalized }

    /// The same numbers as in tools/generate_sounds.py. Low is well below
    /// Medium because half the amplitude sounds only a little quieter.
    var gain: Float {
        switch self {
        case .low: 0.4
        case .medium: 0.75
        case .high: 1
        }
    }
}

/// Alarm sounds (FR-19): the system's own, plus tones synthesised by
/// tools/generate_sounds.py. The raw value is stored in settings and is
/// the bundled file's name.
enum AlarmSound: String, CaseIterable, Identifiable {
    case system = "default"
    case chime, marimba, beacon, pulse

    var id: String { rawValue }

    var name: String {
        switch self {
        case .system: "\(deviceName) alarm"
        case .chime: "Chime"
        case .marimba: "Marimba"
        case .beacon: "Beacon"
        case .pulse: "Pulse"
        }
    }

    /// The Mac has no system alarm sound, so it starts with a bundled one.
    #if os(macOS)
    static let choices: [AlarmSound] = [.chime, .marimba, .beacon, .pulse]
    static let standard = AlarmSound.chime
    #else
    static let choices = allCases
    static let standard = AlarmSound.system
    #endif

    /// Whether `AlarmVolume` changes it: the system sound only comes at the
    /// system's own volume.
    var hasVolume: Bool { self != .system }

    /// nil for the system sound, which apps can neither read nor play.
    var fileURL: URL? {
        self == .system ? nil : Bundle.main.url(forResource: rawValue, withExtension: "caf")
    }

    /// Names one file, so it is part of the alarm's identity: another volume
    /// replaces the alarms that are set.
    func soundID(at volume: AlarmVolume) -> String {
        hasVolume && volume != .high ? "\(rawValue)-\(volume.rawValue)" : rawValue
    }

    #if os(iOS)
    /// A missing file falls back to the system sound: never a silent alarm.
    static func alertSound(id: String) -> AlertConfiguration.AlertSound {
        Bundle.main.url(forResource: id, withExtension: "caf") == nil ? .default : .named("\(id).caf")
    }
    #endif
}

/// Plays a few seconds of a sound so the user can choose.
@MainActor
final class SoundPreview: ObservableObject {
    private var player: AVAudioPlayer?

    /// The volume is a share of the device's own.
    static func player(for url: URL, volume: AlarmVolume) -> AVAudioPlayer? {
        let player = try? AVAudioPlayer(contentsOf: url)
        player?.volume = volume.gain
        return player
    }

    func play(_ sound: AlarmSound, volume: AlarmVolume) {
        stop()
        guard let url = sound.fileURL else { return }
        #if os(iOS)
        // Audible even with the Silent switch on, as the alarm will be.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
        #endif
        player = Self.player(for: url, volume: volume)
        player?.play()
        let current = player
        Task {
            try? await Task.sleep(for: .seconds(3))
            current?.setVolume(0, fadeDuration: 1)
            try? await Task.sleep(for: .seconds(1))
            if current === player { stop() }
        }
    }

    func stop() {
        guard player != nil else { return }
        player?.stop()
        player = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}
