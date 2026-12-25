import AppKit
import AVFoundation
import MeetingAlarmCore
import SwiftUI

/// Covers the displays with the alert, over full-screen apps, and plays the
/// sound (MR-03).
@MainActor
final class AlertPresenter {
    /// The alert itself stays until it is answered; its sound does not.
    private static let soundLength: TimeInterval = 60

    private var panels: [AlertPanel] = []
    private var player: AVAudioPlayer?
    private var silence: Task<Void, Never>?

    func show(_ content: AnyView?, on displays: AlertDisplays) {
        guard let content else {
            panels.forEach { $0.close() }
            panels = []
            stopSound()
            return
        }
        let all = NSScreen.screens.map(\.frame)
        let current = Self.frames(for: .current, of: all, pointer: NSEvent.mouseLocation, main: NSScreen.main?.frame).first
        let frames = Self.frames(for: displays, of: all, pointer: NSEvent.mouseLocation, main: NSScreen.main?.frame)
        // The content follows the alerts by itself; only new displays need
        // new panels.
        guard panels.map(\.frame) != frames else {
            panels.forEach { $0.orderFrontRegardless() }
            return
        }
        panels.forEach { $0.close() }
        panels = frames.map { AlertPanel(frame: $0, content: content) }
        panels.forEach { $0.orderFrontRegardless() }
        (panels.first { $0.frame == current } ?? panels.first)?.makeKey()
    }

    /// The display in use is the one with the pointer.
    static func frames(for displays: AlertDisplays, of all: [NSRect], pointer: NSPoint, main: NSRect?) -> [NSRect] {
        guard displays == .current else { return all }
        return [all.first { NSMouseInRect(pointer, $0, false) } ?? main ?? all.first].compactMap(\.self)
    }

    static func player(for url: URL, volume: AlarmVolume) -> AVAudioPlayer? {
        let player = SoundPreview.player(for: url, volume: volume)
        player?.numberOfLoops = -1
        return player
    }

    func playSound(_ sound: AlarmSound, volume: AlarmVolume) {
        stopSound()
        guard !MacEnvironment.isMuted else { return }
        player = sound.fileURL.flatMap { Self.player(for: $0, volume: volume) }
        if player?.play() != true { NSSound.beep() } // never a silent alert
        silence = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.soundLength))
            if !Task.isCancelled { self?.stopSound() }
        }
    }

    private func stopSound() {
        silence?.cancel()
        player?.stop()
        player = nil
    }
}

private final class AlertPanel: NSPanel {
    init(frame: NSRect, content: AnyView) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        animationBehavior = .none
        let view = NSHostingView(rootView: content)
        view.sizingOptions = []
        contentView = view
        setFrame(frame, display: true)
    }

    override var canBecomeKey: Bool { true }
    /// What the user was typing when the alert came up goes nowhere.
    override func keyDown(with event: NSEvent) {}
}
