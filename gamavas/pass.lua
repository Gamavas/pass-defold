--- Gamavas Passport for Defold (HTML5): Sign in with Gamavas, achievements and XP, and selling your game.
--
--   local gamavas = require("gamavas.pass")
--   gamavas.init("YOUR_CLIENT_ID")            -- from a script's init()
--   gamavas.sign_in(function(r)               -- from a click or tap
--       if r.ok then print("Hi @" .. r.value.handle) else print(r.error) end
--   end)
--
-- Every call reports to a callback with { ok, value, error, message }. The Gamavas script in the page
-- (gamavas.fun/sdk/pass.js) does the work: this module talks to it through html5.run, and checks for
-- answers a few times a second with a timer that belongs to the script that called init().

local M = {}

M.VERSION = "0.2.0"

local DEFAULT_ISSUER = "https://gamavas.fun/api/auth"
local POLL_SECONDS = 0.05

-- Runs in the page. Calls go in through invoke(); answers wait in an outbox that poll() empties.
local BRIDGE_JS = [==[
(function () {
  if (window.__gamavasDefold) return;
  var GD = { pass: null, started: false, initialized: false, queue: [], outbox: [] };
  var post = function (message) { GD.outbox.push(message); };
  var METHODS = { signIn: 1, signOut: 1, unlock: 1, achievements: 1, progress: 1, owns: 1, purchase: 1, getAccessToken: 1, items: 1, buy: 1, consume: 1 };
  var GESTURE = { signIn: 1, purchase: 1, buy: 1 };
  var argsFor = function (method, p) {
    if (method === "signIn") return [{ email: !!p.email }];
    if (method === "unlock") return [String(p.key), { notify: p.notify !== false }];
    if (method === "buy") return [String(p.key), { quantity: Math.max(1, Math.floor(Number(p.quantity) || 1)) }];
    if (method === "consume") return [String(p.key), Math.max(1, Math.floor(Number(p.quantity) || 1))];
    return [];
  };
  // Browsers only open popups from a click. Defold reacts to the click on its next frame, still
  // within the click's "transient activation" in current browsers, so go now when it's active;
  // otherwise on the player's next click or key.
  var onGesture = function (fn) {
    var activation = navigator.userActivation;
    if (!activation || activation.isActive) return fn();
    var events = ["pointerup", "touchend", "keyup"];
    var once = function () {
      events.forEach(function (t) { document.removeEventListener(t, once, true); });
      fn();
    };
    events.forEach(function (t) { document.addEventListener(t, once, true); });
  };
  // Uses the script if the page has it (see the README), waiting for it if it's still loading.
  // Otherwise loads it from Gamavas.
  var loadSdk = function (issuer) {
    return new Promise(function (resolve, reject) {
      var waited = 0;
      var inPage = !!document.querySelector && !!document.querySelector('script[src$="/sdk/pass.js"]');
      var check = function () {
        if (window.GamavasPass) return resolve(window.GamavasPass);
        if (inPage && waited < 10000) { waited += 50; return setTimeout(check, 50); }
        var script = document.createElement("script");
        script.src = issuer.replace(/\/api\/auth\/?$/, "") + "/sdk/pass.js";
        script.onload = function () { window.GamavasPass ? resolve(window.GamavasPass) : reject(); };
        script.onerror = reject;
        document.head.appendChild(script);
      };
      check();
    });
  };
  GD.init = function (o) {
    if (GD.initialized) return;
    GD.initialized = true;
    loadSdk(o.issuer)
      .then(function (sdk) {
        var pass = sdk.create({ clientId: o.clientId, issuer: o.issuer, analytics: o.analytics, test: o.test });
        pass.onChange(function (player) { post({ type: "player", player: player }); });
        // Back from a full-page sign-in (used when the popup was blocked): finish it first.
        return Promise.resolve(pass.ready).then(function () {
          GD.pass = pass;
          post({ type: "player", player: pass.user, ready: true });
        });
      })
      .catch(function () {
        post({ type: "player", player: null, ready: true, error: "Couldn't load the Gamavas script." });
      })
      .then(function () {
        GD.started = true;
        var queue = GD.queue;
        GD.queue = [];
        queue.forEach(function (run) { run(); });
      });
  };
  GD.invoke = function (id, method, payload) {
    var reply = function (m) { m.type = "reply"; m.id = id; post(m); };
    var fail = function (e) {
      reply({ ok: false, code: (e && e.code) || "error", message: (e && e.message) || String(e) });
    };
    var run = function () {
      if (!GD.pass) return fail({ code: "network", message: "Couldn't load the Gamavas script." });
      if (!METHODS.hasOwnProperty(method)) return fail({ code: "bad_request", message: "No " + method });
      var go = function () {
        var promise;
        try {
          promise = Promise.resolve(GD.pass[method].apply(GD.pass, argsFor(method, payload || {})));
        } catch (e) {
          return fail(e);
        }
        promise.then(function (data) { reply({ ok: true, data: data === undefined ? null : data }); }, fail);
      };
      if (GESTURE[method]) onGesture(go); else go();
    };
    if (GD.started) run(); else GD.queue.push(run);
  };
  GD.poll = function () {
    if (!GD.outbox.length) return "";
    var out = JSON.stringify(GD.outbox);
    GD.outbox = [];
    return out;
  };
  window.__gamavasDefold = GD;
})();
]==]

