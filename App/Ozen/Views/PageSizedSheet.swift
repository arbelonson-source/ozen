import SwiftUI

private struct PageSizedSheet: ViewModifier {
    @Environment(\.dynamicTypeSize) private var textSize

    func body(content: Content) -> some View {
        let page = content
            .presentationContentInteraction(textSize.isAccessibilitySize ? .resizes : .scrolls)
        if #available(iOS 18.0, *) {
            page.presentationSizing(.page)
        } else {
            page
        }
    }
}

extension View {
    func pageSized() -> some View {
        modifier(PageSizedSheet())
    }
}
