public struct OfferCardAnnouncer: Sendable {
    public struct Card: Equatable, Sendable {
        public let id: String
        public let title: String

        public init(id: String, title: String) {
            self.id = id
            self.title = title
        }
    }

    private var said: Set<String> = []

    public init() {}

    public mutating func toSay(_ card: Card?) -> String? {
        guard let card, said.insert(card.id).inserted else { return nil }
        return card.title
    }
}
