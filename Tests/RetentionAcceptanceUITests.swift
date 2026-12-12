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
        // --rearm-queues rearms timers without opening the sheet:
        // earlier tests' real time can complete the seeded build
        // first on slow runners (CI 48903134204).
        let app = launchApp(["--emberfall-acceptance", "--rearm-queues"])
        // Top band: the compact city badge + resources + hero entry.
        XCTAssertTrue(app.staticTexts["Emberfall"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["city-hero-chip"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-builder-status"].waitForExistence(timeout: 5))
        // §5.4: AP lives in the top band badge, and the active march
        // is always visible (continuous play). The "AP 100/100" text
        // is the LABEL of the AP button (the identifier lives on its
        // container), never a StaticText — querying staticTexts can
        // never match (CI run 48420922600). Round 4: the next-unlock
        // chip is deleted (it duplicated the quest chip); the next
        // unlock still shows in the quest strip's expanded state and
        // in the Quests tab.
        XCTAssertTrue(app.buttons["AP 100/100"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["active-march-strip"].waitForExistence(timeout: 5))
        // The quest strip starts collapsed: the quest title only.
        // (The title is the quest card BUTTON's label, not a separate
        // StaticText — a bare Text as a Button label exposes only the
        // button in the AX tree, CI run 48290609287 hierarchy.)
        // Kingdom slice 1: the seeded realm has a build running, so
        // the pill reads the in-progress countdown, never "0/1" alone.
        XCTAssertTrue(app.buttons["city-quest-card"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@ AND label MATCHES %@", "Raise a building", ".*[0-9]+:[0-9][0-9].*")).firstMatch // slice11 countdown-first
            .waitForExistence(timeout: 5),
            "quest pill must show the running build's countdown")
        // Slice 1 trimmed (other-guys r2): NO left-edge slot column
        // (slice 6 queue pill instead); idle queues badge
        // the existing bottom-bar icons. All three queues are busy
        // in the seed, so no badge shows.
        XCTAssertFalse(app.buttons["city-slot-build"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["city-bar-badge-build"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["city-bar-badge-train"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["city-bar-badge-research"].exists)
        // Floating timer chip over the walls under construction.
        XCTAssertTrue(app.descendants(matching: .any)["worldmap-timer-build-acc-walls"]
            .waitForExistence(timeout: 5),
            "in-world timer chip must float over the building under construction")
        // Bottom action bar (§5.4 eight) + zoom controls, on screen.
        XCTAssertTrue(app.buttons["city-bar-city"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-world"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-build"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-train"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-march"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-wardens"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-alliance"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-bar-quests"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-zoom-in"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-zoom-out"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["city-zoom-home"].waitForExistence(timeout: 5))
        capture("city-hud", app)
        // Expand the strip: next unlock, streak, economy (food: Farm Lv 3 + harvest).
        app.buttons["city-quest-collapse"].tap()
        XCTAssertTrue(app.staticTexts["Inferno troops"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["3-day streak"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["+2405/hr"].waitForExistence(timeout: 5))
        capture("city-hud-expanded", app)
        // Collapse again, then build mode: the cell grid appears and
        // an empty cell offers the Build sheet (duplicates allowed).
        app.buttons["city-quest-collapse"].tap()
        app.buttons["city-bar-build"].tap()
        // Cell (60,62) is empty in the spread seed (west of the
        // Citadel's 3x3 footprint) — the old slot-26 plot is gone
        // with the 8x8 lattice (Claude A2.7).
        let plot = app.buttons["city-cell-60-62"]
        XCTAssertTrue(plot.waitForExistence(timeout: 5))
        capture("city-build-mode", app)
        // Entering build mode zooms to the district fit and scrolls to
        // the capital (~1s to settle); the cell is off-screen until
        // then (CI run 48310048123: plot 26 at x -107 mid-scroll).
        // Let the scroll settle, then tap directly: polling the frame
        // is too slow to be useful (each AX re-resolve takes ~3.4s in
        // run 48329955207, so a 10s poll only samples ~3 times).
        settle(seconds: 3)
        plot.tap()
        XCTAssertTrue(app.navigationBars["Build"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sunfield Farm"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        // Build mode off again, then the World switch (no nav bar
        // on the World tab any more — §5.4 layout, the map is the tab).
        app.buttons["city-bar-build"].tap()
        app.buttons["city-bar-world"].tap()
        XCTAssertTrue(app.buttons["worldmap-zoom-world"].waitForExistence(timeout: 5))
    }

    func testQueuesScreen() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-queues"])
        XCTAssertTrue(app.staticTexts["Keep every queue busy"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Stone Walls → Lv 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["War Drills"].waitForExistence(timeout: 5))
        capture("queues", app)
        // Every queue row has a working speedup. Take the first
        // Hittable one: the City tab's queue pill also has a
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
        // XP is not a fixed 40: earlier tests in this suite march the
        // seeded realm and victories grant warden XP into the shared
        // save (frontier landmark, Dec 11 CI). Parse before/after.
        let xpText = app.staticTexts.matching(NSPredicate(format: "label CONTAINS '/ 1,200 XP'")).firstMatch
        XCTAssertTrue(xpText.waitForExistence(timeout: 5))
        let xpBefore = Int(xpText.label.split(separator: " ").first ?? "") ?? -1
        XCTAssertGreaterThanOrEqual(xpBefore, 0)
        capture("commander-detail", app)
        // Drill: +50 XP for 100 food.
        app.buttons["commander-drill"].tap()
        XCTAssertTrue(app.staticTexts["\(xpBefore + 50) / 1,200 XP"].waitForExistence(timeout: 5))
        // Skill upgrade with tomes + gold. Level/tomes are not
        // fixed constants in the shared seeded realm (march tome
        // grants land here); parse before, assert level +1.
        let skillText = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH 'Lv ' AND label CONTAINS 'Tomes'")).firstMatch
        XCTAssertTrue(skillText.waitForExistence(timeout: 5))
        let skillBefore = Int(skillText.label.dropFirst(3).prefix(1)) ?? -1
        XCTAssertGreaterThanOrEqual(skillBefore, 1)
        app.buttons["skill-upgrade-0"].tap()
        let upgraded = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Lv \(skillBefore + 1)/5")).firstMatch
        if !upgraded.waitForExistence(timeout: 5) {
            app.buttons["skill-upgrade-0"].tap()
            XCTAssertTrue(upgraded.waitForExistence(timeout: 5))
        }
        // Talent point: Might 4 -> 5, points 2 -> 1.
        app.buttons["talent-might-add"].tap()
        XCTAssertTrue(app.staticTexts["1 points to spend"].waitForExistence(timeout: 5))
        // Role switch to Field.
        app.buttons["role-field"].tap()
        // March slot: already primary, so the label reads as assigned.
        XCTAssertTrue(app.buttons["★ Primary"].waitForExistence(timeout: 5))
        capture("commander-detail-after-actions", app)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["Your wardens (3/13)"].waitForExistence(timeout: 5))
        // Kingdom slice 1: the other 10 wardens sit greyed as holes.
        let holes = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier == %@", "commander-hole"))
        XCTAssertTrue(holes.firstMatch.waitForExistence(timeout: 5),
                      "unowned wardens must show as greyed roster holes")
        capture("roster-holes", app)
    }

    func testCompletionFX() {
        continueAfterFailure = false
        // Kingdom slice 1: the completion lab lands the walls ~6s
        // after launch; the toast names it and the build slot flips
        // to its amber idle badge on the Build icon.
        let app = launchApp(["--emberfall-acceptance", "--show-completion"])
        XCTAssertTrue(app.descendants(matching: .any)["city-completion-toast"]
            .waitForExistence(timeout: 150),
            "completion toast must appear when the build lands")
        capture("completion-moment", app)
        // The build queue is now idle: amber badge on the Build icon.
        XCTAssertTrue(app.descendants(matching: .any)["city-bar-badge-build"]
            .waitForExistence(timeout: 5),
            "idle build queue must badge the bottom-bar Build icon")
    }

    /// Pinned framings (other-guys r2): the same three captures
    /// every round so before/after numbers stay comparable —
    /// city-at-rest (no build mode, no toast, no sheet),
    /// world-zoom, city-build. Plain launch, onboarding handled
    /// the way GameFlow handles it.
    // Sorts FIRST alphabetically (r5 N9): pinned framings incl.
    // world-zoom must land inside the 1200s capture budget, not
    // 6th behind testCityHUD's 266-437s.
    func testAPinnedFramings() {
        continueAfterFailure = false
        let app = launchApp([])
        let welcome = app.buttons["Welcome back"]
        if welcome.waitForExistence(timeout: 3) { welcome.tap() }
        if app.buttons["Next"].waitForExistence(timeout: 5) {
            app.buttons["Next"].tap()
            if app.buttons["Next"].waitForExistence(timeout: 3) { app.buttons["Next"].tap() }
            if app.buttons["Begin"].waitForExistence(timeout: 3) { app.buttons["Begin"].tap() }
        }
        XCTAssertTrue(app.buttons["city-bar-city"].waitForExistence(timeout: 15))
        capture("city-at-rest", app)
        app.buttons["city-bar-world"].tap()
        XCTAssertTrue(app.buttons["city-bar-city"].waitForExistence(timeout: 5))
        capture("world-zoom", app)
        app.buttons["city-bar-city"].tap()
        XCTAssertTrue(app.buttons["city-bar-build"].waitForExistence(timeout: 5))
        app.buttons["city-bar-build"].tap()
        capture("city-build", app)
    }

    /// Kingdom slice 2: welcome-back receipt with capped bank,
    /// fill meter, completed work; Later keeps the collect chip;
    /// chip collects once and disappears.
    func testBankWelcomeBack() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "app.emberfall.game")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launchArguments = ["--emberfall-acceptance", "--show-bank"]
        app.launch()
        XCTAssertTrue(app.staticTexts["away-summary"].waitForExistence(timeout: 15),
                      "welcome-back receipt must show")
        XCTAssertTrue(app.staticTexts["Away 14h 02m · Banked 8h 00m (capped)"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["away-bank-meter"].exists)
        capture("welcome-back-bank", app)
        app.buttons["away-later"].tap()
        XCTAssertTrue(app.buttons["city-bank-chip"].waitForExistence(timeout: 5),
                      "dismissing keeps the collect chip on the city frame")
        capture("city-bank-chip", app)
        app.buttons["city-bank-chip"].tap()
        XCTAssertTrue(app.buttons["city-bank-chip"].waitForNonExistence(timeout: 5),
                      "collect drains the bank and removes the chip")
    }

    /// Kingdom slice 4: the frontier landmark is on the map with
    /// its name, and its composer states kind, reward and renewal
    /// before the player commits AP.
    // Sorts early with pinned framings: frontier captures must
    // land inside the 1200s budget (r5 N9 lesson applied).
    func testAFrontierLandmark() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-worldmap", "--show-frontier"])
        XCTAssertTrue(app.navigationBars["Attack"].waitForExistence(timeout: 15),
                      "landmark composer must auto-open")
        XCTAssertTrue(app.staticTexts["Rimehold"].waitForExistence(timeout: 5))
        let kind = app.staticTexts["march-node-kind"]
        XCTAssertTrue(kind.waitForExistence(timeout: 5))
        XCTAssertTrue(kind.label.contains("frontier landmark"),
                      "composer must name the landmark, got: \(kind.label)")
        let reward = app.staticTexts["march-reward-line"]
        XCTAssertTrue(reward.waitForExistence(timeout: 5))
        XCTAssertTrue(reward.label.contains("tomes") && reward.label.contains("renews"),
                      "composer must state reward + renewal, got: \(reward.label)")
        capture("frontier-landmark", app)
        app.buttons["Cancel"].tap()
        let landmark = app.buttons["worldmap-node-holding-rimehold"]
        XCTAssertTrue(landmark.waitForExistence(timeout: 5),
                      "landmark must exist on the map")
        XCTAssertTrue(landmark.label.contains("Rimehold"),
                      "landmark AX label must carry its name, got: \(landmark.label)")
        capture("frontier-map", app)
    }

    /// Kingdom slice 5: earned banner preview + equip in
    /// Quests, pennants on the real walls. Sorts early (testA)
    /// so captures land inside the 1200s budget.
    func testACosmeticBanner() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-cosmetics"])
        XCTAssertTrue(app.staticTexts["Wall banners"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Emberfall Banner"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["banner-preview-banner-frostwatch"]
            .waitForExistence(timeout: 5), "banner preview must render")
        capture("cosmetic-banners", app)
        // Equip the other earned banner; state flips on the row.
        app.buttons["equip-banner-frostwatch"].tap()
        XCTAssertTrue(app.staticTexts["banner-state-banner-frostwatch"]
            .waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["banner-state-banner-frostwatch"].label,
                       "Flying on your walls")
        capture("cosmetic-equipped", app)
        // Pennants fly on the real walls in the city frame.
        app.buttons["city-bar-city"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["worldmap-equipped-banner"]
            .waitForExistence(timeout: 10),
            "equipped banner pennants must fly on the walls")
        capture("cosmetic-walls", app)
    }

    /// Kingdom slice 6 (team decision Dec 11): the active queue
    /// is a right-edge floating pill, not a full-width banner.
    /// Collapsed it carries label + countdown + Speed up; tapping
    /// expands to All queues (and Cancel for build queues).
    /// Sorts early (testA) so captures land inside the budget.
    func testAQueuePill() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance"])
        let pill = app.buttons["city-queue-pill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 15),
                      "queue pill must show on the city frame")
        XCTAssertTrue(pill.isHittable, "queue pill must be tappable")
        // Right-edge float, not a banner: the pill toggle sits in
        // the right half and is far narrower than the frame.
        XCTAssertGreaterThan(pill.frame.minX, app.frame.width * 0.4,
                             "queue pill must float at the right edge, frame: \(pill.frame)")
        XCTAssertLessThan(pill.frame.width, app.frame.width * 0.45,
                          "queue pill must not span the frame, frame: \(pill.frame)")
        // Speed up is reachable collapsed — no expand first.
        let speedup = app.buttons["Speed up"].firstMatch
        XCTAssertTrue(speedup.waitForExistence(timeout: 5))
        XCTAssertTrue(speedup.isHittable,
                      "Speed up must be hittable on the collapsed pill")
        capture("queue-pill", app)
        // Expand: All queues action appears; collapse hides it.
        pill.tap()
        XCTAssertTrue(app.buttons["city-queue-all"].waitForExistence(timeout: 5),
                      "expanded pill must offer All queues")
        capture("queue-pill-expanded", app)
        pill.tap()
        XCTAssertTrue(app.buttons["city-queue-all"].waitForNonExistence(timeout: 5),
                      "collapsing must hide the expanded actions")
        // Expand again and take All queues to the Queues sheet.
        pill.tap()
        XCTAssertTrue(app.buttons["city-queue-all"].waitForExistence(timeout: 5))
        app.buttons["city-queue-all"].tap()
        XCTAssertTrue(app.staticTexts["Keep every queue busy"].waitForExistence(timeout: 10),
                      "All queues must open the Queues sheet")
        capture("queue-pill-queues-sheet", app)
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
        // The troop rows are explicit +/- Buttons (not a Stepper — its
        // sub-buttons do not reliably register taps in the sheet's
        // ScrollView, CI run 48362163726). Tap Increment by identifier.
        let increment = app.buttons["march-infantry-Increment"]
        XCTAssertTrue(increment.waitForExistence(timeout: 5))
        // r6: one of two taps can miss on the taller composer
        // (reward line shifted rows; "Your formation" passed at
        // x1). Tap until the formation reads x2, bounded.
        for _ in 0..<4 {
            if app.staticTexts["×2 Ashguard"].exists { break }
            increment.tap()
            _ = app.staticTexts["Your formation"].waitForExistence(timeout: 2)
        }
        // The formation preview appears once troops are picked: the
        // army as soldiers, with the real count label. The row's
        // identifier propagates to its children, so the row is not an
        // Other element — assert the header + count label instead
        // (CI run 48420922600).
        XCTAssertTrue(app.staticTexts["Your formation"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES %@", "×[2-9] Ashguard")).firstMatch.waitForExistence(timeout: 5),
                      "formation label missing; formation header exists: \(app.staticTexts["Your formation"].exists)")
        app.buttons["march-go"].tap()
        // Dismiss stalls 1-3s+ on loaded runners (world re-render);
        // CI 48879623981 exceeded the old 3s window with the march
        // itself fine. 10s is the sheet-dismiss budget, not a pass
        // for a stuck sheet.
        XCTAssertTrue(app.buttons["march-go"].waitForNonExistence(timeout: 10),
                      "march sheet must dismiss after March!")
        // AP 100 -> 90, now in the top band badge (§5.4: no AP rail).
        XCTAssertTrue(app.buttons["AP 90/100"].waitForExistence(timeout: 5))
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
        XCTAssertTrue(app.buttons["city-bar-train"].waitForExistence(timeout: 5))
    }

    // r7: sorts early so the 1800s kill cannot orphan it.
    func testAWorldMap() {
        continueAfterFailure = false
        // The world map: the city district inside a zoomable world,
        // with the expansion order stated on the map itself. The
        // expansion strip is gone (v2 Priority 1): the growth order
        // now lives on the region labels + the quest/next-unlock chips.
        let app = launchApp(["--emberfall-acceptance", "--show-worldmap"])
        // Region labels on the map: Frost Dens (a button — the
        // map-native dens trigger) + the locked regions (title +
        // requirement). "Capital" is the CAPITAL edge pill; the
        // district button is the proof the capital is here.
        XCTAssertTrue(app.buttons["worldmap-region-frostDens"].waitForExistence(timeout: 15),
                      "the Frost Dens label must exist at World zoom")
        XCTAssertTrue(app.staticTexts["Alliance Territory"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Frostfront"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Thaw War"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Unlocks with Alliance (Package B)"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["worldmap-city-district"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["worldmap-quest-chip"].waitForExistence(timeout: 5))
        // Round 4: the next-unlock chip is deleted (it duplicated the
        // quest chip); the next unlock still shows in the quest
        // strip's expanded state and in the Quests tab.
        XCTAssertTrue(app.buttons["worldmap-zoom-world"].waitForExistence(timeout: 5))
        // Zoomed out: the whole world — city district, wilds, locked regions.
        // The active pill IS the mode indicator (§6(e)): no duplicate
        // mode label while a preset is active. The scene receipt gates
        // the capture (v2 Priority 2): the district + a wilds marker
        // must be rendered in the unobstructed map area for the
        // CURRENT camera — never a blank frame (§6(i)).
        app.buttons["worldmap-zoom-world"].tap()
        waitForPillActive(app.buttons["worldmap-zoom-world"])
        XCTAssertFalse(app.staticTexts["worldmap-zoom-label"].exists)
        waitForSceneReady(app, receiptId: "worldmap-scene-receipt")
        waitForMapReady(app, app.buttons["worldmap-city-district"])
        capture("worldmap-zoomed-out", app)
        // Zoomed in: the capital district fills the frame. The receipt
        // (City mode) requires the actual Citadel + a neighboring
        // structure on terrain.
        app.buttons["worldmap-zoom-city"].tap()
        waitForPillActive(app.buttons["worldmap-zoom-city"])
        XCTAssertFalse(app.staticTexts["worldmap-zoom-label"].exists)
        waitForSceneReady(app, receiptId: "worldmap-scene-receipt")
        waitForMapReady(app, app.buttons["worldmap-city-district"])
        capture("worldmap-zoomed-in", app)
        // Drag to pan, then wait: two seconds later the patrol and the
        // windmill have moved — the animated proof capture. The swipe
        // lands on the map itself (the centre of the screen is the
        // viewport now that there is no scroll view).
        app.swipeLeft()
        sleep(2)
        capture("worldmap-animated", app)
        // Back to World framing, then a tap on the Frost Dens region
        // label focuses the live den cluster (§6(i)) — the label is
        // the map-native dens trigger now that the expansion strip
        // is gone. The receipt (Dens mode) requires the focused den
        // cluster + a marker + a reachable route.
        app.buttons["worldmap-zoom-world"].tap()
        waitForPillActive(app.buttons["worldmap-zoom-world"])
        let densLabel = app.buttons["worldmap-region-frostDens"]
        XCTAssertTrue(densLabel.waitForExistence(timeout: 10),
                      "the Frost Dens label must exist at World zoom")
        densLabel.tap()
        waitForDensMode(app)
        waitForSceneReady(app, receiptId: "worldmap-scene-receipt")
        waitForDensReady(app)
        capture("worldmap-wilds", app)
        let nodes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "worldmap-node"))
        let target = nodes.allElementsBoundByIndex.first(where: { isSafelyHittable($0, in: app) })
        XCTAssertNotNil(target, "a frost den must be tappable at region zoom")
        target!.tap()
        XCTAssertTrue(app.navigationBars["Attack"].waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
        // The capital district opens the City tab (compact badge, no nav bar).
        app.buttons["worldmap-zoom-city"].tap()
        // The camera settles on the capital; the district polygon is
        // large, so its center is only hittable once the camera has
        // settled. The receipt gates it first, then the stable frame.
        let district = app.buttons["worldmap-city-district"]
        waitForSceneReady(app, receiptId: "worldmap-scene-receipt")
        waitForMapReady(app, district)
        district.tap()
        XCTAssertTrue(app.staticTexts["Emberfall"].waitForExistence(timeout: 5))
    }

    func testStageLab() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-stage-lab"])
        // Same-type side-by-side: Farm at Lv 2 / 3 / 5, plus the
        // stage 2/3 cluster. The terrain A/B is on the same screen.
        XCTAssertTrue(app.staticTexts["Sunfield Farm — Lv 2 · Stage 1"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Sunfield Farm — Lv 3 · Stage 2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sunfield Farm — Lv 5 · Stage 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["District ground — after (seamless green grass)"].waitForExistence(timeout: 5))
        capture("stage-side-by-side", app)
        capture("terrain-ab", app)
    }

    func testTroopLab() {
        continueAfterFailure = false
        let app = launchApp(["--emberfall-acceptance", "--show-troop-lab"])
        // 12 soldiers in one Inferno uniform, with role silhouettes
        // and the count labels.
        // The lab's identifier sits on its outer VStack, which is
        // not an Other element — assert the header + count labels
        // instead (CI run 48420922600).
        XCTAssertTrue(app.staticTexts["Troop formation — one Inferno uniform, every soldier different"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Ashguard ×6"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Sparkshot Archers ×3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Ember Riders ×3"].waitForExistence(timeout: 5))
        capture("troop-formation", app)
    }

    /// Frame-validity guard (CI run 48420922600): isHittable THROWS
    /// ("Activation point invalid") on an off-screen element instead
    /// of returning false, so never touch it until the frame is
    /// non-empty and intersects the app frame.
    private func isSafelyHittable(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        guard element.exists else { return false }
        let f = element.frame
        guard f.width > 0, f.height > 0, f.intersects(app.frame) else { return false }
        return element.isHittable
    }

    /// Scene receipt gate (v2 Priority 2): wait until the 1x1 receipt
    /// view reports "ready" — required content present, target bounds
    /// intersecting the unobstructed map area, two completed stable
    /// render cycles on the same target/snapshot. Fails loudly with
    /// the receipt's diagnostics (centre/zoom, viewport, chunk
    /// counts, entity ids) instead of capturing a blank frame.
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

    /// Render gate (review §6(i)): wait until the named map element
    /// exists, is hittable (rendered and on screen), and its frame is
    /// stable across two polls — the camera has settled and the canvas
    /// has drawn. Fails loudly with diagnostics instead of capturing
    /// a blank/white frame. The AX re-resolve is slow (~3.4s), so the
    /// timeout is generous.
    private func waitForMapReady(_ app: XCUIApplication, _ element: XCUIElement, timeout: TimeInterval = 60) {
        XCTAssertTrue(element.waitForExistence(timeout: timeout),
                      "map element must exist (camera/render gate)")
        let end = Date().addingTimeInterval(timeout)
        var lastFrame: CGRect?
        var stablePolls = 0
        while Date() < end {
            if isSafelyHittable(element, in: app) {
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

    /// Render gate for the Frost Dens capture (review §6(i)): at least
    /// one den node must be hittable (rendered and on screen) before
    /// the capture fires — otherwise the shot is empty snow again.
    private func waitForDensReady(_ app: XCUIApplication, timeout: TimeInterval = 60) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            let nodes = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "worldmap-node"))
            if nodes.allElementsBoundByIndex.contains(where: { isSafelyHittable($0, in: app) }) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        XCTFail("no frost den node became hittable (camera/render gate)")
    }

    /// Focus gate: after the Frost Dens label tap, the receipt's mode
    /// must actually become "dens". The old flow passed vacuously —
    /// the tap silently did nothing, the receipt stayed ready from
    /// the World preset, a den node was hittable somewhere, and the
    /// wilds capture came back as the World preset (CI 48505294011).
    /// A focus that does not move the camera fails here, loudly.
    private func waitForDensMode(_ app: XCUIApplication, timeout: TimeInterval = 10) {
        let receipt = app.descendants(matching: .any)["worldmap-scene-receipt"]
        XCTAssertTrue(receipt.waitForExistence(timeout: timeout),
                      "scene receipt must exist for the dens focus gate")
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if (receipt.label).contains("mode=dens") { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("the Frost Dens label tap never focused the dens (receipt: \(receipt.label))")
    }

    /// Wait for a zoom preset pill to report "active" (review §6(e):
    /// the active pill IS the mode indicator). Polls the accessibility
    /// value; the AX re-resolve is slow, so the timeout is generous.
    private func waitForPillActive(_ pill: XCUIElement, timeout: TimeInterval = 10) {
        XCTAssertTrue(pill.waitForExistence(timeout: timeout))
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if (pill.value as? String) == "active" { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("zoom pill never reported active: \(pill.identifier)")
    }

    /// Run the runloop for a fixed duration, letting a camera scroll
    /// settle before the next tap. Used where polling the element is
    /// too slow (each AX re-resolve takes seconds on this tree).
    private func settle(seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func dismissWelcomeBack(_ app: XCUIApplication) {
        // Slice 2: the receipt dismisses via Later (bank kept) —
        // never Collect, which would drain a seeded bank mid-suite.
        let later = app.buttons["away-later"]
        if later.waitForExistence(timeout: 3) { later.tap(); return }
        let welcome = app.buttons["Welcome back"]
        if welcome.waitForExistence(timeout: 3) { welcome.tap() }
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
