public enum OwnCueBuzz {
    public static func pick(from alerts: [SoundAlert], mayBuzz: (SoundEvent.Importance) -> Bool) -> SoundAlert? {
        guard let loudest = alerts.max(by: { $0.event.importance < $1.event.importance }),
              mayBuzz(loudest.event.importance) else { return nil }
        return loudest
    }
}
