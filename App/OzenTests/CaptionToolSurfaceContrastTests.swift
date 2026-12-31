import OzenKit
import SwiftUI
import Testing
@testable import Ozen

@MainActor
struct CaptionToolSurfaceContrastTests {
    @Test("The size readout, control handle and both jump buttons stay legible over light or dark words", arguments: DisplayPreferences.Theme.allCases)
    func floatingToolsKeepContrast(choice: DisplayPreferences.Theme) throws {
        let look = CaptionColors.look(for: choice)
        for behind in [Color.white, .black] {
            let surface = try drawn(CaptionTheme(choice), over: behind)
            #expect(ContrastRatio.between(look.chrome, surface) >= 4.5, "\(choice) over \(behind)")
        }
    }

    private func drawn(_ theme: CaptionTheme, over behind: Color) throws -> CaptionColors.RGB {
        let tool = Color.clear.frame(width: 80, height: 40)
            .modifier(CaptionToolSurface(theme: theme, solid: false))
            .background(behind)
        let image = try #require(ImageRenderer(content: tool).cgImage)
        var pixel = [UInt8](repeating: 0, count: 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -image.width / 2, y: -image.height / 2, width: image.width, height: image.height))
        return (Double(pixel[0]) / 255, Double(pixel[1]) / 255, Double(pixel[2]) / 255)
    }
}
