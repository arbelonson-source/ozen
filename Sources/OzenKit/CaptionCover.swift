public enum CaptionCover: CaseIterable, Sendable {
    case microphonePicker, settings, say, history, bigLetters, nameAlert, problemMarked
    case savedConversation, namingSpeaker, fixingWord, backupQuestion, recording, confirmation

    public static func closingForCaptions(_ open: Set<CaptionCover>, recordingKeepsItsScreen: Bool, bigLettersWritten: Bool) -> Set<CaptionCover> {
        if recordingKeepsItsScreen { return [] }
        var closing = open.subtracting([.backupQuestion])
        if bigLettersWritten { closing.remove(.bigLetters) }
        return closing
    }

    public static func closingForBigLetters(_ open: Set<CaptionCover>, recordingKeepsItsScreen: Bool) -> Set<CaptionCover>? {
        recordingKeepsItsScreen || open.contains(.backupQuestion) ? nil : open
    }
}
