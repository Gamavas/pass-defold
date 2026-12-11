# Gamavas Passport for Defold

Sign in with Gamavas for Defold games: player accounts, achievements and XP that carry across games, and selling your game.

This library is for Defold's **HTML5** build, including games on Gamavas, itch.io and your own site. Desktop and mobile builds aren't supported yet; there, calls report `unsupported`. It's pure Lua with no native extension, so it doesn't need Defold's build server.

## Install

In your `game.project`, add this under **Project → Dependencies**:

```
https://github.com/Gamavas/pass-defold/archive/refs/tags/v0.3.0.zip
```

Then choose **Project → Fetch Libraries**.

## 1. Connect your game

At [creators.gamavas.fun](https://creators.gamavas.fun), connect your game listing. You get a client ID. It's public, so it's fine to put in your game.

Under **Where sign-in returns**, add the exact page your game runs on, e.g. `https://your-game.example/`. To test from Defold (**Project → Build HTML5**), also add the local address it opens, e.g. `http://localhost:51234/`. Use your port, and nothing after `?` or `#`.

## 2. Sign players in

Start Gamavas Passport once, from a script's `init()`. That script's timer delivers the answers, so call it from a script that lives as long as your game:

```lua
local gamavas = require("gamavas.pass")

function init(self)
    msg.post(".", "acquire_input_focus")
    gamavas.init("YOUR_CLIENT_ID")
    gamavas.on_player_changed(function(player)
        print(player and ("Hi @" .. player.handle) or "Signed out")
    end)
end
```

Sign in from a click or tap, because browsers only open popups then:

```lua
function on_input(self, action_id, action)
    if action_id == hash("touch") and action.pressed then
        gamavas.sign_in(function(r)
            if r.ok then print("Hi @" .. r.value.handle)
            else print(r.error, r.message) end   -- "popup_closed", "access_denied"…
        end)
    end
end
```

Every call reports to your callback with a table:

```lua
{ ok = true,  value = <the answer>, error = "",     message = "" }
{ ok = false, value = nil,          error = "code", message = "what happened" }
```

The player's sign-in is remembered between visits. Once `gamavas.is_ready()` is true, `gamavas.is_signed_in()` and `gamavas.player()` say who's signed in. `on_player_changed` also tells you about a remembered player.

The player:

```lua
{ id = "…", handle = "ace", displayName = "Ace", avatarUrl = "https://…", email = nil }
```

`id` is the player's Gamavas ID, the same in every game. `email` is only set if you asked for it (`gamavas.sign_in({ email = true }, callback)`) and the player agreed to share it.

If the popup is blocked, the page goes to Gamavas and back instead, and the player is signed in when the game loads again.

To sign the player out of your game (not of Gamavas): `gamavas.sign_out(callback)`.

## 3. Achievements and XP

Add achievements to your app in Gamavas Creators, then:

```lua
gamavas.unlock("first-win", function(r)             -- shows the "Achievement unlocked" notice
    if r.ok and r.value.newlyUnlocked then print("+" .. r.value.xpAwarded .. " XP") end
end)
gamavas.unlock("secret", { notify = false }, callback)  -- no notice

gamavas.achievements(function(r)
    for _, a in ipairs(r.value or {}) do   -- { key, name, description, iconUrl, xp, unlocked, unlockedAt }
        print(a.name, a.unlocked)
    end
end)

gamavas.progress(function(r)
    if r.ok then print("Level " .. r.value.level) end   -- { xp, level, title, toNextLevel }
end)
```

Unlocking again is harmless. Achievements marked **server** in the portal can only be unlocked from your server, with your secret key.

## 4. Paid games

Set a price on your app's **Store** page in Gamavas Creators, then:

```lua
gamavas.owns(function(r)
    if r.ok and r.value then start_game() end
end)

-- From the Buy button's click:
gamavas.purchase(function(r)
    if r.ok and r.value then start_game() end    -- false: closed without buying
end)
```

Players pay with Gams, and you get 90% of the price.

## 5. Items

Sell items inside your game for Gams: skins, upgrades, potions. Define them on your app's **Items** page in [Gamavas Creators](https://creators.gamavas.fun). Gamavas shows the price and asks the player to confirm, so your game never takes Gams itself. You keep 90%.

```lua
gamavas.owns_item("gold-sword", function(result)
	if result.ok and not result.value then show_buy_button() end
end)

-- From a click or tap: Gamavas's checkout is a popup.
gamavas.buy("gold-sword", function(result)
	if result.ok and result.value then equip("gold-sword") end
end)

gamavas.buy("potion", { quantity = 5 }, on_bought)   -- consumables stack
gamavas.consume("potion", 1, function(result)
	if result.ok then potions = result.value end      -- how many are left
end)
gamavas.items(function(result) inventory = result.value end)
```

**Permanent** items are owned once; **consumable** ones stack (up to 99 per purchase) and your game uses them up. In test mode, items are free for you and your testers, in a separate test inventory. See [Selling items](https://docs.gamavas.fun/pass/items).

## Options

```lua
gamavas.init("YOUR_CLIENT_ID", {
    test = false,       -- test mode: free test purchases for you and your testers; off before you ship
    analytics = true,   -- play time for your app's Analytics page; never earns XP
    issuer = "https://staging.gamavas.fun/api/auth",   -- only for testing against staging
})
```

## Faster sign-in popup (optional)

The library loads the Gamavas script by itself. If the script is also in your page's `<head>`, the sign-in popup can close before your game starts loading in it.

To add it, copy Defold's `builtins/manifests/web/engine_template.html` into your project and set it as **HTML5 → Html File** in `game.project`. Then add this inside its `<head>`:

```html
<script src="https://gamavas.fun/sdk/pass.js"></script>
```

## Errors

`error` is one of:

- `popup_closed` or `access_denied` when signing in
- `popup_blocked`
- `signed_out` (sign the player in first)
- `forbidden`, `not_found` or `rate_limited`
- `network`
- `not_initialized` (call `gamavas.init` first)
- `unsupported` (not an HTML5 build)

## Your server

If your game has a server, get the player's access token with `gamavas.access_token(function(r) if r.ok then send_to_server(r.value) end end)`. Send it to your own server, which asks Gamavas who it belongs to with `@gamavas/pass-server`'s `verifyPlayer`. Never trust a player ID your game sends.

## License

MIT. See [LICENSE.md](LICENSE.md).

## Developing this library

The source lives in the Gamavas monorepo under `sdks/defold`; this repository only gets releases. The repository is a Defold project: `gamavas/` is the library, and `example/` is a small example you can build.

Tests, from `sdks/defold`:

- `luajit tests/test_pass.lua` tests the Lua module against stand-ins for `html5`, `json` and `timer`.
- `bun test` (from the monorepo root: `bun test sdks/defold`) tests the page-side JavaScript in a fake page.