local state = {
	initialized = false,
	ready = false,
	player = nil,
	waiting = {},
	next_id = 0,
	listeners = {},
	timer = nil,
}

local function ok(value)
	return { ok = true, value = value, error = "", message = "" }
end

local function failure(code, message)
	return { ok = false, value = nil, error = code, message = message or "" }
end

local function call_back(callback, ...)
	if type(callback) ~= "function" then
		return
	end
	local fine, err = pcall(callback, ...)
	if not fine then
		print("[Gamavas Passport] Error in your callback: " .. tostring(err))
	end
end

local function copy(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in pairs(value) do
		out[k] = copy(v)
	end
	return out
end

local function run_js(code)
	local fine, result = pcall(html5.run, code)
	if not fine then
		print("[Gamavas Passport] " .. tostring(result))
		return nil
	end
	return result
end

local function set_player(player)
	local before = state.player
	state.player = player
	local before_id = before and before.id or nil
	local after_id = player and player.id or nil
	if before_id == after_id then
		return
	end
	for _, listener in ipairs(state.listeners) do
		call_back(listener, copy(player))
	end
end

local function handle(message)
	if type(message) ~= "table" then
		return
	end
	if message.type == "player" then
		if message.error then
			print("[Gamavas Passport] " .. tostring(message.error))
		end
		set_player(message.player)
		if message.ready then
			state.ready = true
		end
	elseif message.type == "reply" then
		local waiting = state.waiting[message.id]
		if not waiting then
			return
		end
		state.waiting[message.id] = nil
		if message.ok and waiting.required and (message.data == nil or message.data == "") then
			call_back(waiting.callback, failure(waiting.required[1], waiting.required[2]))
		elseif message.ok then
			local value = message.data
			if waiting.shape then
				value = waiting.shape(value)
			end
			call_back(waiting.callback, ok(value))
		else
			call_back(waiting.callback, failure(message.code or "error", message.message))
		end
	end
end

--- Checks the page for answers. The timer started by init() calls this; you don't need to.
function M.poll()
	if not state.initialized then
		return
	end
	local out = run_js("window.__gamavasDefold ? window.__gamavasDefold.poll() : ''")
	if not out or out == "" then
		return
	end
	local fine, messages = pcall(json.decode, out)
	if not fine or type(messages) ~= "table" then
		return
	end
	for _, message in ipairs(messages) do
		handle(message)
	end
end

local function supported()
	return html5 ~= nil
end

--- Starts Gamavas Passport. Call once, from a script's init() (its timer checks for answers).
-- options: { test = false, analytics = true, issuer = nil }
function M.init(client_id, options)
	if state.initialized then
		return
	end
	options = options or {}
	client_id = client_id and tostring(client_id):match("^%s*(.-)%s*$") or ""
	if client_id == "" then
		print("[Gamavas Passport] gamavas.init needs your client ID.")
		return
	end
	if not supported() then
		print("[Gamavas Passport] Only the HTML5 build is supported.")
		return
	end
	local issuer = (options.issuer or DEFAULT_ISSUER):gsub("/+$", "")
	if run_js(BRIDGE_JS) == nil then
		return
	end
	state.initialized = true
	run_js(
		"window.__gamavasDefold.init("
			.. json.encode({
				clientId = client_id,
				issuer = issuer,
				analytics = options.analytics ~= false,
				test = options.test == true,
			})
			.. ")"
	)
	state.timer = timer.delay(POLL_SECONDS, true, function()
		M.poll()
	end)
end

local function request(method, payload, callback, shape, required)
	if not supported() then
		return call_back(callback, failure("unsupported", "Only the HTML5 build is supported."))
	end
	if not state.initialized then
		return call_back(callback, failure("not_initialized", "Call gamavas.init first."))
	end
	state.next_id = state.next_id + 1
	local id = state.next_id
	state.waiting[id] = { callback = callback, shape = shape, required = required }
	local sent = run_js(
		"window.__gamavasDefold.invoke("
			.. id
			.. ","
			.. json.encode(method)
			.. ","
			.. json.encode(payload)
			.. ")"
	)
	if sent == nil then
		state.waiting[id] = nil
		call_back(callback, failure("error", "Couldn't reach the page."))
	end
end

--- True once Gamavas Passport knows who's signed in (including after a full-page sign-in).
function M.is_ready()
	return state.ready
end

--- True when a player is signed in. Players stay signed in between visits.
function M.is_signed_in()
	return state.player ~= nil
end

--- The signed-in player { id, handle, displayName, avatarUrl, email }, or nil.
function M.player()
	return copy(state.player)
end

--- Calls listener(player) whenever the player signs in or out (player is nil when signed out).
function M.on_player_changed(listener)
	table.insert(state.listeners, listener)
end

-- Lets options be left out: sign_in(callback) or sign_in({ email = true }, callback).
local function options_and_callback(options, callback)
	if type(options) == "function" then
		return {}, options
	end
	return options or {}, callback
end

--- Opens the Gamavas sign-in popup. Call from a click or tap. options: { email = false }.
-- callback(result): result.value is the player.
function M.sign_in(options, callback)
	options, callback = options_and_callback(options, callback)
	request("signIn", { email = options.email == true }, callback)
end

--- Signs the player out of this game (not of Gamavas).
function M.sign_out(callback)
	request("signOut", {}, callback, function()
		return true
	end)
end

--- Unlocks an achievement. options: { notify = true } shows the "Achievement unlocked" notice.
-- callback(result): result.value is { newlyUnlocked, xpAwarded, achievement }.
function M.unlock(key, options, callback)
	options, callback = options_and_callback(options, callback)
	request("unlock", { key = tostring(key), notify = options.notify ~= false }, callback)
end

--- This game's achievements: callback(result), result.value a list of
-- { key, name, description, iconUrl, xp, unlocked, unlockedAt }.
function M.achievements(callback)
	request("achievements", {}, callback, function(list)
		return list or {}
	end)
end

--- The player's Gamavas level: callback(result), result.value { xp, level, title, toNextLevel }.
function M.progress(callback)
	request("progress", {}, callback)
end

--- Whether the player owns your game: callback(result), result.value true or false.
function M.owns(callback)
	request("owns", {}, callback, function(owned)
		return owned == true
	end)
end

--- Opens Gamavas's checkout (paid with Gams). Call from a click or tap. callback(result):
-- result.value is true once the player owns the game, false if they closed it.
function M.purchase(callback)
	request("purchase", {}, callback, function(bought)
		return bought == true
	end)
end

--- Your game's items with what the player holds: callback(result), result.value a list of
-- { key, name, description, iconUrl, priceGams, kind, onSale, quantity, owned }.
function M.items(callback)
	request("items", {}, callback, function(list)
		return list or {}
	end)
end

--- Whether the player holds an item: callback(result), result.value true or false.
function M.owns_item(key, callback)
	request("items", {}, callback, function(list)
		for _, item in ipairs(list or {}) do
			if item.key == tostring(key) then
				return (tonumber(item.quantity) or 0) > 0
			end
		end
		return false
	end)
end

--- Opens Gamavas's checkout for an item: Gamavas shows the price in Gams and asks the player to
-- confirm. Call from a click or tap. options: { quantity = 1 } (consumables). callback(result):
-- result.value is true once they have it, false if they closed the checkout.
function M.buy(key, options, callback)
	options, callback = options_and_callback(options, callback)
	request("buy", { key = tostring(key), quantity = tonumber(options.quantity) or 1 }, callback, function(bought)
		return bought == true
	end)
end

--- Uses up some of a consumable the player holds (quantity defaults to 1). callback(result):
-- result.value is how many are left. Fails with conflict if they don't have that many.
function M.consume(key, quantity, callback)
	if type(quantity) == "function" then
		quantity, callback = 1, quantity
	end
	request("consume", { key = tostring(key), quantity = tonumber(quantity) or 1 }, callback, function(left)
		return tonumber(left) or 0
	end)
end

--- The player's access token, refreshed when needed: callback(result), result.value the token. Send
-- it to your own server, which asks Gamavas who it belongs to (@gamavas/pass-server's
-- verifyPlayer) instead of trusting a player ID from the game. Fails with signed_out.
function M.access_token(callback)
	request("getAccessToken", {}, callback, nil, { "signed_out", "Sign the player in first." })
end

-- For the tests: the page-side script, and a fresh start.
M._BRIDGE_JS = BRIDGE_JS
function M._reset()
	if state.timer and timer and timer.cancel then
		timer.cancel(state.timer)
	end
	state = {
		initialized = false,
		ready = false,
		player = nil,
		waiting = {},
		next_id = 0,
		listeners = {},
		timer = nil,
	}
end

return M
