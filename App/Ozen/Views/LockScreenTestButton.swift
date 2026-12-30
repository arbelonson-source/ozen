import SwiftUI
import OzenKit

struct LockScreenTestButton: View {
    var onDenied: () -> Void = {}
    @Environment(\.scenePhase) private var scenePhase
    @State private var deadline: TimeInterval?

    var body: some View {
        Button {
            Task {
                guard await AlertNotifier.shared.requestAuthorization() else {
                    onDenied()
                    return
                }
                guard scenePhase != .background else { return }
                AlertNotifier.shared.armLockScreenTest()
                deadline = AlertNotifier.shared.lockScreenTestDeadline
                Announcement.post(LockScreenTest.instructions)
            }
        } label: {
            Label(
                deadline == nil
                    ? tr("בדיקה שהתראה מגיעה כשהטלפון נעול", "Test that an alert arrives when the phone is locked")
                    : LockScreenTest.instructions,
                systemImage: deadline == nil ? "bell.and.waves.left.and.right" : "clock"
            )
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            deadline = phase == .background ? nil : AlertNotifier.shared.lockScreenTestDeadline
        }
        .task(id: deadline) {
            guard let deadline else { return }
            let remaining = max(0, deadline - Date().timeIntervalSince1970)
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled, self.deadline == deadline else { return }
            self.deadline = nil
        }
    }
}
