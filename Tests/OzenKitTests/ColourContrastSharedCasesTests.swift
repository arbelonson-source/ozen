import Foundation
import Testing
@testable import OzenKit

@Suite("Colour contrast shared cases")
struct ColourContrastSharedCasesTests {
    typealias RGB = CaptionColors.RGB

    struct Pair {
        let fg: RGB
        let alpha: Double
        let bg: RGB
        let bgAlpha: Double?
        let bgOver: RGB?

        init(_ fg: RGB, alpha: Double = 1, on bg: RGB, bgAlpha: Double? = nil, over bgOver: RGB? = nil) {
            self.fg = fg
            self.alpha = alpha
            self.bg = bg
            self.bgAlpha = bgAlpha
            self.bgOver = bgOver
        }

        var ratio: Double {
            guard let bgAlpha, let bgOver else { return ContrastRatio.ratio(foreground: fg, alpha: alpha, overBackground: bg) }
            let fill: RGB = (
                red: bg.red * bgAlpha + bgOver.red * (1 - bgAlpha),
                green: bg.green * bgAlpha + bgOver.green * (1 - bgAlpha),
                blue: bg.blue * bgAlpha + bgOver.blue * (1 - bgAlpha)
            )
            return ContrastRatio.ratio(foreground: fg, alpha: alpha, overBackground: fill)
        }
    }

    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/colour-contrast.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func rows() throws -> [[String: Any]] {
        try table()["rows"] as! [[String: Any]]
    }

    private static func rgb(_ value: Any?) -> RGB {
        let parts = (value as! [NSNumber]).map(\.doubleValue)
        return (red: parts[0], green: parts[1], blue: parts[2])
    }

    private static func same(_ first: RGB, _ second: RGB) -> Bool {
        abs(first.red - second.red) < 0.003 && abs(first.green - second.green) < 0.003 && abs(first.blue - second.blue) < 0.003
    }

    static func iPhonePairs() -> [String: Pair] {
        var pairs: [String: Pair] = [:]
        let highlight = CaptionColors.keywordHighlight
        for theme in DisplayPreferences.Theme.allCases where theme != .matchPhone {
            let name = theme.rawValue
            let look = CaptionColors.look(for: theme)
            pairs["caption.\(name).text"] = Pair(look.text, on: look.background)
            pairs["caption.\(name).pending"] = Pair(look.pendingText, alpha: look.pendingAlpha, on: look.background)
            pairs["caption.\(name).number"] = Pair(look.numberText, on: look.background)
            pairs["caption.\(name).chrome"] = Pair(look.chrome, on: look.background)
            func onHighlight(_ color: RGB, alpha: Double = 1) -> Pair {
                if let keyword = look.keyword { return Pair(color, alpha: alpha, on: keyword.field) }
                let tint = look.isLight ? CaptionColors.keywordHighlightAlphaOnLight : CaptionColors.keywordHighlightAlphaOnDark
                return Pair(color, alpha: alpha, on: highlight, bgAlpha: tint, over: look.isLight ? CaptionColors.white : CaptionColors.black)
            }
            pairs["caption.\(name).text.onHighlight"] = onHighlight(look.text)
            pairs["caption.\(name).pending.onHighlight"] = onHighlight(look.pendingText, alpha: look.pendingAlpha)
            pairs["caption.\(name).number.onHighlight"] = onHighlight(look.numberText)
            if let keyword = look.keyword {
                pairs["caption.\(name).edge.onHighlight"] = Pair(keyword.edge, on: keyword.field)
                pairs["caption.\(name).edge.onScreen"] = Pair(keyword.edge, on: look.background)
            }
        }
        for (slot, colour) in CaptionColors.speakerOnDark.enumerated() { pairs["speaker.onDark.\(slot)"] = Pair(colour, on: CaptionColors.black) }
        for (slot, colour) in CaptionColors.speakerOnLight.enumerated() { pairs["speaker.onLight.\(slot)"] = Pair(colour, on: CaptionColors.white) }
        pairs["speaker.unnamed.onDark"] = Pair(CaptionColors.unnamedSpeakerOnDark, on: CaptionColors.black)
        pairs["speaker.unnamed.onLight"] = Pair(CaptionColors.unnamedSpeakerOnLight, on: CaptionColors.white)
        for (slot, colour) in CaptionColors.speakerOnDark.enumerated() {
            pairs["speaker.onDark.\(slot).onHighlight"] = Pair(colour, on: highlight, bgAlpha: CaptionColors.keywordHighlightAlphaOnDark, over: CaptionColors.black)
        }
        for (slot, colour) in CaptionColors.speakerOnLight.enumerated() {
            pairs["speaker.onLight.\(slot).onHighlight"] = Pair(colour, on: highlight, bgAlpha: CaptionColors.keywordHighlightAlphaOnLight, over: CaptionColors.white)
        }
        pairs["speaker.unnamed.onDark.onHighlight"] = Pair(CaptionColors.unnamedSpeakerOnDark, on: highlight, bgAlpha: CaptionColors.keywordHighlightAlphaOnDark, over: CaptionColors.black)
        pairs["speaker.unnamed.onLight.onHighlight"] = Pair(CaptionColors.unnamedSpeakerOnLight, on: highlight, bgAlpha: CaptionColors.keywordHighlightAlphaOnLight, over: CaptionColors.white)
        for (place, onDark, colours, unnamed) in [("onDark", true, CaptionColors.speakerOnDark, CaptionColors.unnamedSpeakerOnDark), ("onLight", false, CaptionColors.speakerOnLight, CaptionColors.unnamedSpeakerOnLight)] {
            let field = CaptionColors.highlightField(onDark: onDark)
            for (slot, colour) in colours.enumerated() { pairs["found.speaker.\(place).\(slot)"] = Pair(colour, on: field) }
            pairs["found.speaker.unnamed.\(place)"] = Pair(unnamed, on: field)
        }
        pairs["keywordPill.onBlack"] = Pair(CaptionColors.black, on: highlight, bgAlpha: CaptionColors.keywordPillAlpha, over: CaptionColors.black)
        pairs["keywordPill.onWhite"] = Pair(CaptionColors.black, on: highlight, bgAlpha: CaptionColors.keywordPillAlpha, over: CaptionColors.white)
        let tints: [(String, BannerPalette.Components)] = [
            ("orange", BannerPalette.orange), ("red", BannerPalette.red), ("yellow", BannerPalette.yellow), ("green", BannerPalette.green),
            ("purple", BannerPalette.purple), ("blue", BannerPalette.blue), ("grey", BannerPalette.grey),
        ]
        for (name, tint) in tints {
            for (place, screen) in [("onWhite", BannerPalette.white), ("onBlack", CaptionColors.black)] {
                pairs["banner.\(name).\(place)"] = Pair(BannerPalette.white, alpha: BannerPalette.subtitleOpacity, on: tint, bgAlpha: BannerPalette.fillAlpha, over: screen)
            }
            pairs["readable.\(name).onWhite"] = Pair(tint, on: BannerPalette.white)
        }
        for importance in SoundEvent.Importance.allCases where AlertFlash.pattern(for: importance, reduceMotion: false) != nil {
            pairs["flash.ios.\(importance).onWhite"] = Pair(AlertFlash.lightScreenTint(for: importance), on: BannerPalette.white)
        }
        pairs["flash.ios.standIn.onWhite"] = Pair(AlertFlash.standInLightScreenTint, on: BannerPalette.white)
        return pairs
    }

