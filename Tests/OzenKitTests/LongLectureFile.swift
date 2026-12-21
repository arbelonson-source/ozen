#if DEBUG
import Foundation

extension LongLecture {
    static func fromFixtures() throws -> LongLecture {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/long-lecture.json")
        return try LongLecture(recipe: Data(contentsOf: file))
    }
}
#endif
