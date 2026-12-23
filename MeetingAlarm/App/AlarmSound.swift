import AVFoundation
import Foundation
#if os(iOS)
import ActivityKit
#endif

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

    /// nil for the system sound, which apps can neither read nor play.
    var fileURL: URL? {
        self == .system ? nil : Bundle.main.url(forResource: rawValue, withExtension: "caf")
    }

    #if os(iOS)
    /// A missing file falls back to the system sound: never a silent alarm.
    var alertSound: AlertConfiguration.AlertSound {
        fileURL == nil ? .default : .named("\(rawValue).caf")
    }
    #endif
}

/// Plays a few seconds of a sound so the user can choose.
@MainActor
final class SoundPreview: ObservableObject {
    private var player: AVAudioPlayer?

    func play(_ sound: AlarmSound) {
        stop()
        guard let url = sound.fileURL else { return }
        #if os(iOS)
        // Audible even with the Silent switch on, as the alarm will be.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .duckOthers)
        #endif
        player = try? AVAudioPlayer(contentsOf: url)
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
