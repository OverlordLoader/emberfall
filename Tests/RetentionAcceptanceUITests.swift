import XCTest
import UIKit

// Retention Package A acceptance: drives the new queues / commander /
// troops / Action Points screens via launch args on a seeded mid-run
// realm. Never taps the Citadel (known blocker, separate lane).
// LANDSCAPE: the app is landscape-only and every screenshot here must
// be a TRUE landscape frame — stored pixels wider than tall, text
// reading left to right with no EXIF rotation needed. Portrait
// screenshots do not count as visual proof.
final class RetentionAcceptanceUITests: XCTestCase {
    /// Launch the seeded realm in landscape. The device boots portrait;
    /// rotating it before launch makes every captured frame landscape.
    private func launchApp(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication(bundleIdentifier: "app.emberfall.game")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = args
        app.launch()
        dismissWelcomeBack(app)
        return app
    }

    func testCityHUD() {
        continueAfterFailure = false
        // MAP-SPEC / design review: the city is a tilted world behind
        // a compact HUD — top band, collapsible quest strip, builder
        // status, bottom action bar. No side panel, no grid in play.
        let app = launchApp(["--emberfall-acceptance"])
        // Top band: the compact city badge + resources + hero entry.
        XCTAssertTrue(app.staticTexts["Emberhold"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["city-hero-chip"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-builder-status"].waitForExistence(timeout: 5))
        // The quest strip starts collapsed: the quest title only.
        // (The title is the quest card BUTTON's label, not a separate
        // StaticText — a bare Text as a Button label exposes only the
        // button in the AX tree, CI run 48290609287 hierarchy.)
        XCTAssertTrue(app.buttons["city-quest-card"].waitForExistence(timeout: 5))
        // Bottom action bar + zoom controls, on screen.
        XCTAssertTrue(app.buttons["city-bar-build"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-army"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-research"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-alliance"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-world"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-zoom-in"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-zoom-out"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-zoom-home"].waitForExistence(timeout: 5))
        capture("city-hud", app)
        // Expand the strip: next unlock, streak, economy (food: Farm Lv 3 + harvest).
        app.buttons["city-quest-collapse"].tap()
        XCTAssertTrue(app.staticTexts["Inferno troops"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["7-day streak"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["+2405/hr"].waitForExistence(timeout: 5))
        capture("city-hud-expanded", app)
        // Collapse again, then build mode: the plot grid appears and
        // an empty plot offers the Build sheet (duplicates allowed).
        app.buttons["city-quest-collapse"].tap()
        app.buttons["city-bar-build"].tap()
        let plot = app.buttons["city-plot-26"]
        XCTAssertTrue(plot.waitForExistence(timeout: 5))
        capture("city-build-mode", app)
        // Entering build mode zooms to the district fit and scrolls to
        // the capital (~1s to settle); the plot is off-screen until
        // then (CI run 48310048123: plot 26 at x -107 mid-scroll).
        // Wait for it to be hittable instead of tapping a
        // mid-animation position.
        XCTAssertTrue(waitHittable(plot, timeout: 10))
        plot.tap()
        XCTAssertTrue(app.navigationBars["Build"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Farm"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        // Build mode off again, then the World switch.
        app.buttons["city-bar-build"].tap()
        app.buttons["city-bar-world"].tap()
        XCTAssertTrue(app.navigationBars["World Map"].waitForExistence(timeout: 5))
    }

    func testQueuesScreen() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-queues"])
        XCTAssertTrue(app.staticTexts["Keep every queue busy"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Stone Walls → Lv 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["War Drills"].waitForExistence(timeout: 5))
        capture("queues", app)
        // Every queue row has a working speedup. Take the first
        // Hittable one: the City tab's active-queue banner also has a
        // "Speed up" button behind the sheet, and a bare firstMatch
        // finds that clipped one first (CI run 48302943892). Scoping
        // to app.sheets does not resolve (CI run 48310048123: the
        // sheet-scoped query never existed). The sheet's buttons are
        // on top, so the first hittable "Speed up" is a sheet row.
        let speedup = app.buttons.matching(identifier: "Speed up").allElementsBoundByIndex.first(where: { $0.isHittable })
        XCTAssertNotNil(speedup, "a queue row speedup must be tappable")
        speedup!.tap()
        XCTAssertTrue(app.staticTexts["Stone Walls → Lv 3"].waitForExistence(timeout: 5))
        // Train quick action opens the Train sheet with the counter legend.
        app.buttons["queues-train"].tap()
        XCTAssertTrue(app.staticTexts["Who beats who"].waitForExistence(timeout: 5))
        capture("troops-counter-from-queues", app)
        app.buttons["Cancel"].tap()
        // Research quick action opens the Academy sheet.
        app.buttons["queues-research"].tap()
        XCTAssertTrue(app.staticTexts["Academy Research"].waitForExistence(timeout: 5))
        capture("research-from-queues", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Keep every queue busy"].waitForExistence(timeout: 5))
    }

    func testCommanderDetail() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-commanders"])
        // The first warden's detail sheet opens on launch.
        XCTAssertTrue(app.staticTexts["Level cap Lv 50 at 5★"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["40 / 1,200 XP"].waitForExistence(timeout: 5))
        capture("commander-detail", app)
        // Drill: +50 XP for 100 food.
        app.buttons["commander-drill"].tap()
        XCTAssertTrue(app.staticTexts["90 / 1,200 XP"].waitForExistence(timeout: 5))
        // Skill upgrade: Ember Slash 3 -> 4 with tomes + gold.
        app.buttons["skill-upgrade-0"].tap()
        XCTAssertTrue(app.staticTexts["Lv 4/5 • Tomes 5/25 • 500 gold"].waitForExistence(timeout: 5))
        // Talent point: Might 4 -> 5, points 2 -> 1.
        app.buttons["talent-might-add"].tap()
        XCTAssertTrue(app.staticTexts["1 points to spend"].waitForExistence(timeout: 5))
        // Role switch to Field.
        app.buttons["role-field"].tap()
        // March slot: already primary, so the label reads as assigned.
        XCTAssertTrue(app.buttons["★ Primary"].waitForExistence(timeout: 5))
        capture("commander-detail-after-actions", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Your wardens (3)"].waitForExistence(timeout: 5))
    }

    func testMarchScreenAP() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-march"])
        // The march composer opens on launch; AP cost and counter stated.
        XCTAssertTrue(app.staticTexts["Costs 10 Action Points — you have 100"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["march-counter-hint"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Wardens leading this march"].waitForExistence(timeout: 5))
        capture("march-composer", app)
        // Switch the secondary commander to Bram.
        app.buttons["march-secondary-acc-bram"].tap()
        // Pick troops and march: AP 100 -> 90, march appears on the Wilds.
        let infantry = app.steppers["march-infantry"]
        XCTAssertTrue(infantry.waitForExistence(timeout: 5))
        infantry.buttons["march-infantry-Increment"].tap()
        infantry.buttons["march-infantry-Increment"].tap()
        app.buttons["march-go"].tap()
        XCTAssertFalse(app.buttons["march-go"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["90 / 100 AP"].waitForExistence(timeout: 5))
        capture("wilds-after-march", app)
    }

    func testTroopsScreen() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-troops"])
        // The Train sheet opens on launch: counter legend + tier gates.
        XCTAssertTrue(app.staticTexts["Who beats who"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["beats Ember Riders • loses to Sparkshot Archers"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Inferno locked — Needs Academy Lv 5 (now Lv 4)"].waitForExistence(timeout: 5))
        capture("troops-train", app)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["city-bar-army"].waitForExistence(timeout: 5))
    }

    func testWorldMap() {
        continueAfterFailure = false
        // The world map: the city district inside a scrollable, zoomable
        // world, with the expansion order stated on the map itself.
        let app = launchApp(["--emberfall-acceptance", "--show-worldmap"])
        // Expansion order as built: Capital → Near Wilds → Frost Dens →
        // Alliance Territory → Frostfront → Thaw War.
        XCTAssertTrue(app.staticTexts["Capital"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Near Wilds"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Frost Dens"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Alliance Territory"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Frostfront"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Thaw War"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Unlocks with Alliance (Package B)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.scrollViews["worldmap-scroll"].waitForExistence(timeout: 5))
        // Zoomed out: the whole world — city district, wilds, locked regions.
        app.buttons["worldmap-zoom-world"].tap()
        expectLabel(app.staticTexts["worldmap-zoom-label"], "Whole world")
        capture("worldmap-zoomed-out", app)
        // Zoomed in: the capital district fills the frame.
        app.buttons["worldmap-zoom-city"].tap()
        expectLabel(app.staticTexts["worldmap-zoom-label"], "City")
        capture("worldmap-zoomed-in", app)
        // Drag to pan, then wait: two seconds later the patrol and the
        // windmill have moved — the animated proof capture.
        app.scrollViews["worldmap-scroll"].swipeLeft()
        sleep(2)
        capture("worldmap-animated", app)
        // A stage chip zooms to its region; a den there opens the march composer.
        app.buttons["worldmap-stage-frostDens"].tap()
        expectLabel(app.staticTexts["worldmap-zoom-label"], "Frost Dens")
        // Verification shot (c): panned to a wilds area with an outpost.
        capture("worldmap-wilds", app)
        let nodes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "worldmap-node"))
        let target = nodes.allElementsBoundByIndex.first(where: { $0.isHittable })
        XCTAssertNotNil(target, "a frost den must be tappable at region zoom")
        target!.tap()
        XCTAssertTrue(app.navigationBars["Attack"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        // The capital district opens the City tab (compact badge, no nav bar).
        app.buttons["worldmap-zoom-city"].tap()
        // The zoom + scroll animation settles ~1.25s after the tap; the
        // district button is huge, so its center is only hittable once
        // the scroll has centered it (CI run 48302943892: the tap's hit
        // point was y 455, off-screen, mid-animation). Wait for it to
        // be hittable instead of tapping a mid-animation position.
        let district = app.buttons["worldmap-city-district"]
        XCTAssertTrue(waitHittable(district, timeout: 10))
        district.tap()
        XCTAssertTrue(app.staticTexts["Emberhold"].waitForExistence(timeout: 5))
    }

    /// Poll until the element's center is on screen (inside the
    /// 874x402 landscape frame), up to `timeout` seconds.
    /// waitForExistence only proves the element is in the tree; a huge
    /// or mid-animation element can exist without being tappable.
    /// Poll the FRAME, not isHittable: accessing isHittable on an
    /// off-screen element raises "Failed to determine hittability"
    /// instead of returning false (CI run 48322979969, plot 26).
    /// The frame is safe to read; a center on screen is tappable.
    private func waitHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let f = element.frame
            if f.midX >= 0 && f.midX <= 874 && f.midY >= 0 && f.midY <= 402 { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let f = element.frame
        return f.midX >= 0 && f.midX <= 874 && f.midY >= 0 && f.midY <= 402
    }

    private func dismissWelcomeBack(_ app: XCUIApplication) {
        let welcome = app.buttons["Welcome back"]
        if welcome.waitForExistence(timeout: 3) { welcome.tap() }
    }

    private func expectLabel(_ element: XCUIElement, _ text: String, timeout: TimeInterval = 5) {
        // Poll the label directly. The NSPredicate expectation
        // (label == ...) is flaky for StaticText: it failed in CI run
        // 48322979969 even though the AX dump shows the label IS the
        // expected text ("Whole world"). A direct .label read is
        // reliable.
        XCTAssertTrue(element.waitForExistence(timeout: timeout))
        let end = Date().addingTimeInterval(timeout)
        while Date() < end && element.label != text {
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertEqual(element.label, text)
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        // TRUE LANDSCAPE: XCUIScreen.main.screenshot() stores the frame
        // as 1206x2622 portrait pixels with EXIF orientation 8 (CI runs
        // 48268270220 / 48272160649 / 48278680186) — any viewer that
        // ignores EXIF shows the UI rotated 90 degrees. Bake the
        // orientation into the pixels so the attachment itself is a
        // landscape frame (2622x1206) and no EXIF is needed to read it.
        let image = XCUIScreen.main.screenshot().image
        let size = CGSize(width: image.size.width, height: image.size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        let normalized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        let attachment = XCTAttachment(image: normalized)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
