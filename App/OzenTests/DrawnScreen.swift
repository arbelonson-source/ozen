import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

/// A phone that plays the caller's voice at the ear, or aloud.
@MainActor
final class EarOrLoud: CallVoiceHardware {
    let hasEarpiece = true
    private(set) var voiceOutputs: [SpeakingOutput.Kind] = [.earpiece]
    func playVoice(from queue: CallVoiceQueue?, cancellingEcho: Bool) {}
    func useLoudspeaker(_ on: Bool) { voiceOutputs = [on ? .phoneSpeaker : .earpiece] }
}

@MainActor
final class DrawnScreen {
    struct Part: CustomStringConvertible {
        let identifier: String
        let label: String
        let value: String
        let isButton: Bool
        let frame: CGRect
        var description: String { "\(identifier.isEmpty ? label : identifier) at \(frame)" }
    }

    let window: UIWindow
    private let host: UIHostingController<AnyView>
    private var safe: UIEdgeInsets

    init(_ view: some View, size: CGSize, safe: UIEdgeInsets = .zero, text: UIContentSizeCategory = .large, wide: Bool = false) throws {
        _ = Self.elementsAreOn
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(origin: .zero, size: size)
        window.windowLevel = .normal + 1
        host = UIHostingController(rootView: AnyView(view))
        host.traitOverrides.preferredContentSizeCategory = text
        host.traitOverrides.horizontalSizeClass = wide ? .regular : .compact
        host.traitOverrides.verticalSizeClass = size.height < 500 ? .compact : .regular
        self.safe = safe
        window.rootViewController = host
        window.makeKeyAndVisible()
        leaves(safe)
    }

    private func leaves(_ safe: UIEdgeInsets) {
        let given = window.safeAreaInsets
        host.additionalSafeAreaInsets = UIEdgeInsets(
            top: safe.top - given.top, left: safe.left - given.left, bottom: safe.bottom - given.bottom, right: safe.right - given.right
        )
    }

    /// Brings a keyboard of this height, or takes it away: its place, and the
    /// notice that the screens listen to. A simulator for which a real
    /// keyboard counts as connected never shows its own.
    func keyboard(_ height: CGFloat?) {
        let size = window.bounds.size
        leaves(UIEdgeInsets(top: safe.top, left: safe.left, bottom: max(height ?? 0, safe.bottom), right: safe.right))
        let frame = CGRect(x: 0, y: size.height - (height ?? 0), width: size.width, height: height ?? 0)
        NotificationCenter.default.post(
            name: height == nil ? UIResponder.keyboardWillHideNotification : UIResponder.keyboardWillShowNotification, object: nil,
            userInfo: [UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: frame), UIResponder.keyboardAnimationDurationUserInfoKey: 0.0]
        )
    }

    /// As turning the phone does it.
    func turn(to size: CGSize, safe: UIEdgeInsets) {
        window.frame = CGRect(origin: .zero, size: size)
        host.traitOverrides.verticalSizeClass = size.height < 500 ? .compact : .regular
        host.additionalSafeAreaInsets = .zero
        window.layoutIfNeeded()
        self.safe = safe
        leaves(safe)
    }

    /// Presses a button the way VoiceOver does, by its identifier or label.
    func press(_ name: String) -> Bool {
        Self.elements(in: window).first { Self.identifier(of: $0) == name || $0.accessibilityLabel == name }?.accessibilityActivate() ?? false
    }

    var textViews: [UITextView] {
        func all(in view: UIView) -> [UITextView] { ((view as? UITextView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return all(in: window)
    }

    /// The colors that stand out from the background, brightest first and
    /// without the soft edges of letters.
    struct Ink {
        let isThere: Bool
        let strongest: Int
    }

    /// What is drawn in a part of the screen, on a dark background.
    func ink(in rect: CGRect) -> Ink {
        let size = window.bounds.size, format = UIGraphicsImageRendererFormat()
        // At one pixel to a point no stroke of a small letter fills a whole
        // pixel, and white letters measure gray.
        let scale: CGFloat = 2
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
        let area = rect.intersection(window.bounds).integral
        guard area.width >= 1, area.height >= 1, let cut = image.cgImage?.cropping(to: area.applying(CGAffineTransform(scaleX: scale, y: scale))) else { return Ink(isThere: false, strongest: 0) }
        var gray = [UInt8](repeating: 0, count: cut.width * cut.height)
        let context = CGContext(data: &gray, width: cut.width, height: cut.height, bitsPerComponent: 8, bytesPerRow: cut.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        context?.draw(cut, in: CGRect(x: 0, y: 0, width: cut.width, height: cut.height))
        let strongest = Int(gray.max() ?? 0)
        return Ink(isThere: strongest > 60, strongest: strongest)
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }

    var parts: [Part] { Self.elements(in: window).map { element in
        Part(
            identifier: Self.identifier(of: element),
            label: element.accessibilityLabel ?? "",
            value: element.accessibilityValue ?? "",
            isButton: element.accessibilityTraits.contains(.button),
            frame: window.convert(element.accessibilityFrame, from: nil)
        )
    } }

    func part(_ identifier: String) -> Part? { parts.first { $0.identifier == identifier } }

    func waitFor(_ what: (DrawnScreen) -> Bool) async -> Bool {
        for _ in 0..<60 {
            if what(self) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return what(self)
    }

    private static let elementsAreOn: Bool = {
        let root = ProcessInfo.processInfo.environment["IPHONE_SIMULATOR_ROOT"] ?? ""
        guard let library = dlopen("\(root)/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return false }
        unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
        return true
    }()

    private static func identifier(of element: NSObject) -> String {
        let name = NSSelectorFromString("accessibilityIdentifier")
        guard element.responds(to: name) else { return "" }
        return element.perform(name)?.takeUnretainedValue() as? String ?? ""
    }

    var covered: UIViewController? { host.presentedViewController }

    private static func elements(in root: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 80, !root.accessibilityElementsHidden, (root as? UIView)?.isHidden != true else { return [] }
        if root.isAccessibilityElement { return [root] }
        var children = (root.accessibilityElements as? [NSObject]) ?? []
        let count = root.accessibilityElementCount()
        if children.isEmpty, count != NSNotFound, count > 0 {
            children = (0..<count).compactMap { root.accessibilityElement(at: $0) as? NSObject }
        }
        if children.isEmpty, let view = root as? UIView { children = view.subviews }
        return children.flatMap { elements(in: $0, depth: depth + 1) }
    }
}
