import SwiftUI

struct HistorySection<Content: View, Footer: View>: View {
    let title: String
    let disclosureID: String
    var showsHeading = true
    var canFold = true
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var expanded = false

    private var usesDisclosure: Bool {
        canFold && (typeSize >= .xxLarge || verticalSize == .compact)
    }

    var body: some View {
        Section {
            if usesDisclosure {
                DisclosureGroup(isExpanded: $expanded) {
                    content()
                } label: {
                    Text(title)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier(disclosureID)
            } else {
                content()
            }
        } header: {
            if showsHeading && !usesDisclosure { Text(title) }
        } footer: {
            if !usesDisclosure || expanded { footer() }
        }
    }
}
