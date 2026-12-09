## 2026-09-30 - Unwrap required offline starter configuration

Native compilation reached fresh-state construction and found five accesses through optional starter configuration. Explicitly require starter only for bundled offline game creation, preserving the optional server config contract and all existing bundled values. Validated that bundled resource/troop fields exist; malformed offline packages fail explicitly rather than inventing starter balances.

## 2026-09-30 - Repair native sprite and away-sheet compilation

The next actual compiler pass found an optional SKSpriteNode texture dereference and an incorrect AwaySheet argument label. Use the image-created sprite's initial size for scaling and pass values: to the existing sheet. No theme assets or offline resource values changed.

## 2026-09-30 - Correct theme helper argument labels

After duplicate-helper and WebSocket construction fixes compiled, native compilation reached four enemy/commander image lookups missing the existing name: argument label. Corrected those call sites without changing the theme keys or artwork.

## 2026-09-30 - Repair duplicate helper and WebSocket construction

Keep the single safe Array subscript in Net/Models.swift and remove its duplicate UI declaration. GameState, already a singleton, owns one WSClient instance rather than referring to a nonexistent shared property. Checkout remains disabled.

## 2026-09-30 — Unsigned native simulator verification

Added a free public macOS compile/startup workflow, evidence capture, and a shared Xcode scheme where missing. Supports opening the existing game on Henry's MacBook without App Store submission. No paid service, signing or purchase. Build status is reported separately from full gameplay acceptance.

# Changelog

## December 9, 2026 — Step 1 (review §7.1): 2:1 isometric world + camera (vertical slice)
ChatGPT's four-question review (2.75/10 → 8.75/10 goal) is now the build plan
(emberfall-review.md, 552 lines). Step 0 (baseline, Power shield fix, asset
manifest, audit) landed as eafbda4 / tag emberfall-step0-baseline-20261209.
This commit is Step 1: the single world state on a 2:1 isometric renderer.
- PROJECTION: P(u,v) = (32*(u-v)+4096, 16*(u+v)); tile 64x32 at zoom 1.0;
  world 128x128 cells, canvas 8192x4096 (WorldMapGeometry + WorldCamera,
  pure math, offline-tested incl. project/unproject round-trip). Replaces
  the 0.62 tilt. Camera: zoom 0.18–2.20, City preset 0.65, World preset
  0.30, +/− step x1.20 (review §3.3).
- TERRAIN: a Canvas draws one diamond tile per cell (16,384 diamonds),
  biome by region (city ground / snow / ice / grassland), the World Pack
  texture skewed into each diamond by an affine transform; the river is
  a diagonal band of river tiles, the frozen pond one diamond image.
  The old rect-based square tile grid and the water layer are gone.
- REGIONS: Capital 16x16 cells at the world centre; Near Wilds north,
  Frost Dens northeast, Alliance southeast, Frostfront / Thaw War at the
  far edges. Roads are cell polylines (dirt bed + diamond road tiles).
  Scatter, resource nodes, dens nodes, fences, patrols and marches are
  all in cell coordinates. The build grid is diamond plots (contentShape
  = the diamond, so adjacent plots never steal a tap).
- TEST HARNESS: the plot/district taps now wait a fixed 3s for the
  camera scroll to settle, then tap directly. Polling the frame is too
  slow (each AX re-resolve takes ~3.4s, run 48329955207), and isHittable
  throws on off-screen elements (run 48322979969). Run 48329955207:
  offline 249 pass, retention 4/6 (the two failures are these two taps),
  GameFlow line 59 (known slot:27). The expectLabel direct-poll fix
  (2ec1d54) works — the worldmap test now passes the zoom-label assert.
- NOT YET (follow-ups, not in this commit): chunk streaming / LOD /
  performance profiling on a real device (Step 7); the 8-action bottom
  bar (City, World, Build, Train, March, Wardens, Alliance, Quests —
  the bar still has the 5 MAP-SPEC actions); world-cell placement with
  footprints (Step 2); the free season track (Step 5).

