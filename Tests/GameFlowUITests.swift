import XCTest

// Actual taps in a disposable CI simulator. No mocked game state, purchases,
// auth tokens, clock acceleration, or user-save deletion.
final class EmberfallUITests: XCTestCase {
    func testOfflinePlayerJourney() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.emberfall.game")
        app.launchArguments = ["--verify-city-layout"]
        // Landscape, like the retention tests: the device screenshot
        // is stored as portrait pixels with EXIF orientation 8, and
        // the capture helper below bakes the orientation into the
        // pixels so the attachment is a true landscape frame.
        // NOTE: do NOT set XCUIDevice orientation here — setting
        // landscapeLeft broke the post-Citadel swipeDown: the detail
        // sheet stayed up and the bottom bar was not hittable (CI
        // 48514743370). The capture helper bakes the orientation, so
        // the attachment is upright without rotating the device.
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
        // The native tab strip is gone (Claude A1.1, Commit C) —
        // navigate by the custom 8-action bar on every route.
        app.buttons["city-bar-quests"].tap()
        let trainReward = app.buttons["claim-quest-train"]
        XCTAssertTrue(trainReward.waitForExistence(timeout: 5))
        trainReward.tap()
        XCTAssertFalse(trainReward.exists)
        capture("quest-after-training", app)
        app.buttons["city-bar-wardens"].tap()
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
        // Relaunch lands on the City route, where the bar again
        // navigates — no tab strip anywhere.
        app.buttons["city-bar-wardens"].tap()
        XCTAssertTrue(app.staticTexts["Your wardens (1)"].waitForExistence(timeout: 5))
        app.buttons["city-bar-quests"].tap()
        XCTAssertFalse(app.buttons["claim-quest-train"].exists)
        app.buttons["city-settings"].tap()
        // The shop section sits below the account section; the List
        // virtualizes off-screen rows, so scroll it into view before
        // asserting on its rows. A swipeUp flick overshoots — it
        // throws the List straight to the bottom (scroll bar 100%,
        // shop section scrolled off the top, CI 48473771247). Drag
        // the List up by only ~57pt instead: the shop's first row
        // sits just below the fold, so a short drag reveals it
        // without losing it off the top.
        let settingsList = app.collectionViews.firstMatch
        let dragStart = settingsList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        let dragEnd = settingsList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        dragStart.press(forDuration: 0.1, thenDragTo: dragEnd)
        XCTAssertTrue(app.staticTexts["Purchases aren't available yet. You can keep playing for free."].waitForExistence(timeout: 5))
        capture("settings", app)
        app.buttons["city-bar-city"].tap()
        // The Citadel is a canvas building now (Step 1: the City tab
        // is the isometric world, not the SpriteKit scene) — the old
        // slot:27 node is gone, and no game code is edited to bring
        // it back. Retarget to the canvas Citadel (review addendum
        // fix 10).
        // (1) Wait for the world renderer/camera: the Citadel exists
        // AND is hittable — the canvas has drawn and the camera has
        // settled on the capital. Gate on the scene receipt and a
        // stable frame, not just hittable: a hittable-but-moving
        // Citadel takes the tap to the wrong cell (CI 48482726332).
        let citadel = app.buttons["worldmap-building-citadel"]
        waitForSceneReady(app, receiptId: "citymap-scene-receipt")
        waitForMapReady(app, citadel)
        XCTAssertTrue(citadel.waitForExistence(timeout: 15),
                      "the canvas Citadel must exist once the world renderer is ready")
        XCTAssertTrue(waitForHittable(citadel, timeout: 20),
                      "the Citadel must become hittable once the camera settles on the capital")
        // (3) Tap the actual Citadel. Tap by coordinate at the
        // Citadel's centre, not via the Button element: tapping the
        // AX Button never fired the selection (CI 48501150560 — the
        // Button existed and was hittable, the tap synthesized, but
        // no sheet ever opened, through the Button, the canvas pick,
        // and both sheet presentations). A coordinate tap delivers a
        // raw touch at the sprite's centre, which the canvas pick
        // resolves to the Citadel — the actual Citadel, tapped where
        // it is drawn.
        citadel.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        // (4) The selection opens the Citadel's detail: the building
        // name and its contextual action (an upgrade button, or the
        // max-level note at max level — level-independent, since the
        // fresh realm's Citadel level is not the acceptance seed's).
        XCTAssertTrue(app.staticTexts["Ember Citadel"].waitForExistence(timeout: 5))
        let upgrade = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Upgrade to Lv")).firstMatch
        XCTAssertTrue(upgrade.waitForExistence(timeout: 5) || app.staticTexts["Max level reached"].exists,
                      "the Citadel detail must show its contextual action")
        capture("citadel-detail-after-relaunch", app)
        // (5) The canvas is still interactive after the tap: dismiss
        // the detail and the bottom bar is reachable — the tap did
        // not become a pan or a placement command.
        // Dismiss with a drag that starts well inside the sheet (75%
        // down the screen) and flicks to the bottom edge.
        // app.swipeDown() starts at the screen centre — the medium
        // sheet's top edge — and can miss the sheet entirely: the
        // sheet stayed up and the bar was not hittable in CI
        // 48514743370 and 48521455055, while the same swipe worked
        // in CI 48505294011. A drag from inside the sheet is not
        // subject to that edge.
        let sheetStart = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let sheetEnd = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        sheetStart.press(forDuration: 0.05, thenDragTo: sheetEnd)
        if app.staticTexts["Ember Citadel"].exists {
            app.swipeDown()
        }
        XCTAssertTrue(waitForGone(app.staticTexts["Ember Citadel"], timeout: 5),
                      "the Citadel detail must dismiss")
        XCTAssertTrue(app.buttons["city-bar-train"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-train"].isHittable,
                      "the bottom bar must be reachable after the Citadel tap")
        XCTAssertFalse(app.staticTexts["Build mode — tap a plot to build, or a building to select it."].exists,
                       "the tap must not have entered build mode")
    }

