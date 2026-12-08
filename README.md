# Emberfall Kingdom

A native iOS kingdom-war strategy game (SwiftUI + SpriteKit), built the way Henry wants games built: **free tier genuinely useful, no dark patterns, fun in 60 seconds.**

**Theme #1: Ember** — raise the last ember-citadel against the Frost.
Phase 1 is PvE-first: city building, troops, research, a frost-node world map, marches, battle reports, commander summoning with visible pity, daily quests, and a 7-day welcome track. PvP, shields, and alliances are phase 2.

- Bundle ID: `app.emberfall.game`
- Target: iOS 17+, portrait, iPhone
- Server: authoritative online play against Henry's kingdom server (see `~/workspace/emberfall-kingdom/SERVER_DESIGN.md`); **full offline PvE game** with no sign-in.

## Architecture

```
Emberfall/
  EmberfallApp.swift          — entry: StoreKit product load, session restore
  Theme/ThemePack.swift        — data-driven theme (all names, palette, copy live in JSON)
  Theme/Themes/emberfall.json  — theme #1 content pack
  Config/offline_config.json   — offline tuning (costs, timers, troop stats, pity, starter state)
  Net/
    Models.swift               — frozen REST/WS contract models
    APIClient.swift            — REST client (bearer JWT, idempotency keys, 401 refresh retry)
    WSClient.swift             — /v1/ws WebSocket (deltas, reports, notifications, auto-reconnect)
    KeychainHelper.swift       — refresh-token storage
    LocalSim.swift             — complete offline PvE simulation (persistent, idle gains)
  Game/
    GameState.swift            — single source of truth; offline ⇄ online mode bridge
    CityScene.swift            — SpriteKit 8×8 city grid (theme-colored, knows no theme names)
    StoreManager.swift         — StoreKit 2 (verified-only purchases, restore, refund handling)
    Haptics.swift / SoundManager.swift — juice (synthesized SFX, no audio assets)
  Views/                       — City, Wilds, Wardens, Quests, Settings, Onboarding
```

**The client is a dumb terminal online.** It never computes resources, timers, or battle outcomes when connected — it renders server state and sends intents. All display interpolation is cosmetic. The offline sim is a separate, complete game.

**Variant #2 = new JSON + art + bundle ID, never a fork.** Every theme-specific string, color, building name, troop name, commander pool, enemy identity, and line of tutorial/quest/away-screen copy lives in `Theme/Themes/<id>.json`. Game logic only sees theme-agnostic keys (`citadel`, `infantry`, `tier2_arms`). See "Adding theme variant #2" below.

## Offline vs server-required features