## December 9, 2026 — world map + camera + Batch 1 / World Pack wiring (MAP-SPEC, Henry-approved)
Henry approved the world-map mock Dec 9 ~03:05 PT and gave the map/camera/
expansion spec (EMBERFALL-MAP-SPEC-2026-12-09.md). This build lands it.
- CAMERA + MAP: the city is one district of a scrollable, zoomable tilted
  world (tilt 0.62, three connected scales: close city / district /
  world). Pinch/scroll zoom, drag to pan, on-screen +/−/HOME, animated
  zoom presets (WorldCamera pure math, offline-tested). Territory
  unlocks in order: Capital → Near Wilds → Frost Dens → Alliance →
  Frostfront → Thaw War.
- CITY HUD replaces the side panel (design review): the tilted world is
  edge-to-edge; the HUD is a compact top band (city badge + resources +
  streak + hero chip + Offline pill), a collapsible quest strip
  (quest + next unlock + streak + economy when expanded), a builder
  status, and a bottom action bar (Build, Army, Research, Alliance,
  World) shared by the City and World Map tabs. No nav bar on the City
  tab; the compact Emberhold badge replaces the heading.
- BUILDINGS: placeable, DUPLICATES allowed — farms, lumber, quarries and
  goldmints can be built more than once; each adds its level to
  production (LocalSim.build + applyProduction, offline-tested). Unique
  structures (citadel, barracks, academy, walls) stay one-off. The old
  8×8 fixed grid is dead; plots are the placement surface, the grid
  shows only in build mode. Placement flow works: place → constructs
  in-world (scaffolding + dust) → operates.
- BATCH 1 WIRING APPROVED under this spec: the 8 building sprites wire
  in as stage-1 placeable buildings (theme.buildingSprite), and the 4
  resource icons are the HUD resource icons. Buildings change with
  level: the sprite stage changes at Lv 3 and Lv 5 and the block grows
  5% per level.
- WORLD PACK WIRED: 6 terrain tiles (city, city variant, wilds snow,
  wilds ice, road dirt, plaza stone), 4 trees, 6 props, river + frozen
  pond — all 18 assets in the catalog as emberfall_* imagesets, named
  in emberfall.json (art.terrain/trees/props/water), with the
  placeholder geometry as the fallback when an asset is missing. Roads
  are L-shaped dirt-tile runs; the river is a rotated tile strip along
  the bottom band plus an east-edge run; the pond composites from its
  transparent corners.
- TROOPS: one Inferno uniform, every soldier different (RoK pattern:
  same silhouette + faction palette; per-soldier plume, shield, skin
  tone and build hashed from the index). The patrol, drills, guards,
  march dots and the Train sheet squad preview use TroopFigure.
- AMBIENT LIFE (mandatory): every building's chimney smokes (slight,
  continuous), flags wave from the Citadel/Barracks/Academy roofs and
  the district corners, windmill + saw blade turn, brazier flame
  flickers, workers walk, troops march, the river shimmers and the
  pond glints.
- VERIFICATION: three real landscape shots — (a) worldmap-zoomed-out,
  (b) city-hud (zoomed-in cluster, stage detail + smoke), (c)
  worldmap-wilds (panned to a frost den) — each with camera controls,
  top HUD band and bottom action bar. The harness now gates on stored
  width > height (true landscape, no EXIF reliance) plus the content
  coverage check. Run 48278680186 (head 7fa594c) diagnosis: BUILD
  SUCCEEDED, exit 65 was test failures only — the launch was not
  broken; only testCitySidePanel's scroll-then-tap failed.

