import Observation
import OzenKit

@MainActor
@Observable
final class RecordingOnScreen {
    static let shared = RecordingOnScreen()

    private var instances: [(model: TranscribeRecordingModel, leave: () -> Void)] = []

    var isOpen: Bool { !instances.isEmpty }
    var keepsItsScreen: Bool { instances.contains { $0.model.state.keepsItsScreen } }

    func appeared(_ model: TranscribeRecordingModel, leave: @escaping () -> Void) {
        disappeared(model)
        instances.append((model, leave))
    }

    func disappeared(_ model: TranscribeRecordingModel) {
        instances.removeAll { $0.model === model }
    }

    func close(in covers: Set<CaptionCover>) {
        guard covers.contains(.recording), !keepsItsScreen else { return }
        instances.last?.leave()
    }
}