    /// Poll until the element is gone (dismissed), or fail after the
    /// timeout.
    private func waitForGone(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if !element.exists { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return !element.exists
    }

    /// Poll until the element is hittable (rendered and on screen),
    /// or fail after the timeout. Existence alone is not enough: the
    /// camera may still be settling and the element off-screen.
    private func waitForHittable(_ element: XCUIElement, timeout: TimeInterval) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if element.isHittable { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        return element.isHittable
    }

    /// Render gate: wait until the scene receipt reports ready — the
    /// canvas has drawn and the camera has settled. Hittable alone is
    /// not enough: the Citadel can be hittable while the camera is
    /// still animating, and the tap then lands on ground that has
    /// moved under it (CI 48482726332 — Citadel hittable, tap
    /// synthesized, no sheet, receipt gen=0 not-ready).
    private func waitForSceneReady(_ app: XCUIApplication, receiptId: String, timeout: TimeInterval = 20) {
        let receipt = app.descendants(matching: .any)[receiptId]
        XCTAssertTrue(receipt.waitForExistence(timeout: timeout),
                      "scene receipt \(receiptId) must exist")
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if (receipt.value as? String) == "ready" { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("scene never became ready (\(receiptId)): \(receipt.label)")
    }

    /// Render gate: wait until the element is hittable AND its frame
    /// is stable across two polls — the camera has stopped moving.
    /// A hittable-but-moving element takes the tap to the wrong cell.
    private func waitForMapReady(_ app: XCUIApplication, _ element: XCUIElement, timeout: TimeInterval = 20) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout),
                      "map element must exist (camera/render gate)")
        let end = Date().addingTimeInterval(timeout)
        var lastFrame: CGRect?
        var stablePolls = 0
        while Date() < end {
            if element.isHittable {
                let frame = element.frame
                if let last = lastFrame, last == frame {
                    stablePolls += 1
                    if stablePolls >= 2 { return }
                } else {
                    stablePolls = 0
                }
                lastFrame = frame
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        XCTFail("map element never became hittable with a stable frame (camera/render gate)")
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        // TRUE LANDSCAPE (same as the retention tests): app.screenshot()
        // stores the frame as 1206x2622 portrait pixels with EXIF
        // orientation 8 — any viewer that ignores EXIF shows the UI
        // rotated 90 degrees (the citadel-detail capture came back
        // sideways and mostly black). Bake the orientation into the
        // pixels so the attachment itself is a landscape frame
        // (2622x1206) and no EXIF is needed to read it.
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