## December 9, 2026 — landscape foundation + city side panel (JOB ZERO)
Henry decision Dec 9 00:16 PT: Emberfall goes LANDSCAPE, built
landscape-first (RoK / Clash of Clans / Kingshot are all landscape).
- App is landscape-only (`UISupportedInterfaceOrientations` =
  LandscapeLeft + LandscapeRight, iPhone + iPad). All screens converted
  from portrait: city, Wilds, Wardens, Quests, and every retention sheet
  (Queues, commander detail, march composer, Train) are two-column
  landscape layouts that scroll within the ~402pt height.
- JOB ZERO: a real side panel on the city screen shows quest/progress,
  next unlock, daily streak, and economy DURING play — not buried in a
  sheet. The quest card opens the Quests tab. Streak is warm, never
  punishing (a missed day restarts the count at 1; nothing expires).
- Acceptance screenshots are landscape, enforced by the harness
  (`retention-acceptance.py` fails any portrait capture).
- Run 48262949105 (screen recording) + screenshot review found two
  more defects, fixed here: the commander Skills intro truncated with
  an ellipsis in the two-column layout (now wraps), and the side
  panel's economy card sat below the fold (now a compact 2x2 rate
  strip; the acceptance test scrolls the panel to it and verifies the
  food rate, with its own capture).
- Acceptance auto-opens (march composer, Train sheet, commander detail)
  now present on the next runloop and retry when state settles — the
  synchronous `onAppear` presentation was dropped on warm relaunches
  (CI run 48257390680: march + troops failed at their first assertion).
  Root cause found in run 48262949105 (screen recording): the "While
  you were away" sheet presents non-deterministically on relaunches
  and a child sheet presenting while it is up dismisses BOTH sheets.
  The away sheet is now suppressed under `--emberfall-acceptance`
  (normal play unaffected) so the acceptance environment is
  deterministic; the away sheet itself is verified by GameFlow.

## December 8, 2026 — retention Package A (MATCH 1–4, offline-first)

- One queue of each kind (build / research / one troop queue per Barracks),
  all visible on a single Queues screen (opened from City) with timers and
  a warm "keep every queue busy" nudge — never a punishment visual.
- Commander depth underneath the portraits: star-tied level caps (1★ = Lv 10,
  +10/star to 60), XP + drills, 4 skills upgraded with commander-specific
  tomes, talent trees (1 point/level, primary-only in a march), primary +
  secondary march slots, field / wilds-hunting / gathering roles.
- Troop counter triangle (infantry > cavalry > archers > infantry, siege
  bombards infantry, cavalry runs siege down) shown where troops are picked
  and stated in the march composer; T2/T3 gated by Academy level + research.
- Action Points: 100 cap, 1 per 5 minutes, 10 per wilds march, bar + regen
  timer on the Wilds tab; never sold, never the only way to play.
- Retention acceptance UI suite (launch-arg driven, never the Citadel tap)
  with its own runner script and CI step; offline regression tests cover
  every new sim rule.
- Train sheet gains a Cancel button; march composer gains commander pickers.

## December 8, 2026 — progression, server adapters and native rendering

- Replay production-changing completions chronologically; migrate saved research
  rates without reducing existing balances/caps; credit march survivors only on
  return; publish real background/resume gains.
- Match the actual Go server's city, list, reward, report and summon payloads.
  Coalesce token refresh and use one reconnect/heartbeat loop. Preserve explicit
  limitations for online research, troop tiers, pity and disabled checkout.
- Center city tiles and buildings correctly, redraw cached buildings after scene
  resize, and preserve terrain image colors. Existing artwork bytes are unchanged.
- Add 141 production Swift assertions and an actual XCTest player journey with
  screenshots. Instrumented geometry checks use a dedicated compilation condition
  so ordinary customer controls remain under test. Native and live-provider
  acceptance are reported separately in `.ai/DISCOVERED_ISSUES.md`.
- Final run `48050910432` passed the 141 assertions and original journey stages,
  but the appended Citadel tap remains blocked by XCTest hittability. Overall UI
  test failed; Muse independently confirmed the final artifact. No third selector
  retry, full-completion claim, merge or deployment.

