import Foundation
#if os(macOS)
import Security
#endif

/// Where this copy of the app came from, so that Sentry shows test builds
/// apart from customers' copies (docs/SENTRY.md). The values are Sentry's
/// environment names.
enum InstallSource: String {
    /// Put on the device from Xcode or with devicectl.
    case direct = "direct-install"
    case testFlight = "testflight"
    case appStore = "production"

    static var current: InstallSource {
        #if os(macOS)
        // The receipt has the same name everywhere on the Mac. The stores sign
        // the app with their own certificates, and those carry a mark.
        if isSigned(with: appStoreMark) { return .appStore }
        return isSigned(with: testFlightMark) ? .testFlight : .direct
        #else
        let hasProfile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") != nil
        return onIPhone(hasProfile: hasProfile, receiptName: Bundle.main.appStoreReceiptURL?.lastPathComponent)
        #endif
    }

    /// Apple removes the profile from what it distributes, and names the
    /// receipt of a TestFlight copy differently, also before there is one.
    /// In doubt a copy counts as a customer's, so no real problem is missed.
    static func onIPhone(hasProfile: Bool, receiptName: String?) -> InstallSource {
        if hasProfile { return .direct }
        return receiptName == "sandboxReceipt" ? .testFlight : .appStore
    }

    #if os(macOS)
    static let testFlightMark = "1.2.840.113635.100.6.1.25.1"
    static let appStoreMark = "1.2.840.113635.100.6.1.9"

    static func requirement(for mark: String) -> SecRequirement? {
        var requirement: SecRequirement?
        let text = "anchor apple generic and certificate leaf[field.\(mark)] exists"
        SecRequirementCreateWithString(text as CFString, [], &requirement)
        return requirement
    }

    private static func isSigned(with mark: String) -> Bool {
        var code: SecCode?
        guard let requirement = requirement(for: mark), SecCodeCopySelf([], &code) == errSecSuccess, let code
        else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
    #endif
}
