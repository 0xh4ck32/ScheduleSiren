import Foundation

/// The iPhone and the Watch ring an alarm; the Mac shows an alert.
func wording(_ alarm: String, mac alert: String) -> String {
    #if os(macOS)
    alert
    #else
    alarm
    #endif
}

let alarmNoun = wording("alarm", mac: "alert")

/// The device in texts that name it. iPadOS picks the iPad values in
/// Info.plist, which also works outside the main actor.
#if os(macOS)
let deviceName = "Mac"
#elseif os(iOS)
let deviceName = Bundle.main.object(forInfoDictionaryKey: "MADeviceName") as? String ?? "iPhone"
#endif

/// Also the address in the App Store listing, which App Review requires in the app too.
let privacyPolicyURL = URL(string: "https://0xh4ck32.github.io/ScheduleSiren/privacy/")!