## December 7, 2026 — offline gameplay corrections (review)

- Correct 15-minute speedups; support research queues and preserve items on
  invalid/completed queues. Show research in the city queue list.
- Count trained units for quests; award the promised daily speedup once.
- Apply research production immediately and remove duplicate gold multiplier.
- Raise producer storage growth to make all shipped building levels reachable.
- Block duplicate buildings/upgrades, invalid slots, invalid training and empty
  or duplicate-node marches. Refund the actual recorded discounted build cost.
- Capture startup gains before catch-up, publish timer updates to GameState,
  preserve corrupt saves, and write valid saves atomically.
- Use a stable battle seed and clear returns already elapsed while away.
- Reject stale online refresh/events after switching offline and clear saved
  city/world selection on sign-out.
- Add behavioral checks of actual Swift sources to unsigned simulator CI.
  No paid-fulfillment enablement, server edits, art redesign or store submission.

## 1.0.1 — 2026-09-30 (unreleased)
- **Approved art wired in (buildings/terrain/UI/icons/app icon).** 48 imagesets under `Emberfall/Assets.xcassets/Emberfall/` (24 building sprites across 3 visual stages, 5 resource icons, 4 terrain textures, 11 UI pieces, 4 onboarding illustrations) + new 9-file app icon set. CityScene now renders real building sprites with the 3-stage progression hook (levels 1–2 → stage 1, 3–4 → stage 2, 5 → stage 3; under-construction shows a dimmed sprite + pulsing ember ring); city tiles use alternating earth terrain textures; ResourceBar/CostLine use the new resource icons; onboarding shows per-step illustrations. All lookups go through the new `ThemePack.art` section in `emberfall.json` (brief §8) — missing art falls back to the flat style, never blank. Character art (portraits/troops/enemies) routes through the same `art` hooks with empty slots, so the v2 character batch drops in with zero code changes.
- Release check gained an art-integrity gate: every asset named in the theme's `art` section must exist as an imageset (48 named, 0 missing).
- **Ad-free by Henry's decision.** Removed the entire ads system: deleted `AdsManager.swift`, stripped the Google Mobile Ads SPM package from the Xcode project (regenerated via `tools/gen_pbxproj.py`), removed all rewarded/interstitial placements and call sites, removed `GADApplicationIdentifier` from Info.plist, and cleared the Device-ID-for-advertising declaration from `PrivacyInfo.xcprivacy` (manifest now declares zero collected data types).
- Removed the `app.emberfall.game.removeads` IAP (a non-functional remove-ads product in an ad-free game is an Apple rejection risk). New third consumable: `app.emberfall.game.bundle.warden` ($4.99, Warden's Cache: 8× 15-min speedups + 3 guaranteed epic wardens via new `LocalSim.summonEpics(count:)`). Final shop: speedup bundle $1.99, epic summon 10× $4.99, Warden's Cache $4.99 — all consumable, no entitlements to restore.
- Free speedup economy without ads: daily quests and the 7-day welcome track grant speedups; new players start with 2 in inventory; `GameState.speedup` no longer has an ad fallback.
- Release check script updated: GoogleMobileAds is now a banned import, GADApplicationIdentifier must be absent, ad-system hardening checks added, IAP list updated, privacy check asserts zero collected data types.
- Initial client: SwiftUI + SpriteKit, iOS 17+, portrait, bundle `app.emberfall.game`.
- Data-driven ThemePack (`emberfall.json`): ember-vs-frost identity, palette, 8 buildings, 4 troops, 3 tiers, research, enemy, commander pools, all narrative copy. Variant #2 needs only new JSON + bundle ID.
- Frozen REST/WS client: bearer JWT, per-call idempotency keys reused across 401-refresh retries, wss-only WebSocket with auto-reconnect and backoff.
- Complete offline PvE sim: persistent save, idle gains + away sheet, 8×8 city, 8 buildings, build/train/research queues, speedups, 3 troop tiers, research tree, 24×24 frost-node wilds, marches + recall, offline battle resolver, reports + loot, commander gacha with visible pity (epic ≤ 30), daily quests, 7-day welcome track (no streaks), inventory, power, loss-relief.
- Monetization day one: 3 exact IAPs (removeads $4.99 non-consumable; speedup bundle $1.99 consumable; summon epic10 $4.99 consumable), verified-only grants, exactly-once consumable grants, refund-aware remove-ads; AdMob rewarded speedups + sparse interstitial (never mid-gameplay), test IDs in DEBUG, TODO(Henry) placeholders in release.
- Paywall + shop in Settings, restore purchases, honest phase-2 shield stub, debug-only dev sign-in and save reset.
- Release infra: generated Xcode project + scheme, 9 app icons, `scripts/apple-release.py`, `scripts/apple-release-check.py` (safety gate), privacy manifest (Device ID for advertising, linked=false, tracking=false), portrait-only Info.plist with `EmberThemeID`.
- Protocol notes: `transaction_id` documented as an optional additive extension; online research deferred to the phase-1 server endpoint; report envelope tolerance documented.


## September 30, 2026 - Independent source verification

Declared the app-scoped UserDefaults required-reason API (CA92.1), based on the app's actual preferences and local save calls. This does not certify App Store privacy answers or third-party SDK behavior. Final signed archive privacy reports and actual-device/network behavior remain release gates.
Corrected the false zero-collection assertion: the supplied server stores Apple user identifiers, device identifiers, gameplay state, and player chat content. Declared these linked, non-tracking app-functionality categories. Final privacy-policy/legal review and server retention/deletion verification remain outstanding.

Versioned the previously missing release workflow with pinned actions, app-specific identity/environment, manual main-branch signing and upload disabled by default. Removed the incorrect requirement that workflows must stay outside GitHub. Signing environments/secrets, account budget and actual Mac builds remain unverified; nothing dispatched.

Further purchase review found a launch-blocking gap: the client finished consumable transactions and marked them granted while online fulfillment was absent. APIClient never sends lastTransactionId; the server labels receipt verification a future phase. Disabled checkout/product loading and guarded incoming transaction handling before grant/finish. The shop now says purchases are unavailable while free play remains usable. Pending transactions are left unfinished. Durable account-bound fulfillment and sandbox acceptance remain required before enabling purchases; this is containment, not completed billing.

## 2026-12-07 — Follow-up completion review
- Replayed away build/research completions chronologically, withheld battle survivors until their scheduled return, and retained compatibility with already-credited legacy marches.
- Added background/resume gains and stale-research-rate migration; reject legacy negative training entries. Error-banner dismissal now cancels when the displayed error changes.
- Added explicit adapters for the actual Go server's envelopes, CityFull state, queues, map, reports, rewards and summons; preserved server building keys and costs. Offline pity/progress no longer claims to carry online.
- Coalesced rotating-token refresh and replaced competing reconnect callbacks with one cancellable WebSocket loop. Endpoint validation retains HTTPS/WSS ports/base paths and rejects credentials in URLs.
- Added real XCTest player-journey taps and screenshots plus wire-format/return-timing regression cases. First patch native run passed; final-source validation remains required.
- Purchases and unsupported online research remain unavailable. Approved art is unchanged. Server authorization, live acceptance and device/store gates are tracked separately.
- December 8 follow-up: preserve the actual server catalog's explicit `speedup_15m` item in addition to 5-minute/hour items, consume the smallest available duration first, and refresh online state on foreground return. No server duration is inferred from offline keys.
- December 8 native evidence: ecdbdfc compiled/launched and passed 141 Swift assertions. XCTest exposed an unhandled real away-gains modal before onboarding; the test now dismisses that sheet normally before Next. The app's rewards are preserved. Export test screenshots on both passing/failing test runs. Full tap journey requires the corrected run.
