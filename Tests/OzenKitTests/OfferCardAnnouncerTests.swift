import Testing
@testable import OzenKit

@Suite("The offer cards on the caption screen are said once each")
struct OfferCardAnnouncerTests {
    private let late = OfferCardAnnouncer.Card(id: "late small", title: "Captions ran late")

    @Test("a card is said when it shows, and not again when captions pause and it comes back")
    func once() {
        var announcer = OfferCardAnnouncer()
        #expect(announcer.toSay(nil) == nil)
        #expect(announcer.toSay(late) == "Captions ran late")
        #expect(announcer.toSay(nil) == nil)
        #expect(announcer.toSay(late) == nil)
    }

    @Test("a card offering another model is news, even in the same words")
    func anotherModel() {
        var announcer = OfferCardAnnouncer()
        #expect(announcer.toSay(late) != nil)
        #expect(announcer.toSay(.init(id: "late base", title: "Captions ran late")) == "Captions ran late")
        #expect(announcer.toSay(.init(id: "crash base", title: "Ozen closed")) == "Ozen closed")
    }
}
