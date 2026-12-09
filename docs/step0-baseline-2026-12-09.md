# Emberfall — Step 0 baseline (review §7.1 order 0)

Date: 2026-12-09. Branch: `muse/emberfall-retention-20261208`. Baseline head: `2ec1d54`
("Fix 48322979969: poll label/frame directly, not predicate/isHittable").
Tag: `emberfall-step0-baseline-20261209` (annotated, on 2ec1d54).

This is the reproducible baseline before the vertical slice (review steps 1–4).
Nothing here migrates player data. Fixture values are test config unless the
owner spec fixes them.

## 1. Approved art — preserved, hashed, not altered

- **App icon (approved Dec 9, 02:27 PT, "it's good"):** `~/workspace/emberfall-kingdom/logos/emberfall/app-icon.png`
  sha256 `36c79ec98b6a033e61b67152e41d75920431b8845e2586901b5e2dabedfcbafc`
  (1,444,026 bytes). NOT altered by this lane; the in-app icon generator is untouched.
- **Asset manifest:** `docs/asset-manifest-2026-12-09.csv` — all 62 imagesets in
  `Emberfall/Assets.xcassets/Emberfall/`, 62 files, **0 missing**, with dimensions
  and full sha256. World Pack source (19 files) hashed in §2 below.
- **Batch 1 buildings:** all 8 types have s1/s2/s3 in the catalog (384×384 RGBA,
  distinct hashes per stage — real stage art, not copies). Citadel, Farm, Mill/
  lumber, Quarry, Mint, Barracks, Academy, Walls. Stage 2/3 are present and wired
  by `ThemePack.buildingSprite` (see §4); Batch 2 is therefore NOT a blocker for
  stage visuals in the slice — the s2/s3 art is already in the repo.
- **World Pack (18 assets, wired in commit 0a7520d):** 6 terrain (512×512 RGB),
  4 trees (384×384 RGBA), 6 props, 2 water (512×512 RGBA). Source hashes
  (first 12 of sha256): terrain-city-ground f7fab29259a1, city-variant c0e17d2e1bba,
  wilds-snow 5a3500b0728d, wilds-ice b6e1cb416485, road-dirt e2329662e3a9,
  plaza-stone f1a3d3c3d6b8; pine-frost 452288a21686, oak-ember 2a21b793ef73,
  burnt 0fb56d5aefaa, blossom a99fb948b341; basalt 811c0b94b260, snow-rock
  459e370bd764, bush dca617d63b4d, grass-tuft 99da15d532bf, brazier 9b2be496d69f,
  fence 5684714ffb9b; river 78e08456b503, frozen-pond 95738f9eae2f.
  Mock (reference only, NOT gameplay): `mock-world-map.png` 1920×1080, b05c2ffabdd8.

## 2. Power icon — FIXED in this step (was the prohibited v1 icon)

`emberfall_icon_power` (`power.png`, 128×128) is the **flame-with-crossed-swords
v1 icon** — explicitly prohibited by the review (§§1, 4.3, 7.2). The HUD's
ResourceBar was using it via the theme (`resources.power` in
`Emberfall/Theme/Themes/emberfall.json` → `ThemePack.powerIcon()`).
**Fixed:** `resources.power` now maps to `emberfall_ui_badge_shield`
(`badge_shield.png`, 256×256 — the gold fortress shield). The v1 file is left
in the catalog (not deleted) so nothing that references it breaks; nothing in
Swift references it directly (the theme JSON was its only use). Power is a
derived number, never a spendable currency.

## 3. Purchases — disabled (verified, not just asserted)

`Emberfall/Game/StoreManager.swift`: `static let purchasesEnabled = false`.
No purchase flow is reachable; the Settings screen states purchases aren't
available. The review's prices ($0.99/$2.99/$3.99/$4.99/$9.99) are proposed
future prices only — NOT approvals, NOT implemented. No premium track, no
StoreKit activation in the slice.

## 4. Rules audit (Package A — preserve, do not overwrite)

Audited against `Emberfall/Game/RetentionSystems.swift`, `Emberfall/Net/LocalSim.swift`,
`Emberfall/Net/Models.swift`. Offline tests: **249 assertions pass** (CI runs
48290609287, 48296964822, 48302943892, 48310048123, 48317530759, 48322979969).

