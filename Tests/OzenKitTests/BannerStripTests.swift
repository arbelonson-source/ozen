import Testing
@testable import OzenKit

@Suite("Banner strip above the captions")
struct BannerStripTests {
    @Test("with no banner the strip takes no room")
    func noBanner() {
        #expect(BannerStrip.height(banners: 0, screen: 647, controlBar: 196, fontSize: 64) == 0)
    }

    @Test("a short banner keeps its own height")
    func shortBanner() {
        #expect(BannerStrip.height(banners: 90, screen: 852, controlBar: 112, fontSize: 30) == 90)
    }

    @Test("a tall banner at usual text stops at 55% of the screen")
    func tallBannerUsualText() {
        #expect(BannerStrip.height(banners: 900, screen: 852, controlBar: 112, fontSize: 30) == 852 * 0.55)
    }

    @Test("iPhone SE at the largest text: two caption lines keep their room between the strip and the bar")
    func smallPhoneLargestText() {
        let screen = 647.0, bar = 202.0, font = 64.0
        let strip = BannerStrip.height(banners: 900, screen: screen, controlBar: bar, fontSize: font)
        let captions = screen - strip - bar
        #expect(captions >= 2 * font * 1.6 + 24)
        #expect(strip >= screen * 0.25)
        #expect(strip < screen * 0.55)
    }

    @Test("a bigger phone at the largest text keeps two caption lines too")
    func bigPhoneLargestText() {
        let screen = 970.0, bar = 280.0, font = 64.0
        let strip = BannerStrip.height(banners: 1_500, screen: screen, controlBar: bar, fontSize: font)
        #expect(screen - strip - bar >= 2 * font * 1.6 + 24)
    }

    @Test("turned sideways with no room for two lines, the banners keep the rest after one full caption line")
    func landscapeKeepsOneLine() {
        let screen = 375.0, bar = 206.0, font = 64.0
        let strip = BannerStrip.height(banners: 600, screen: screen, controlBar: bar, fontSize: font)
        #expect(screen - strip - bar >= 24 + font * 1.6 - 0.001)
        #expect(strip > 0)
    }

    @Test("turned sideways at usual text the banners still keep a quarter of the screen")
    func landscapeUsualTextKeepsAFloor() {
        let strip = BannerStrip.height(banners: 600, screen: 375, controlBar: 206, fontSize: 30)
        #expect(strip == 375 * 0.25)
    }

    @Test("a strip shorter than its banners counts as cut off")
    func cutOff() {
        #expect(BannerStrip.isCutOff(banners: 600, shown: 223))
        #expect(!BannerStrip.isCutOff(banners: 223, shown: 223))
        #expect(!BannerStrip.isCutOff(banners: 0, shown: 0))
    }
}
