import Foundation

public enum BannerStrip {
    public static let shareOfScreen = 0.55
    public static let floorShareOfScreen = 0.25

    public static let minimumReadback = 44.0

    public static func readbackBottom(remaining: Double, controls: Double) -> Double {
        min(controls, max(0, remaining - minimumReadback))
    }

    public static func captionRoom(fontSize: Double) -> Double {
        24 + 2 * fontSize * 1.6 + max(12, fontSize * 0.6)
    }

    public static func maximum(screen: Double, controlBar: Double, fontSize: Double) -> Double {
        max(0, screen - controlBar - (24 + fontSize * 1.6))
    }

    public static func height(banners: Double, screen: Double, controlBar: Double, fontSize: Double, firstPastSoundBottom: Double? = nil, currentAlarmBottom: Double? = nil, minimumAlarm: Double = 0) -> Double {
        guard banners > 0, screen > 0 else { return 0 }
        let leftForBanners = screen - controlBar - captionRoom(fontSize: fontSize)
        let available = maximum(screen: screen, controlBar: controlBar, fontSize: fontSize)
        let floor = min(screen * floorShareOfScreen, available)
        let cap = max(floor, min(screen * shareOfScreen, leftForBanners))
        let requested = (currentAlarmBottom ?? firstPastSoundBottom).map { $0 + 28 } ?? 0
        return min(banners, screen, max(minimumAlarm, min(available, max(cap, requested))))
    }

    public static func isCutOff(banners: Double, shown: Double) -> Bool {
        banners > shown + 0.5
    }
}
