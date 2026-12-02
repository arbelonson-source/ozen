import Foundation

public enum BannerStrip {
    public static let shareOfScreen = 0.55
    public static let floorShareOfScreen = 0.25

    public static func captionRoom(fontSize: Double) -> Double {
        24 + 2 * fontSize * 1.6 + max(12, fontSize * 0.6)
    }

    public static func height(banners: Double, screen: Double, controlBar: Double, fontSize: Double) -> Double {
        guard banners > 0, screen > 0 else { return 0 }
        let leftForBanners = screen - controlBar - captionRoom(fontSize: fontSize)
        let cap = max(screen * floorShareOfScreen, min(screen * shareOfScreen, leftForBanners))
        return min(banners, cap)
    }

    public static func isCutOff(banners: Double, shown: Double) -> Bool {
        banners > shown + 0.5
    }
}
