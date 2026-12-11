# Changelog

## 0.3.0 (2026-12-06)

- Items sold for Gams: `gamavas.items(callback)`, `gamavas.owns_item(key, callback)`, `gamavas.buy(key, { quantity = 1 }, callback)` (Gamavas's checkout, from a click or tap) and `gamavas.consume(key, quantity, callback)`. Define items on your app's **Items** page in Gamavas Creators.
- Games are now bought with Gams.

## 0.2.0 (2026-12-01)

- `gamavas.access_token(callback)`: the player's access token for your own server to verify with `@gamavas/pass-server` (`signed_out` when no one is signed in).

## 0.1.0 (2026-12-01)

First release, for Defold's HTML5 build.

- Sign in with Gamavas in a popup: `sign_in`, `sign_out`, `player`, `is_signed_in`, `is_ready`, `on_player_changed`.
- Achievements and XP: `unlock` (with the "Achievement unlocked" notice), `achievements`, `progress`.
- Paid games: `owns` and `purchase` (card or purchased coins), with test mode.
- Results come to your callback as `{ ok, value, error, message }`.
- Play time for your app's analytics (turn off with `{ analytics = false }`).
- Pure Lua: no native extension, so no build server.
