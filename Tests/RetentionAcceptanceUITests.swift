import XCTest

// Retention Package A acceptance: drives the new queues / commander /
// troops / Action Points screens via launch args on a seeded mid-run
// realm. Never taps the Citadel (known blocker, separate lane).
// LANDSCAPE: the app is landscape-only and every screenshot here must be
// a landscape frame — portrait screenshots do not count as visual proof.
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

    func testCitySidePanel() {
        continueAfterFailure = false
        // JOB ZERO: the side panel — quest, next unlock, streak, economy —
        // visible during play on the city screen, not buried in a sheet.
        let app = launchApp(["--emberfall-acceptance"])
        XCTAssertTrue(app.staticTexts["Raise a building"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Inferno troops"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["7-day streak"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.scrollViews["side-panel"].waitForExistence(timeout: 5))
        capture("city-side-panel", app)
        // The economy card sits at the bottom of the panel: scroll it into
        // view and verify a real production rate (food: Farm Lv 3 + harvest).
        app.scrollViews["side-panel"].swipeUp()
        XCTAssertTrue(app.staticTexts["+2405/hr"].waitForExistence(timeout: 5))
        capture("city-side-panel-economy", app)
        // The quest card opens the Quests tab.
        app.buttons["side-panel-quest"].tap()
        XCTAssertTrue(app.navigationBars["Quests"].waitForExistence(timeout: 5))
    }

    func testQueuesScreen() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-queues"])
        XCTAssertTrue(app.staticTexts["Keep every queue busy"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Stone Walls → Lv 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["War Drills"].waitForExistence(timeout: 5))
        capture("queues", app)
        // Every queue row has a working speedup.
        let speedup = app.buttons["Speed up"].firstMatch
        XCTAssertTrue(speedup.waitForExistence(timeout: 5))
        speedup.tap()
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
        XCTAssertTrue(app.buttons["Train"].waitForExistence(timeout: 5))
    }

    private func dismissWelcomeBack(_ app: XCUIApplication) {
        let welcome = app.buttons["Welcome back"]
        if welcome.waitForExistence(timeout: 3) { welcome.tap() }
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        // Screen capture, not app capture: XCUIApplication.screenshot()
        // in this landscape-only app returns a 402x402pt square crop of
        // the window, not the full frame (CI run 48262949105). The screen
        // capture holds the whole landscape window.
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
