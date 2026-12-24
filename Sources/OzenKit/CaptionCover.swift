public enum CaptionCover: CaseIterable, Sendable {
    case microphonePicker, settings, say, bigLetters, nameAlert, problemMarked
    case savedConversation, namingSpeaker, fixingWord, backupQuestion, recording

    public static func closingForCaptions(_ open: Set<CaptionCover>, recordingKeepsItsScreen: Bool, bigLettersWritten: Bool) -> Set<CaptionCover> {
        if recordingKeepsItsScreen { return [] }
        var closing = open.subtracting([.backupQuestion])
        if bigLettersWritten { closing.remove(.bigLetters) }
        return closing
    }
}
