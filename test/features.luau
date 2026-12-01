-- Checks for lib/features.luau: scoping, the event dispatcher, toggles.
local features = require("../lib/features")
local config = require("../lib/config")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(a: any, b: any, label: string)
	assert(a == b, label .. ": expected " .. tostring(b) .. ", got " .. tostring(a))
end

-- A fake Tern that records what features register.
local function fake(): any
	local t: any = { store = {}, handlers = {}, commands = {}, sheets = {}, logs = {} }
	t.kv = {
		get = function(k: string): any return t.store[k] end,
		set = function(k: string, v: any) t.store[k] = v end,
	}
	t.on = function(event: string, fn: any)
		assert(t.handlers[event] == nil, "one Tern handler per event")
		t.handlers[event] = fn
	end
	t.command = function(spec: any) t.commands[spec.id] = spec end
	t.css = function(id: string, css: string) t.sheets[id] = css end
	t.log = {}
	for _, level in { "debug", "info", "warn", "error" } do
		t.log[level] = function(...: any) table.insert(t.logs, level .. " " .. table.concat({ ... }, " ")) end
	end
	t.plugin = { dir = "/p", data = "/d" }
	t.getenv = function(k: string): string? return if k == "HOME" then "/h" else nil end
	return t
end

test("scoped kv, commands, css, log and plugin.dir", function()
	local t = fake()
	local view = features.scope(t, "chirp", "/p/features/chirp", features.bus(t))
	view.kv.set("enabled", false)
	eq(t.store["chirp.enabled"], false, "kv prefixed")
	eq(view.kv.get("enabled"), false, "kv read back")
	view.command({ id = "toggle", title = "x" })
	assert(t.commands["chirp-toggle"], "command id prefixed")
	view.css("status", "a{}")
	eq(t.sheets["chirp-status"], "a{}", "css prefixed")
	view.log.warn("hi")
	eq(t.logs[1], "warn chirp: hi", "log prefixed")
	eq(view.plugin.dir, "/p/features/chirp", "feature dir")
	eq(view.plugin.data, "/d", "plugin data passes through")
	eq(view.getenv("HOME"), "/h", "the rest is Tern's")
end)

test("two features share an event; a failing handler doesn't stop the other", function()
	local t = fake()
	local bus = features.bus(t)
	local a = features.scope(t, "a", "/a", bus)
	local b = features.scope(t, "b", "/b", bus)
	local seen = {}
	a.on("focus", function(ev: any) error("boom") end)
	b.on("focus", function(ev: any) table.insert(seen, ev.pane) end)
	t.handlers.focus({ pane = 7 })
	eq(seen[1], 7, "second handler ran")
	assert(string.find(t.logs[1], "focus handler failed", 1, true), "failure logged")
end)

test("spawn handlers chain the spec", function()
	local t = fake()
	local bus = features.bus(t)
	features.scope(t, "a", "/a", bus).on("spawn", function(spec: any): any
		spec.args = { "-a" }
		return spec
	end)
	features.scope(t, "b", "/b", bus).on("spawn", function(spec: any): any
		return nil -- leaves it alone
	end)
	features.scope(t, "c", "/c", bus).on("spawn", function(spec: any): any
		table.insert(spec.args, "-c")
		return spec
	end)
	local out = t.handlers.spawn({ args = {} })
	eq(table.concat(out.args, " "), "-a -c", "each sees the last result")
end)

test("start runs enabled halves in order, skips off ones, survives a crash", function()
	local t = fake()
	local order = {}
	local halves = {
		chirp = function(tern: any, ctx: any) table.insert(order, "chirp:" .. ctx.tag) end,
		["tab-status"] = function() error("broken") end,
		["claude-state"] = function(tern: any) table.insert(order, "state:" .. tern.plugin.dir) end,
	}
	local enabled = config.merge(features.DEFAULTS, { chirp = true, ["claude-state"] = true })
	local started = features.start(t, halves, enabled, { tag = "ctx" }, "/root")
	eq(table.concat(order, ","), "state:/root/features/claude-state,chirp:ctx", "order and ctx")
	eq(table.concat(started, ","), "claude-state,chirp", "started list")
	local off = config.merge(features.DEFAULTS, { chirp = false })
	order = {}
	features.start(fake(), { chirp = halves.chirp }, off, { tag = "x" }, "/root")
	eq(#order, 0, "chirp off")
end)

test("every feature defaults on; config can only switch known features", function()
	for _, name in features.ORDER do
		eq(features.DEFAULTS[name], true, name .. " on by default")
	end
	local _, problems = config.merge(features.DEFAULTS, { chrip = false })
	eq(problems[1], "unknown key 'chrip'", "typo reported")
end)

test("shared: one file per key under plugin data, last good value on a bad read", function()
	local t = fake()
	local files: { [string]: string } = {}
	t.fs = {
		exists = function(p: string): boolean return files[p] ~= nil or p == "/d/shared" end,
		read = function(p: string): string return files[p] end,
		write = function(p: string, text: string) files[p] = text end,
		mkdir = function() end,
	}
	t.json = {
		encode = function(v: any): string return "n=" .. tostring(v.n) end,
		decode = function(text: string): any
			local n = string.match(text, "^n=(%d+)$")
			if not n then error("bad json") end
			return { n = tonumber(n) }
		end,
	}
	local shared = features.shared(t)
	eq(shared.get("snap"), nil, "missing: nil")
	shared.set("snap", { n = 1 })
	eq(files["/d/shared/snap.json"], "n=1", "written to its own file")
	eq(shared.get("snap").n, 1, "read back")
	files["/d/shared/snap.json"] = "n=" -- a write in progress
	eq(shared.get("snap").n, 1, "bad read keeps the last good value")
	eq(t.store["shared.snap"], nil, "nothing in kv")
end)

test("reopen chains the command; an action stops at the first handler that consumes it", function()
	local t = fake()
	local bus = features.bus(t)
	bus.add("reopen", function(ev: any): any return ev.command .. " --a" end)
	bus.add("reopen", function(ev: any): any return nil end)
	bus.add("reopen", function(ev: any): any return ev.command .. " --c" end)
	eq(t.handlers.reopen({ command = "omp" }), "omp --a --c", "chained")
	eq(t.handlers.reopen({ command = "omp" }) ~= nil, true, "returns the result")
	local calls = 0
	bus.add("widget_action", function(): any calls += 1; return true end)
	bus.add("widget_action", function(): any calls += 1; return true end)
	eq(t.handlers.widget_action({}), true, "consumed")
	eq(calls, 1, "second handler skipped")
	local fallthrough = 0
	bus.add("focus", function(): any fallthrough += 1; return true end)
	bus.add("focus", function(): any fallthrough += 1 end)
	t.handlers.focus({})
	eq(fallthrough, 2, "ordinary events reach every handler")
end)

print(string.format("features: %d passed, %d failed", passed, failed))
if failed > 0 then
	error("features tests failed")
end

return nil
