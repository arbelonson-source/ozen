#if os(iOS)
import Foundation
import OzenKit
import PushKit

/// The pushes that wake Ozen for a call, through PushKit. Nothing is asked
/// of Apple until `start`: a phone that takes no calls has no address.
@MainActor
public final class PhoneCallPushes: NSObject, CallPushes {
    public var onToken: (@MainActor (String?, _ sandbox: Bool) -> Void)?
    public var onPush: (@MainActor (CallPush, _ mustReport: Bool, _ handled: @escaping @MainActor () -> Void) -> Void)?

    private var registry: PKPushRegistry?
    private let isSandbox: Bool

    public init(isSandbox: Bool = PhoneCallPushes.isDevelopmentBuild) {
        self.isSandbox = isSandbox
    }

    public func start() {
        guard registry == nil else { return }
        let registry = PKPushRegistry(queue: .main)
        self.registry = registry
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        // The one from an earlier run: iOS doesn't promise to give it again.
        if let token = registry.pushToken(for: .voIP) { onToken?(Self.text(token), isSandbox) }
    }

    public func stop() {
        registry?.desiredPushTypes = []
        registry?.delegate = nil
        registry = nil
    }

    static func text(_ token: Data) -> String {
        token.map { String(format: "%02x", $0) }.joined()
    }

    /// Apple has a separate address for builds signed for development. The
    /// signature says which it is, in the profile that comes inside such a
    /// build; one from the App Store or TestFlight has no profile inside.
    public nonisolated static var isDevelopmentBuild: Bool {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let profile = try? Data(contentsOf: url)
        else { return false }
        return isDevelopment(profile: profile)
    }

    /// The profile is a property list with a signature around it.
    nonisolated static func isDevelopment(profile: Data) -> Bool {
        guard let start = profile.range(of: Data("<?xml".utf8)),
              let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound..<profile.endIndex),
              let list = try? PropertyListSerialization.propertyList(from: profile[start.lowerBound..<end.upperBound], format: nil) as? [String: Any],
              let entitlements = list["Entitlements"] as? [String: Any]
        else { return false }
        return entitlements["aps-environment"] as? String == "development"
    }
}

/// PushKit's calls come on the main queue, as asked for at `start`, but
/// aren't typed that way.
extension PhoneCallPushes: PKPushRegistryDelegate {
    public nonisolated func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
        guard type == .voIP else { return }
        let token = credentials.token
        MainActor.assumeIsolated { onToken?(Self.text(token), isSandbox) }
    }

    public nonisolated func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        guard type == .voIP else { return }
        MainActor.assumeIsolated { onToken?(nil, isSandbox) }
    }

    public nonisolated func pushRegistry(
        _ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload, for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        arrived(CallPush(payload: payload.dictionaryPayload), mustReport: true, completion)
    }

    #if compiler(>=6.3)
    /// From iOS 26.4 on instead of the one above: iOS says whether it
    /// insists on a call. It doesn't while Ozen is on the screen, during a
    /// call, and for a push that comes late.
    @available(iOS 26.4, *)
    public nonisolated func pushRegistry(
        _ registry: PKPushRegistry, didReceiveIncomingVoIPPushWith payload: PKPushPayload, metadata: PKVoIPPushMetadata,
        withCompletionHandler completion: @escaping () -> Void
    ) {
        arrived(CallPush(payload: payload.dictionaryPayload), mustReport: metadata.mustReport, completion)
    }
    #endif

    private nonisolated func arrived(_ push: CallPush, mustReport: Bool, _ completion: @escaping () -> Void) {
        nonisolated(unsafe) let completion = completion
        MainActor.assumeIsolated {
            guard let onPush else { return completion() }
            onPush(push, mustReport) { completion() }
        }
    }
}
#endif
