import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

/// A view in a real window of a given size, with what a person finds on it
/// and where. SwiftUI only builds its accessibility elements once something
/// asks for them, so the first use turns that on, as XCUITest does, for the
/// test process alone.
@MainActor
final class DrawnScreen {
    struct Part: CustomStringConvertible {
        let identifier: String
        let label: String
        let isButton: Bool
        let frame: CGRect
        var description: String { "\(identifier.isEmpty ? label : identifier) at \(frame)" }
    }

    let window: UIWindow
    private let host: UIHostingController<AnyView>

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
        window.rootViewController = host
        window.makeKeyAndVisible()
        let given = window.safeAreaInsets
        host.additionalSafeAreaInsets = UIEdgeInsets(
            top: safe.top - given.top, left: safe.left - given.left, bottom: safe.bottom - given.bottom, right: safe.right - given.right
        )
    }

    func close() {
        window.isHidden = true
        window.rootViewController = nil
    }

    var parts: [Part] { Self.elements(in: window).map { element in
        Part(
            identifier: Self.identifier(of: element),
            label: element.accessibilityLabel ?? "",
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

    /// SwiftUI's own elements have one without declaring the protocol.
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
