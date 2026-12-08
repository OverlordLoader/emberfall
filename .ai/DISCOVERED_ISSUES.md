# Emberfall completion review — 2026-12-07

Evidence is scoped by source revision; nothing here authorizes deployment.

- Server `9489125`: `handleCancelBuild` and `Store.CancelBuild` do not check the
  requesting player owns the queue's city. Confirmed independently by Muse.
  Coordinate a separate minimal server patch and authorization regression test.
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
- Physical device, VoiceOver, large text, live Apple sign-in, live REST/WS
  reconnect, verified receipt delivery, signed archive and store acceptance
  remain separate gates. Fixture decoding is not a deployed-server playtest.

Muse verified all 13 claimed fixes at client `035e940` by source review. Native
run `47979024999` passed its Swift assertions and iOS build/startup. The follow-up
adds migration/timing/return fixes, explicit wire adapters and a real XCTest
player journey; those require a new native run at the final source revision.
