import XCTest

// Actual taps in a disposable CI simulator. No mocked game state, purchases,
// auth tokens, clock acceleration, or user-save deletion.
final class EmberfallUITests: XCTestCase {
    func testOfflinePlayerJourney() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.emberfall.game")
        app.launchArguments = ["--verify-city-layout"]
        app.launch()
        // The startup smoke and this launch share the disposable simulator.
        // Real away gains can legitimately present before onboarding resumes.
        let firstWelcome = app.buttons["Welcome back"]
        if firstWelcome.waitForExistence(timeout: 3) { firstWelcome.tap() }
        XCTAssertTrue(app.buttons["Next"].waitForExistence(timeout: 15))
        capture("onboarding", app)
        app.buttons["Next"].tap()
        app.buttons["Next"].tap()
        app.buttons["Begin"].tap()
        XCTAssertTrue(app.buttons["Train"].waitForExistence(timeout: 5))
        capture("city", app)
        app.buttons["Train"].tap()
        let infantry = app.steppers["train-infantry"]
        XCTAssertTrue(infantry.waitForExistence(timeout: 5))
        infantry.buttons["train-infantry-Increment"].tap()
        infantry.buttons["train-infantry-Increment"].tap()
        app.buttons["Train (10 troops)"].tap()
        let speedup = app.buttons["Speed up"].firstMatch
        if !speedup.isHittable { app.swipeUp() }
        XCTAssertTrue(speedup.waitForExistence(timeout: 5))
        speedup.tap()
        app.tabBars.buttons["Quests"].tap()
        let trainReward = app.buttons["claim-quest-train"]
        XCTAssertTrue(trainReward.waitForExistence(timeout: 5))
        trainReward.tap()
        XCTAssertFalse(trainReward.exists)
        capture("quest-after-training", app)
        app.tabBars.buttons["Wardens"].tap()
        app.buttons["Summon 1×"].tap()
        XCTAssertTrue(app.buttons["Welcome them"].waitForExistence(timeout: 5))
        capture("summon-result", app)
        app.buttons["Welcome them"].tap()
        XCTAssertTrue(app.staticTexts["Your wardens (1)"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        let welcome = app.buttons["Welcome back"]
        if welcome.waitForExistence(timeout: 3) { welcome.tap() }
        XCTAssertFalse(app.buttons["Begin"].exists)
        app.tabBars.buttons["Wardens"].tap()
        XCTAssertTrue(app.staticTexts["Your wardens (1)"].waitForExistence(timeout: 5))
        app.tabBars.buttons["Quests"].tap()
        XCTAssertFalse(app.buttons["claim-quest-train"].exists)
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Purchases aren't available yet. You can keep playing for free."].waitForExistence(timeout: 5))
        capture("settings", app)
        app.tabBars.buttons["City"].tap()
        // The shipped fresh realm places its Citadel at slot 27.
        let citadelElements = app.otherElements.matching(identifier: "slot:27")
        XCTAssertTrue(citadelElements.firstMatch.waitForExistence(timeout: 5))
        // SpriteKit exposes both the zero-size building container and its
        // visible tile with this name. Tap the actual on-screen hit target.
        guard let citadelTile = citadelElements.allElementsBoundByIndex.first(where: { $0.isHittable }) else {
            XCTFail("The saved Citadel must have a visible, tappable tile")
            return
        }
        citadelTile.tap()
        XCTAssertTrue(app.staticTexts["Ember Citadel"].waitForExistence(timeout: 5))
        capture("citadel-detail-after-relaunch", app)
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
