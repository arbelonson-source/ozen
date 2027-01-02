import Foundation
import OzenKit
import SwiftUI

struct LicenseLink: View {
    var body: some View {
        NavigationLink {
            LicenseView()
        } label: {
            Text(tr("רישיונות קוד פתוח", "Open source licenses")).ozenRowLabel()
        }
    }
}

struct LicenseView: View {
    @State private var paragraphs: [String]?
    @State private var attempt = 0

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                let paragraphs = paragraphs ?? []
                ForEach(paragraphs.indices, id: \.self) { index in
                    Text(verbatim: paragraphs[index])
                        .font(index == 0 ? .headline : .body)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding()
            .environment(\.layoutDirection, .leftToRight)
        }
        .navigationTitle(tr("רישיונות קוד פתוח", "Open source licenses"))
        .navigationBarTitleDisplayMode(.inline)
        .overlay {
            if let paragraphs, paragraphs.isEmpty {
                Button(tr("נסו שוב", "Try again")) { attempt += 1 }
                    .buttonStyle(OzenButtonStyle(kind: .grey))
            } else if paragraphs == nil {
                ProgressView()
            }
        }
        .task(id: attempt) {
            paragraphs = await Task.detached(priority: .userInitiated) {
                guard let url = Bundle.main.url(forResource: "THIRD-PARTY-NOTICES", withExtension: "txt"),
                      let text = try? String(contentsOf: url, encoding: .utf8) else { return [String]() }
                return text.components(separatedBy: "\n\n").filter { !$0.isEmpty }
            }.value
        }
    }
}
