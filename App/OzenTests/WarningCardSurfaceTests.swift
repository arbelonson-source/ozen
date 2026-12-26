import CoreGraphics
import OzenKit
import SwiftUI
import Testing
@testable import Ozen

@MainActor
struct WarningCardSurfaceTests {
    @Test("The warning fill blocks captions beneath it in both reading directions")
    func warningFillIsOpaque() throws {
        for scheme in [ColorScheme.light, .dark] {
            for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                let warning = WarningCard(
                    systemImage: "battery.25percent", title: "20%", detail: "Low",
                    tint: Color.orange.deepShade.opacity(BannerPalette.fillAlpha),
                    closeIdentifier: "batteryClose", onClose: {}
                )
                .frame(width: 288)
                .environment(\.dynamicTypeSize, .large)
                .environment(\.colorScheme, scheme)
                .environment(\.layoutDirection, direction)
                let renderer = ImageRenderer(content: warning)
                renderer.scale = 1
                let image = try #require(renderer.cgImage)
                let center = CGRect(x: image.width / 2, y: image.height / 2, width: 1, height: 1)
                let sample = try #require(image.cropping(to: center))
                let pixel = try #require(CGContext(
                    data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                pixel.setBlendMode(.copy)
                pixel.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                let alpha = try #require(pixel.data?.load(fromByteOffset: 3, as: UInt8.self))
                #expect(alpha >= 254, "\(scheme) \(direction) has alpha \(alpha)")
            }
        }
    }
}
