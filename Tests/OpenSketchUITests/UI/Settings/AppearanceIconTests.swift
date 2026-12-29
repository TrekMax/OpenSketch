import AppKit
import Testing
@testable import OpenSketchUI

@MainActor struct AppearanceIconTests {
    @Test func sunlightFadesAndRotatesBeforeTheShadowCrossesTheDisc() throws {
        let sun = AppearanceIcon(.light)
        let light = try render(sun)
        #expect(alpha(light, 0, 0) > 0.95)
        for index in 0..<8 {
            let angle = CGFloat(index) * .pi / 4
            #expect(alpha(light, 8 * cos(angle), 8 * sin(angle)) > 0.95)
            #expect(alpha(light, 5.4 * cos(angle), 5.4 * sin(angle)) < 0.05)
        }
        let rotating = try render(sun.moving(to: .dark, progress: 0.17))
        #expect(alpha(rotating, 8, 0) < 0.05)
        #expect((0.2...0.8).contains(alpha(rotating, 7.4, 3.1)))
        let disc = try render(sun.moving(to: .dark, progress: 0.45))
        #expect(alpha(disc, 6, 0) > 0.95)
        let crescent = try render(sun.moving(to: .dark, progress: 1))
        #expect(alpha(crescent, -5, 0) > 0.95)
        #expect(alpha(crescent, 4, 0) < 0.05)
        let automatic = try render(AppearanceIcon(.system))
        #expect(alpha(automatic, -5, 0) > 0.95)
        #expect(alpha(automatic, 4, 0) < 0.05)
        #expect(alpha(automatic, 7, 0) > 0.95)
    }

    @Test func reversingStartsAtTheVisibleShapeAndReducedMotionStopsImmediately() throws {
        let sun = AppearanceIcon(.light)
        let partial = sun.moving(to: .dark, progress: 0.7)
        let reverse = partial.moving(to: .light, progress: 0)
        #expect(Bool(partial.image().tiffRepresentation == reverse.image().tiffRepresentation))
        let end = reverse.moving(to: .light, progress: 1)
        #expect(Bool(end.image().tiffRepresentation == sun.image().tiffRepresentation))

        let button = AppearanceButton(frame: .zero)
        button.imagePosition = .imageOnly
        button.show(.light, reduceMotion: false)
        let size = button.fittingSize
        let initial = try #require(button.image?.tiffRepresentation)
        button.show(.dark, reduceMotion: false)
        #expect(Bool(button.image?.tiffRepresentation == initial))
        button.show(.system, reduceMotion: true)
        let icon = try #require(button.image?.tiffRepresentation)
        #expect(Bool(icon == AppearanceIcon(.system).image().tiffRepresentation))
        #expect(button.fittingSize == size)
    }

    @Test func cancellingTheAppearanceMenuStillHandlesShowMenu() {
        final class CancelledMenu: NSMenu {
            var shown = false
            override func popUp(positioning item: NSMenuItem?, at location: NSPoint, in view: NSView?) -> Bool {
                shown = true
                return false
            }
        }
        let button = AppearanceButton(frame: .zero)
        let menu = CancelledMenu(title: "Appearance")
        button.menu = menu
        #expect(button.accessibilityPerformShowMenu())
        #expect(menu.shown)
    }

    private func render(_ icon: AppearanceIcon) throws -> NSBitmapImageRep {
        let data = try #require(icon.image(side: 200).tiffRepresentation)
        return try #require(NSBitmapImageRep(data: data))
    }

    private func alpha(_ image: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> CGFloat {
        let column = Int((x + 10) * CGFloat(image.pixelsWide) / 20)
        let row = Int((y + 10) * CGFloat(image.pixelsHigh) / 20)
        return image.colorAt(x: column, y: row)?.alphaComponent ?? 0
    }
}
