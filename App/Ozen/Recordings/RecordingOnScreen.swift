import Observation
import OzenKit

@MainActor
@Observable
final class RecordingOnScreen {
    static let shared = RecordingOnScreen()

    private var model: TranscribeRecordingModel?
    @ObservationIgnored private var closeSheet: (() -> Void)?

    var isOpen: Bool { model != nil }
    var keepsItsScreen: Bool { model?.state.keepsItsScreen ?? false }

    func appeared(_ model: TranscribeRecordingModel, closeSheet: (() -> Void)?) {
        self.model = model
        self.closeSheet = closeSheet
    }

    func disappeared(_ model: TranscribeRecordingModel) {
        guard self.model === model else { return }
        self.model = nil
        closeSheet = nil
    }

    func close() {
        closeSheet?()
    }
}
