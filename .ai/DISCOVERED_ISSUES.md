# Emberfall completion review — 2026-12-07

Evidence is scoped by source revision; nothing here authorizes deployment.

- Server `9489125` lacked build-cancellation ownership checks. Separate draft
  server PR #1 at `a0baba1` repairs this with an ownership-filtered row lock.
  Muse reviewed it; run `47981411686` passed the real PostgreSQL authorization,
  concurrent-cancel/single-refund regression, race tests, vet and build.
  The repair is not merged or deployed, so live exposure remains unresolved.
- Server has no research endpoint, tier-separated city troop balances, verified
  Apple receipt fulfillment, or player pity counter response. Client adapters
  cannot supply these authoritatively. Online research remains unavailable,
  online tier selection is limited to 1, and checkout remains disabled.
- `APIClient.sync` is not used by the app and its historic `SyncDelta` shape is
  incompatible with the actual server. Full state uses the tested endpoint
  adapters instead. A future sync adoption must add a dedicated wire adapter.
- Server multi-world socket routing defaults to the player's first city when
  JWT lacks a world binding. Client polling targets the selected world; socket
  selection needs server work before multi-world live acceptance.
- Offline starter 10 infantry cannot win the initial level-1 fight without
  training more. Level-1 relief is absent. Balance/product review remains open;
  this patch does not silently rewrite combat balance or approved theme art.
- Some troop/commander/enemy art remains glyph fallback. Existing approved
  icon/master/catalog preserved. Native startup alone does not prove every view.
- Local saves are atomically written every tick; reducing write frequency is a
  separate performance change needing lifecycle/crash-loss acceptance.
- Muse's final `9cbe072..ecdbdfc` source review found no hard blockers. Online
  foreground refresh and server-catalog 15-minute speedups are verified in
  source. Remaining limitations: first-page reports, node level defaults,
  unrendered public march markers, all-or-nothing eight-endpoint refresh,
  overlapping refresh calls, speedups relying on a subsequent refresh, and
  indefinite socket backoff when the refresh token expires. Live acceptance
  remains required; no deployed kingdom URL/session has been exercised.
- Physical device, VoiceOver, large text, live Apple sign-in, live REST/WS
  reconnect, verified receipt delivery, signed archive and store acceptance
  remain separate gates. Fixture decoding is not a deployed-server playtest.

Muse verified all 13 claimed fixes at client `035e940` by source review. Native
run `47979024999` passed its Swift assertions and iOS build/startup. The follow-up
adds migration/timing/return fixes, explicit wire adapters and a real XCTest
player journey. Run `48028974551` at `ecdbdfc` passed 141 Swift assertions and
native compile/startup. XCTest stopped on the first Next tap because the real
away-reward sheet covered onboarding. Test-only `c4f8960` dismisses that sheet
normally; a corrected native journey run remains required.

Run `48036292148` at `3e8ee32` again passed 141 assertions and native compile.
The away sheet was dismissed, onboarding completed and training opened. XCTest
then exposed a different harness selector error: SwiftUI names the increment
button `train-infantry-Increment`, not `Increment`. The exported city screenshot
also exposed a real rendering defect: tile paths used absolute coordinates
while their node positions stayed zero, placing every building at the origin.
`9e49ade` corrects tile positions and redraws cached buildings after resize,
and enables actual SpriteKit geometry assertions in the temporary Debug UI
test build. The terrain fill color also needs white when textured, preserving
the existing image colors rather than multiplying them by the dark fallback.
These corrections require another native journey and screenshot inspection;
no full player journey or polished visual acceptance is claimed yet.
