-- Tests for gamavas/pass.lua without Defold: stand-ins for html5.run (a fake page that records what
-- Lua sends and answers polls from an outbox the test fills), json and timer. Run from sdks/defold:
--   luajit tests/test_pass.lua
package.path = "./?.lua;" .. package.path

---------------------------------------------------------------------------------------------------
-- A small JSON, enough for the tests (Defold has its own json module).

local json_stub = {}

local function encode(value)
	local t = type(value)
	if t == "nil" then
		return "null"
	elseif t == "boolean" or t == "number" then
		return tostring(value)
	elseif t == "string" then
		return '"' .. value:gsub('[%c"\\]', function(c)
			local named = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n" }
			return named[c] or string.format("\\u%04x", c:byte())
		end) .. '"'
	elseif t == "table" then
		if #value > 0 then
			local parts = {}
			for _, v in ipairs(value) do
				parts[#parts + 1] = encode(v)
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys = {}
		for k in pairs(value) do
			keys[#keys + 1] = tostring(k)
		end
		table.sort(keys)
		local parts = {}
		for _, k in ipairs(keys) do
			parts[#parts + 1] = encode(k) .. ":" .. encode(value[k])
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("can't encode " .. t)
end

local function decode(text)
	local pos = 1
	local function space()
		pos = text:find("[^ \t\r\n]", pos) or #text + 1
	end
	local value
	local function str()
		local out = {}
		pos = pos + 1
		while true do
			local c = text:sub(pos, pos)
			if c == '"' then
				pos = pos + 1
				return table.concat(out)
			elseif c == "\\" then
				local n = text:sub(pos + 1, pos + 1)
				if n == "u" then
					out[#out + 1] = string.char(tonumber(text:sub(pos + 2, pos + 5), 16) % 256)
					pos = pos + 6
				else
					out[#out + 1] = ({ n = "\n", t = "\t", r = "\r", b = "\b", f = "\f" })[n] or n
					pos = pos + 2
				end
			elseif c == "" then
				error("unterminated string")
			else
				out[#out + 1] = c
				pos = pos + 1
			end
		end
	end
	function value()
		space()
		local c = text:sub(pos, pos)
		if c == "{" then
			local obj = {}
			pos = pos + 1
			space()
			if text:sub(pos, pos) == "}" then
				pos = pos + 1
				return obj
			end
			while true do
				space()
				local k = str()
				space()
				assert(text:sub(pos, pos) == ":", "expected :")
				pos = pos + 1
				obj[k] = value()
				space()
				local d = text:sub(pos, pos)
				pos = pos + 1
				if d == "}" then
					return obj
				end
				assert(d == ",", "expected ,")
			end
		elseif c == "[" then
			local arr, n = {}, 0
			pos = pos + 1
			space()
			if text:sub(pos, pos) == "]" then
				pos = pos + 1
				return arr
			end
			while true do
				n = n + 1
				arr[n] = value()
				space()
				local d = text:sub(pos, pos)
				pos = pos + 1
				if d == "]" then
					return arr
				end
				assert(d == ",", "expected ,")
			end
		elseif c == '"' then
			return str()
		elseif text:sub(pos, pos + 3) == "true" then
			pos = pos + 4
			return true
		elseif text:sub(pos, pos + 4) == "false" then
			pos = pos + 5
			return false
		elseif text:sub(pos, pos + 3) == "null" then
			pos = pos + 4
			return nil
		end
		local num = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
		assert(num and num ~= "", "bad JSON at " .. pos)
		pos = pos + #num
		return tonumber(num)
	end
	local result = value()
	space()
	assert(pos > #text, "trailing characters")
	return result
end

json_stub.encode = encode
json_stub.decode = decode

---------------------------------------------------------------------------------------------------
-- The fake page and timers.

local page
local timers
local printed

local function fresh_page()
	page = { bridge = 0, inits = {}, invokes = {}, outbox = {}, fail = false }
	timers = {}
	printed = {}
end

local html5_stub = {
	run = function(code)
		if page.fail then
			error("page error")
		end
		if code:find("window.__gamavasDefold = GD;", 1, true) then
			page.bridge = page.bridge + 1
			return "undefined"
		end
		local init = code:match("^window%.__gamavasDefold%.init%((.*)%)$")
		if init then
			page.inits[#page.inits + 1] = decode(init)
			return "undefined"
		end
		local id, method, payload = code:match('^window%.__gamavasDefold%.invoke%((%d+),("[^"]*"),(.*)%)$')
		if id then
			page.invokes[#page.invokes + 1] =
				{ id = tonumber(id), method = decode(method), payload = decode(payload) }
			return "undefined"
		end
		if code == "window.__gamavasDefold ? window.__gamavasDefold.poll() : ''" then
			if #page.outbox == 0 then
				return ""
			end
			local out = encode(page.outbox)
			page.outbox = {}
			return out
		end
		error("unexpected JavaScript: " .. code)
	end,
}

_G.json = json_stub
_G.timer = {
	delay = function(seconds, repeating, fn)
		timers[#timers + 1] = { seconds = seconds, repeating = repeating, fn = fn }
		return #timers
	end,
	cancel = function() end,
}
_G.html5 = html5_stub
local real_print = print
_G.print = function(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[#parts + 1] = tostring((select(i, ...)))
	end
	printed[#printed + 1] = table.concat(parts, " ")
end

local gamavas = require("gamavas.pass")

--- The page sends these messages; one timer tick picks them up.
local function deliver(...)
	for _, message in ipairs({ ... }) do
		page.outbox[#page.outbox + 1] = message
	end
	timers[1].fn()
end

local function last_invoke()
	return page.invokes[#page.invokes]
end

local function recorder()
	local calls = {}
	return function(...)
		calls[#calls + 1] = { ... }
	end, calls
end

local PLAYER = { id = "u1", handle = "ace", displayName = "Ace" }

---------------------------------------------------------------------------------------------------
-- A tiny runner.

local tests = {}
local function test(name, fn)
	tests[#tests + 1] = { name = name, fn = fn }
end

local function eq(actual, expected, path)
	path = path or "value"
	if type(expected) == "table" then
		assert(type(actual) == "table", path .. ": expected a table, got " .. tostring(actual))
		for k, v in pairs(expected) do
			eq(actual[k], v, path .. "." .. tostring(k))
		end
		for k in pairs(actual) do
			assert(expected[k] ~= nil, path .. "." .. tostring(k) .. ": unexpected")
		end
	else
		assert(
			actual == expected,
			path .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual)
		)
	end
end

local function started(options)
	gamavas.init("client-1", options)
	return gamavas
end

---------------------------------------------------------------------------------------------------

test("init sends the bridge and the options, and starts checking for answers", function()
	started({ issuer = "https://staging.gamavas.fun/api/auth/", test = true })
	eq(page.bridge, 1)
	eq(page.inits, {
		{
			clientId = "client-1",
			issuer = "https://staging.gamavas.fun/api/auth",
			analytics = true,
			test = true,
		},
	})
	eq(#timers, 1)
	eq(timers[1].repeating, true)
	assert(timers[1].seconds <= 0.1)
end)

test("defaults, and a second init is ignored", function()
	gamavas.init("  client-1  ")
	gamavas.init("client-2", { analytics = false })
	eq(page.inits, {
		{ clientId = "client-1", issuer = "https://gamavas.fun/api/auth", analytics = true, test = false },
	})
	eq(page.bridge, 1)
end)

test("analytics can be turned off", function()
	started({ analytics = false })
	eq(page.inits[1].analytics, false)
end)

test("calls before init fail with not_initialized", function()
	local cb, calls = recorder()
	gamavas.progress(cb)
	eq(calls, { { { ok = false, error = "not_initialized", message = "Call gamavas.init first." } } })
	gamavas.init("   ")
	eq(page.bridge, 0)
	eq(#printed, 1)
end)

test("outside HTML5, init says so and calls fail with unsupported", function()
	_G.html5 = nil
	gamavas.init("client-1")
	local cb, calls = recorder()
	gamavas.sign_in(cb)
	_G.html5 = html5_stub
	eq(calls[1][1].error, "unsupported")
	eq(page.bridge, 0)
	assert(printed[1]:find("HTML5"))
end)

test("ready, and a remembered player", function()
	started()
	local listener, heard = recorder()
	gamavas.on_player_changed(listener)
	eq(gamavas.is_ready(), false)
	deliver({ type = "player", player = PLAYER, ready = true })
	eq(gamavas.is_ready(), true)
	eq(gamavas.is_signed_in(), true)
	eq(gamavas.player(), PLAYER)
	eq(heard, { { PLAYER } })
end)

test("the player is a copy", function()
	started()
	deliver({ type = "player", player = PLAYER, ready = true })
	gamavas.player().handle = "changed"
	eq(gamavas.player().handle, "ace")
end)

test("sign in: the request, the player change, the result", function()
	started()
	deliver({ type = "player", ready = true })
	local listener, heard = recorder()
	gamavas.on_player_changed(listener)
	local cb, calls = recorder()
	gamavas.sign_in({ email = true }, cb)
	eq(last_invoke(), { id = 1, method = "signIn", payload = { email = true } })
	gamavas.sign_in(function() end)
	eq(last_invoke().payload, { email = false })
	deliver({ type = "player", player = PLAYER }, { type = "reply", id = 1, ok = true, data = PLAYER })
	eq(heard, { { PLAYER } })
	eq(calls, { { { ok = true, value = PLAYER, error = "", message = "" } } })
	eq(gamavas.is_signed_in(), true)
end)

test("a failure", function()
	started()
	local cb, calls = recorder()
	gamavas.sign_in(cb)
	deliver({ type = "reply", id = 1, ok = false, code = "popup_closed", message = "Closed." })
	eq(calls, { { { ok = false, error = "popup_closed", message = "Closed." } } })
end)

test("sign out tells the listener with nil", function()
	started()
	deliver({ type = "player", player = PLAYER, ready = true })
	local listener, heard = recorder()
	gamavas.on_player_changed(listener)
	local cb, calls = recorder()
	gamavas.sign_out(cb)
	eq(last_invoke(), { id = 1, method = "signOut", payload = {} })
	deliver({ type = "player" }, { type = "reply", id = 1, ok = true })
	eq(#heard, 1)
	eq(heard[1][1], nil)
	eq(calls[1][1].value, true)
	eq(gamavas.is_signed_in(), false)
end)

test("unlock: the notice is on unless turned off", function()
	started()
	gamavas.unlock("first-win", function() end)
	eq(last_invoke().payload, { key = "first-win", notify = true })
	local cb, calls = recorder()
	gamavas.unlock("speedy", { notify = false }, cb)
	eq(last_invoke().payload, { key = "speedy", notify = false })
	deliver({
		type = "reply",
		id = 2,
		ok = true,
		data = { newlyUnlocked = true, xpAwarded = 50, achievement = { key = "speedy" } },
	})
	eq(calls[1][1].value.xpAwarded, 50)
end)

test("achievements, progress, owns and purchase", function()
	started()
	local results = {}
	local function keep(name)
		return function(r)
			results[name] = r
		end
	end
	gamavas.achievements(keep("achievements"))
	gamavas.progress(keep("progress"))
	gamavas.owns(keep("owns"))
	gamavas.purchase(keep("purchase"))
	local methods = {}
	for _, call in ipairs(page.invokes) do
		methods[#methods + 1] = call.method
	end
	eq(methods, { "achievements", "progress", "owns", "purchase" })
	deliver(
		{ type = "reply", id = 1, ok = true, data = {} },
		{ type = "reply", id = 2, ok = true, data = { level = 4, xp = 1250 } },
		{ type = "reply", id = 3, ok = true, data = false },
		{ type = "reply", id = 4, ok = true, data = true }
	)
	eq(results.achievements.value, {})
	eq(results.progress.value, { level = 4, xp = 1250 })
	eq(results.owns.value, false)
	eq(results.purchase.value, true)
end)

test("items: the inventory, owns_item, buy and consume", function()
	started()
	local results = {}
	local function keep(name)
		return function(r)
			results[name] = r
		end
	end
	local inventory = {
		{ key = "gold-sword", quantity = 0 },
		{ key = "potion", quantity = 3 },
	}
	gamavas.items(keep("items"))
	gamavas.owns_item("potion", keep("owns_item"))
	gamavas.buy("potion", { quantity = 2 }, keep("buy"))
	gamavas.consume("potion", keep("consume"))
	local sent = {}
	for _, call in ipairs(page.invokes) do
		sent[#sent + 1] = { method = call.method, payload = call.payload }
	end
	eq(sent, {
		{ method = "items", payload = {} },
		{ method = "items", payload = {} },
		{ method = "buy", payload = { key = "potion", quantity = 2 } },
		{ method = "consume", payload = { key = "potion", quantity = 1 } },
	})
	deliver(
		{ type = "reply", id = 1, ok = true, data = inventory },
		{ type = "reply", id = 2, ok = true, data = inventory },
		{ type = "reply", id = 3, ok = true, data = true },
		{ type = "reply", id = 4, ok = true, data = 4 }
	)
	eq(results.items.value[2].quantity, 3)
	eq(results.owns_item.value, true)
	eq(results.buy.value, true)
	eq(results.consume.value, 4)
end)

test("access token: the token, or signed_out when there's none", function()
	started()
	local cb, calls = recorder()
	gamavas.access_token(cb)
	eq(last_invoke(), { id = 1, method = "getAccessToken", payload = {} })
	gamavas.access_token(cb)
	deliver({ type = "reply", id = 1, ok = true, data = "token-1" }, { type = "reply", id = 2, ok = true })
	eq(calls[1][1], { ok = true, value = "token-1", error = "", message = "" })
	eq(calls[2][1], { ok = false, error = "signed_out", message = "Sign the player in first." })
end)

test("a callback that errors is reported, and the rest still works", function()
	started()
	gamavas.owns(function()
		error("bug in the game")
	end)
	gamavas.owns(nil)
	local cb, calls = recorder()
	gamavas.owns(cb)
	deliver(
		{ type = "reply", id = 1, ok = true, data = true },
		{ type = "reply", id = 2, ok = true, data = true },
		{ type = "reply", id = 3, ok = true, data = true }
	)
	eq(#calls, 1)
	assert(printed[1]:find("bug in the game"))
end)

test("if the page throws, the call fails instead of waiting forever", function()
	started()
	page.fail = true
	local cb, calls = recorder()
	gamavas.progress(cb)
	page.fail = false
	eq(calls[1][1].ok, false)
	eq(calls[1][1].error, "error")
end)

test("unknown replies and garbage are ignored", function()
	started()
	deliver({ type = "reply", id = 99, ok = true }, { type = "other" })
	page.outbox = {}
	local real = html5_stub.run
	html5_stub.run = function(code)
		if code:find("poll", 1, true) then
			return "not json"
		end
		return real(code)
	end
	timers[1].fn()
	html5_stub.run = real
	eq(gamavas.is_ready(), false)
end)

test("the script-loading error is printed", function()
	started()
	deliver({ type = "player", ready = true, error = "Couldn't load the Gamavas script." })
	eq(gamavas.is_ready(), true)
	assert(printed[1]:find("Couldn't load"))
end)

---------------------------------------------------------------------------------------------------

local failed = 0
for _, t in ipairs(tests) do
	fresh_page()
	gamavas._reset()
	local fine, err = pcall(t.fn)
	if fine then
		real_print("ok   " .. t.name)
	else
		failed = failed + 1
		real_print("FAIL " .. t.name .. "\n     " .. tostring(err))
	end
end
real_print(string.format("%d passed, %d failed", #tests - failed, failed))
os.exit(failed == 0 and 0 or 1)
