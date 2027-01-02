import Foundation

public enum SavedPersonMerge {
    public static func target(renaming oldName: String?, to newName: String, savedNames: [String]) -> String? {
        let wanted = key(newName)
        guard !wanted.isEmpty else { return nil }
        let others = savedNames.filter { $0 != oldName }
        return others.first { $0 == newName } ?? others.first { key($0) == wanted }
    }

    public static func destination(renaming oldName: String?, to newName: String, savedNames: [String]) -> String {
        target(renaming: oldName, to: newName, savedNames: savedNames)
            ?? newName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func submitted(_ typed: String, savedNames: [String]) -> String {
        savedNames.contains(typed) ? typed : typed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func isChosen(_ saved: String, typed: String, savedNames: [String], renaming: String? = nil) -> Bool {
        saved == destination(renaming: renaming, to: submitted(typed, savedNames: savedNames), savedNames: savedNames)
    }

    public static func isSamePerson(_ first: String, _ second: String) -> Bool {
        let wanted = key(first)
        return !wanted.isEmpty && wanted == key(second)
    }

    public static func asksBeforeRenaming(from oldName: String, to newName: String) -> Bool {
        !isSamePerson(oldName, newName)
    }

    public static func question(mergingInto target: String) -> (title: String, message: String) {
        let name = target.trimmingCharacters(in: .whitespacesAndNewlines)
        return (
            tr("למזג עם %1?", "Merge with %1?", args: ["\(name)"]),
            tr("השם %1 כבר שמור. שני הקולות יוצגו תחת השם הזה, גם בשיחות קודמות.", "%1 is already saved. Both voices will then be shown under that one name, including in past conversations.", args: ["\(name)"])
        )
    }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
