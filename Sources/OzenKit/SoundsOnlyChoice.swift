public enum SoundsOnlyChoice {
    public static func toSave(chosen: Bool, handedOver: Bool, stoppedByItself: Bool, waitingForCall: Bool) -> Bool? {
        if handedOver { return false }
        if chosen { return true }
        if stoppedByItself || waitingForCall { return nil }
        return false
    }
}