    @Test("the table and the iPhone's colours name exactly the same pairs")
    func sameIds() throws {
        let inTable = Set(try Self.rows().filter { ($0["phones"] as! [String]).contains("ios") }.map { $0["id"] as! String })
        let defined = Set(Self.iPhonePairs().keys)
        #expect(defined.subtracting(inTable).isEmpty, "no row for \(defined.subtracting(inTable).sorted())")
        #expect(inTable.subtracting(defined).isEmpty, "no iPhone colour for \(inTable.subtracting(defined).sorted())")
        #expect(inTable.count >= 45)
    }

    @Test("each iPhone colour is the one in its row, and reaches the ratio the row asks for")
    func matchesAndReachesRatio() throws {
        let pairs = Self.iPhonePairs()
        for row in try Self.rows() where (row["phones"] as! [String]).contains("ios") {
            let id = row["id"] as! String
            let pair = try #require(pairs[id], "\(id)")
            #expect(Self.same(pair.fg, Self.rgb(row["fg"])), "\(id) foreground")
            #expect(abs(pair.alpha - (row["alpha"] as! NSNumber).doubleValue) < 0.001, "\(id) alpha")
            #expect(Self.same(pair.bg, Self.rgb(row["bg"])), "\(id) background")
            #expect(pair.bgAlpha == (row["bgAlpha"] as? NSNumber)?.doubleValue, "\(id) background alpha")
            if let over = row["bgOver"] {
                let screen = try #require(pair.bgOver, "\(id) screen")
                #expect(Self.same(screen, Self.rgb(over)), "\(id) screen")
            }
            let minimum = (row["min"] as! NSNumber).doubleValue
            #expect(minimum >= 3.0)
            #expect(pair.ratio >= minimum, "\(id) is \(pair.ratio):1, the row needs \(minimum):1")
        }
    }

    @Test("a row that asks for less than 4.5:1 says it is not text")
    func lowRatiosAreNotText() throws {
        for row in try Self.rows() where (row["min"] as! NSNumber).doubleValue < 4.5 {
            #expect((row["use"] as! String).contains("not text"), "\(row["id"] as! String)")
        }
    }

    @Test("every exemption has a reason")
    func exemptions() throws {
        let exemptions = try #require(try Self.table()["exemptions"] as? [[String: String]])
        #expect(!exemptions.isEmpty)
        for entry in exemptions { #expect((entry["why"] ?? "").count > 40, "\(entry["id"] ?? "")") }
    }
}