| Rule | Current (audited) | Review § | Action |
|---|---|---|---|
| Counter triangle | infantry>cavalry>archers>infantry; siege bombards infantry 1.25×, cavalry runs siege 0.8×; strong 1.25×, weak 0.8×, mirror 1.0× | §4.4 (fallback 1.20× — NOT used; keep 1.25×/0.8×) | Keep |
| Tier gates | T2: Academy Lv 3 + `tier2_arms`; T3/Inferno: Academy Lv 5 + `inferno_arms` | §4.4 (preserve/check the Inferno gate) | Keep |
| Action Points | cap 100, regen 1/5 min, 10 per wilds march, never sold | §4 (RoK pattern) | Keep |
| Queues | 1 build, 1 research, 1 train per Barracks; "keep every queue busy" nudge, never punishment | §4.1 | Keep |
| Commanders | cap = stars×10 (hard 60); XP 100/level; 4 skills max Lv 5 (tomes+gold); talents 1 pt/level, 3 branches max 10, primary-only in march; primary+secondary; roles field/wilds/gathering; 13 commanders (6 common/4 rare/3 epic) | §4.5 | Keep |
| Expansion order | Capital → Near wilds → Frost dens → Alliance → Frostfront → Thaw War (pure `WorldMapExpansion`, offline-tested) | §3.4 (exact order preserved) | Keep order; fixture gates are test-only, NOT production economy |
| Stage thresholds | stage changes at Lv 3 and Lv 5 (`ThemePack.buildingSprite`, maxBuildingLevel 5) | §4.2 prototype Lv 1–4 s1, 5–9 s2, 10+ s3 | **NAMED DECISION (do not silently migrate):** review prototype needs max level ≥10; current max is 5. Keep Lv 3/Lv 5 for the slice; raising max level is a separate decision |
| Economy | production sums all producers of a kind; rates from Package A (Farm Lv 3 + harvest ≈ 2405 food/hr in the seeded realm) | §4.3 fixture (Farm 120/hr etc.) is test-only | Keep Package A rates; do NOT overwrite with fixture values |
| Season | **DOES NOT EXIST yet** — only a `seasonSystemsReady=false` flag gating Thaw War | §4.5 (free track first) | Build in step 5; no premium track |
| Camera | tilted canvas, tilt 0.62, zoom 0.15–2.5, presets fit/city 1.1/region 0.7; pinch + drag + +/−/HOME | §3.3 requires **2:1 isometric** P(u,v)=(32(u−v),16(u+v)), zoom 0.18–2.20, City 0.65, World 0.30 | **Step 1 rebuild:** current tilt is NOT 2:1 isometric; projection + camera presets change in step 1 |
| Placement | 8×8 plot grid, one building per slot, duplicates in a free slot | §3.2 requires world cells (16×16 chunks, ≥128×128 world), footprints (Citadel 3×3, Farm/Mill/Quarry/Mint/Academy 2×2, Barracks 3×2, wall 1×1, gate 2×1) | **Step 1–2 rebuild:** the 8×8 grid is dead per map spec; placement moves to world cells with footprints |
| Ambient life | chimney smoke, flags, workers, troops, water (all animated, verified in screenshots) | §5.3 starting values (smoke 2/s, flags 6–8 frames 8–12 fps, etc.) | Keep; tune to review values in step 3 |
| Troop variation | per-soldier plume/skin/shield/scale hashed from index, one Inferno uniform | §4.4 (4 variant IDs per class, stable by ID) | Keep system; detailed look is a ChatGPT question |

## 5. Migration notes (no player data is migrated in this step)

- The acceptance seed (`LocalSim.seedAcceptance`) builds a fresh realm only; it
  never touches an existing save. Existing saves keep their buildings, levels,
  jobs, troops and quest progress.
- When placement moves to world cells (step 2), old fixed-grid saves map into
  deterministic legal world positions by building ID; a building with no legal
  position goes to a recoverable placement queue — never silently deleted.
  That migration is NOT built yet; it lands with step 2.
- The review's fixture economy (§4.3) and expansion gates (§3.4) are TEST-ONLY.
  They do not replace Package A rates or the seeded realm. If a fixture value
  conflicts with an approved rule, the approved rule wins and the fixture is
  adjusted.

## 6. Known state at baseline (for the vertical slice)

- Offline tests: 249 assertions pass. Retention acceptance: 4/6 pass (run
  48322979969); the two failures are test-harness timing (plot scroll race,
  predicate flakiness) — fixed in commit 2ec1d54, CI run 48329955207 in flight.
- GameFlow: fails at `Tests/GameFlowUITests.swift:59` (the `slot:27` SpriteKit
  node no longer exists — the City tab is now the tilted world map, not the
  SpriteKit scene). The GameFlow Citadel step needs updating to the canvas
  Citadel ("worldmap-building-citadel"); that is the GameFlow lane's test, NOT
  this lane's to silently edit. Flagged to the coordinator.
- World Pack tiling + pond/river compositing: **VERIFIED in-engine** (runs
  48290609287, 48302943892, 48310048123 screenshots) — wildsSnow tiles
  seamlessly, road-dirt reads as a dirt road with dashed center, frozen pond
  composites cleanly (transparent corners, opaque diamond), river vertical
  strip works. True landscape confirmed (2622×1206 stored pixels).
- Visual questions for ChatGPT/Claude Code (per the Dec 9 ~05:01 standing rule —
  Muse builds the base, they do the detailed/difficult part; do NOT guess):
  whole-world framing (black band below the map at fit zoom — the map column
  is width-constrained by the 300-pt AP rail), district-ground darkness
  (terrain_city reads very dark against snow), zoom-label duplication
  ("Whole world" pill + "Whole world" mode label side by side), the "1 troops"
  march label (singular/plural), the district "Capital" marker's discoverability
  (a small label over the Citadel — is that the right affordance?).

## 7. What step 0 does NOT do

No new gameplay, no economy rebalance, no save migration, no purchase flow,
no stage-2/3 art generation (s2/s3 already exist in the catalog), no new mock.
The 25-gate acceptance checklist (§9) is 0/25 verified at this baseline — the
gates are verified by the vertical slice, not claimed here.