| Feature | Offline (no sign-in) | Online (Henry's server) |
|---|---|---|
| City building, 8 buildings, queues, speedups | ✅ full sim | ✅ server-authoritative |
| Idle gains while away (+ "while you were away" sheet) | ✅ | ✅ server computes |
| Troop training (3 tiers), research tree | ✅ | ✅ (research UI shows a phase-1-server notice until the server endpoint ships) |
| Frost-node map, marches, recall, battle reports | ✅ local 24×24 wilds | ✅ shared world map |
| Commander summoning, visible pity (epic ≤ 30) | ✅ local pity | ✅ server rolls |
| Daily quests, 7-day welcome track, inventory | ✅ no streaks to break | ✅ |
| Worlds, Apple sign-in, alliances | — | ✅ (alliance UI is data-ready; full alliance UX is phase 2) |
| City shield | stub (honest "phase 2" note) | stub |
| PvP city attacks, alliance wars, leaderboards, rallies, seasons, trading | — | phase 2 |

## Monetization (all Apple IAP — no external billing, no web links)

**The game is fully ad-free.** No advertising SDK, no interstitials, no rewarded ads — free players earn speedups from daily quests and the 7-day welcome track. Because there are no ads, there is deliberately no "Remove Ads" product.

| Product ID | Type | Price | Grants |
|---|---|---|---|
| `app.emberfall.game.bundle.speedup` | consumable | $1.99 | 3× 15-minute speedups for any queue. |
| `app.emberfall.game.summon.epic10` | consumable | $4.99 | One 10× commander summon. |
| `app.emberfall.game.bundle.warden` | consumable | $4.99 | **Warden's Cache:** 8× 15-minute speedups + 3 guaranteed epic wardens. |

Only **verified** StoreKit 2 transactions grant anything; unverified transactions never grant. Consumables grant exactly once per transaction (a persisted granted-transaction set survives crashes/redeliveries). Offline, consumables grant locally; online, the verified transaction id rides on the next server call for server-side receipt verification (see Protocol notes).

Free-to-play speedup economy (no ads): daily quests grant speedups, the 7-day welcome track grants speedups on days 3 and 6, and new players start with 2 in inventory. Shop purchases are convenience only — never pay-to-win, never required.

### App Store Connect checklist for Henry
- [ ] App record for `app.emberfall.game`
- [ ] Create the 3 IAP products with the **exact** IDs and prices above
- [ ] Banking/tax agreements complete
- [ ] Provisioning profile with **Sign in with Apple** capability; bundle-specific GitHub environment `app-store-release-emberfall` with `APPLE_DISTRIBUTION_P12_BASE64`, `APPLE_DISTRIBUTION_P12_PASSWORD`, `APPLE_PROFILE_BASE64`, `APP_STORE_CONNECT_KEY_BASE64`
- [ ] Upload `~/workspace/your_files/emberfall-apple-release.yml` via the GitHub web UI (GitHub blocks pushing `.github/workflows/` with the app token)
- [ ] Supply the production kingdom-server domain (entered in Settings → Kingdom Server)

## Adding theme variant #2 (no logic fork)

1. Copy `Emberfall/Theme/Themes/emberfall.json` → `Emberfall/Theme/Themes/<newid>.json`.
2. Rewrite: `id`, `displayName`, `tagline`, `cityName`, full `palette`, all 8 `buildings` (keep the 8 **keys**: `citadel farm lumber quarry goldmint barracks academy walls`), `troops` (keep the 4 keys), `tiers`, `research` (keep the keys), `enemy` (identity, node names, victory/defeat lines), `commanders` pools, and all copy blocks (`tutorial`, `quests`, `welcome`, `away`, `relief`, `shieldStub`).
3. Add art: name every sprite in the new JSON's `art` section and ship the PNGs as `.imageset`s under `Emberfall/Assets.xcassets/<newid>/` (buildings need `stages` variants named `<base>_s1.._sN`; resources/terrain/ui/onboarding are single assets; troops/enemies/commanders slots can stay empty to keep the glyph fallback). The release check fails the build if a named asset is missing.
4. New Xcode target / flavor with a new bundle ID and Info.plist `EmberThemeID = <newid>`.
5. Game logic stays untouched — `ThemePack.load` picks the pack by `EmberThemeID` at launch.

## Protocol notes (frozen contract)

Base: `https://<server>/v1`. Bearer access-JWT on everything except `auth/*`. Every non-auth mutation sends `Idempotency-Key: <uuid>`; **retries reuse the same key** (401 → one silent refresh → retry with the same key). WebSocket: `wss://<server>/v1/ws?token=<access>`.

Endpoints implemented: `auth/apple`, `auth/dev` (**`#if DEBUG` only — never compiled into review builds**), `auth/refresh`, `worlds`, `worlds/{id}/join`, `worlds/{id}/config`, `worlds/{id}/alliances`, `alliances/{id}/join|leave`, `cities/{id}`, `cities/{id}/build`, `cities/{id}/train`, `build-queue/{id}/cancel|speedup`, `marches` (+`/{id}/recall`), `map`, `reports`, `commanders`, `commanders/summon`, `quests` (+`/{id}/claim`), `welcome` (+`/claim`), `inventory`, `inventory/use`, `sync`.

### Deviations & gaps (explicit — the frozen contract does not silently drift)
1. **`transaction_id` extension.** `build`, `speedup`, `train`, `summon`, and `inventory/use` accept an *optional* `transaction_id` carrying the verified App Store transaction id so the server can verify receipts. Optional and additive; omitted entirely when no purchase is involved. Full server-side receipt verification is otherwise a phase-2 server task.
2. **No research endpoint in the frozen contract.** `GameState.startResearch` online currently surfaces an honest in-UI notice ("Research on the server arrives with the phase-1 server build") instead of inventing an endpoint. The sibling server builder (or Henry) must add `POST /v1/cities/{id}/research {key}` (or confirm the intended path); then this client needs a one-method addition.
3. **`GET /v1/worlds/{id}/config`** returns theme-tunable tuning; the client falls back to bundled `offline_config.json` if absent.
4. **`GET /v1/reports`** accepts a bare array or a `{reports:[...]}` envelope.

## Building

Native verification runs on GitHub's macOS runners using `ios-simulator.yml`, or locally with Xcode 16+. The development Windows checkout does not supply a Swift/iOS toolchain. The separate `apple-release.yml` workflow retains manual signing and upload controls.

```bash
python3 tools/gen_pbxproj.py        # regenerate Emberfall.xcodeproj + shared scheme
python3 scripts/generate_icons.py   # regenerate 9 app icons + Contents.json
python3 scripts/apple-release-check.py  # release-safety gate (also runs in CI)
```

## Files Henry never touches
- `scripts/apple-release.py` — Team `5U37FQG3VS`, ASC key `6K3UZ87UDR`, issuer `771d7892-7290-42e8-b8be-b7154988b623` (same Apple account as his other games; verify before first release).

## Changelog
See `CHANGELOG.md`. Conventions and review rules: see `VISION.md`.



## Current launch-review status (September 30, 2026)

The source and manual release workflow are now versioned in this repository. Earlier instructions to create the repository or manually upload a workflow from Muse's separate workspace are superseded. Signing stays manual, upload defaults to off, and no App Store submission has occurred.

Privacy declarations must be reconciled with the signed archive and actual SDK/server behavior. The absence of an ATT prompt does not prove the absence of tracking or collection. Do not copy a Device-ID-only declaration into App Store Connect as a complete audit. App-scoped UserDefaults access is declared using CA92.1. Native build, device, purchase and legal acceptance remain open.

Emberfall is ad-free but its online server retains account/device identifiers, game state and chat. Checkout is disabled until durable receipt fulfillment is implemented and verified; free gameplay remains available.

## Official app icon

The approved artwork is stored in artwork/app-icon.png (1024 x 1024, opaque RGB PNG). The AppIcon catalog includes all eight iPhone size/scale entries and the App Store marketing icon. iOS applies the rounded corners.

Install Pillow and run python scripts/generate_icons.py to regenerate the icon sizes from the approved master. The generator preserves the artwork. A new app build is needed for the change to appear on devices or the App Store.

## December 7, 2026 — completion review

Current implementation and verification work lives on the dedicated Emberfall
review branch. `bash scripts/test-offline.sh` on a Mac executes the actual
LocalSim, Models and ThemePack against a controlled clock and isolated saves.
It checks queue duration, research production, inventory rejection, refunds,
training quest counts, rewards, relaunch, away gains, marches, welcome rewards,
pity, corrupt-save preservation and full building/troop-tier reachability.
The simulator PR workflow runs this harness before compiling and launching iOS.

Storage now increases by 1,600 per producer level: maximum storage is 9,000,
enough for the shipped Academy level-5 gold cost. The former 5,000 maximum
made that upgrade and tier-3 research unreachable. Each completed daily quest
also awards one 15-minute speedup, as promised by the free-play economy.

Paid checkout remains disabled. This work does not certify the online server,
physical devices, sandbox fulfillment, App Store privacy/legal answers, or store
submission. Muse is independently reviewing the client/server contract.

## December 7 completion follow-up

The first native run (`47979024999`, client `035e940`) passed real Swift simulation
regressions and iOS simulator build/startup. Muse independently reviewed that exact
diff. Follow-up work replays production-changing queues chronologically, delays
survivors until return, migrates stale research rates, and reports background gains.

Online adapters now explicitly match emberfall-server `9489125`: list envelopes,
CityFull resources/queues, building aliases and growth curves, map coordinates,
quest/welcome/inventory/report/summon shapes and inline WebSocket payloads.
Offline realm progress does not migrate online. Server research is unavailable;
server troop tiers and pity are not inferred from offline state. Purchases stay off.
Session refresh is coalesced, endpoint changes sign out, and one cancellable socket
loop owns reconnect and heartbeat. Live transport acceptance is still outstanding.

A temporary XCTest target runs actual onboarding, training, earned speedup,
quest claim, summon and relaunch taps in CI and retains screenshots in xcresult.
Run `python3 scripts/test-game-ui.py --device <simulator-udid>` on a disposable
simulator only. It does not reset a user's game or simulate a purchase.
See `.ai/DISCOVERED_ISSUES.md` for server/release gates and exact evidence limits.

## December 8, 2026 — latest verified result and blocker

Client draft PR #3 contains the progression, persistence, server-adapter and city
rendering repairs. Muse reviewed the exact diffs. Run `48050910432` at `e8651d3`
passed all 141 production Swift assertions, native build/startup and the original
offline journey: onboarding, Train 10, speedup, quest reward, summon, relaunch
persistence and disabled checkout. Actual images confirm centered buildings and
restored terrain colors. Assets remain unchanged.

The overall UI test still **FAILED** on the appended Citadel interaction: neither
matching SpriteKit node was hittable. Its detail sheet and manual touch behavior
remain unverified. Two approaches were attempted; the exact log/recording were
escalated to Muse instead of a third speculative workaround. This is not complete
game or release acceptance. Live-server, physical-device, accessibility, receipt
fulfillment, new-art integration and store gates remain open. Neither client PR #3
nor server ownership-fix PR #1 has been merged or deployed.
