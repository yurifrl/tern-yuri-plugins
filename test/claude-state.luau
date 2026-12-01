-- Standalone checks for lib/state.luau: `luau test/run.luau` from plugins/claude-state/.
local state = require("../features/claude-state/state")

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

-- A tiny decoder for the fixtures: entries are built as Luau tables and
-- "encoded" by key, so tests need no JSON library.
local entries: { [string]: any } = {}
local function line(key: string, value: any): string
	entries[key] = value
	return key
end
local function decode(s: string): any
	local v = entries[s]
	if v == nil then
		error("bad json")
	end
	return v
end

test("status maps onto agent states", function()
	eq(state.state("busy"), "working", "busy")
	eq(state.state("shell"), "working", "shell")
	eq(state.state("waiting"), "waiting_input", "waiting")
	eq(state.state("idle"), "idle", "idle")
	eq(state.state(nil), "idle", "missing")
end)

test("slug matches Claude Code's project folder names", function()
	eq(state.slug("/Users/yuri/Workdir/Yuri/tern"), "-Users-yuri-Workdir-Yuri-tern", "path")
	eq(state.slug("/a/b.c_d"), "-a-b-c-d", "dots and underscores")
end)

test("session records are validated", function()
	assert(state.session({ pid = 1, sessionId = "abc-1", cwd = "/" }), "valid")
	eq(state.session({ pid = 1, sessionId = "a b", cwd = "/" }), nil, "bad id")
	eq(state.session({ sessionId = "x", cwd = "/" }), nil, "no pid")
	eq(state.session("nope"), nil, "not a table")
end)

test("script output maps pids to panes and drops non-Tern pids", function()
	local m = state.panes("10\t111\tMon Dec  1 18:17:37 2026\n11\t\tMon Dec  1 01:00:00 2026\n12\t222\t\n13\t333\n")
	eq(m[10].pane, "111", "first")
	eq(m[10].start, "Mon Dec 1 18:17:37 2026", "start time squashed")
	eq(m[11], nil, "outside Tern")
	eq(m[12].pane, "222", "no start time")
	eq(m[12].start, "", "empty start")
	eq(m[13].pane, "333", "old two-column output")
end)

test("a reused pid is not taken for the claude that had it", function()
	local s = { pid = 10, sessionId = "s", cwd = "/", procStart = "Mon Dec  1 18:17:37 2026" }
	local live = state.panes("10\t111\tMon Dec  1 18:17:37 2026\n")
	local reused = state.panes("10\t111\tTue Dec  2 09:00:00 2026\n")
	eq(state.pick({ s }, live)["111"], s, "same process")
	eq(state.pick({ s }, reused)["111"], nil, "pid reused by another process")
	local unknown = { pid = 10, sessionId = "s", cwd = "/" }
	eq(state.pick({ unknown }, reused)["111"], unknown, "no procStart: trusted")
end)

test("long messages are clipped on UTF-8 boundaries", function()
	eq(state.clip("short", 10), "short", "short kept")
	local long = string.rep("é", 3000) -- 6000 bytes
	local clipped = state.clip(long, 4000)
	assert(#clipped <= 4000 + 5, "within the cap")
	assert(utf8.len(clipped) ~= nil, "still valid UTF-8")
	assert(string.find(clipped, "…", 1, true), "marks the cut")
end)

test("pick prefers the interactive, oldest session in a pane", function()
	local outer = { pid = 1, sessionId = "outer", cwd = "/", kind = "interactive", startedAt = 100 }
	local nested = { pid = 2, sessionId = "nested", cwd = "/", kind = "interactive", startedAt = 200 }
	local bg = { pid = 3, sessionId = "bg", cwd = "/", kind = "background", startedAt = 50 }
	local other = { pid = 4, sessionId = "other", cwd = "/", kind = "interactive", startedAt = 10 }
	local function proc(pane: string): state.Proc
		return { pane = pane, start = "" }
	end
	local best = state.pick({ nested, bg, outer, other }, { [1] = proc("p1"), [2] = proc("p1"), [3] = proc("p1"), [4] = proc("p2") })
	eq(best.p1.sessionId, "outer", "pane 1")
	eq(best.p2.sessionId, "other", "pane 2")
end)

test("last_message returns the last assistant text, skipping tool calls and junk", function()
	local tail = table.concat({
		"truncated garbage {",
		line("a1", { type = "assistant", message = { content = { { type = "text", text = "first" } } } }),
		line("u1", { type = "user", message = { content = "assistant said" } }),
		line("a2", { type = "assistant", message = { content = { { type = "text", text = "final answer" } } } }),
		line("a3", { type = "assistant", message = { content = { { type = "tool_use", name = "Bash" } } } }),
		line("s1", { type = "system", content = "x" }),
	}, "\n")
	-- a1/a2/a3 keys hold no '"assistant"' marker, so use real-looking lines.
	local real: { string } = {}
	for l in string.gmatch(tail, "[^\n]+") do
		table.insert(real, if entries[l] and entries[l].type == "assistant" then '{"type":"assistant"}' .. l else l)
	end
	local function dec(s: string): any
		return decode((string.gsub(s, '^{"type":"assistant"}', "")))
	end
	eq(state.last_message(table.concat(real, "\n"), dec), "final answer", "last text")
	eq(state.last_message("", dec), nil, "empty")
end)

test("pane keeps the last message only within the same session", function()
	local s = { pid = 1, sessionId = "s", cwd = "/", status = "idle", statusUpdatedAt = 5 }
	local before = state.pane(s, nil)
	before.last_message = "hi"
	eq(state.pane(s, before).last_message, "hi", "same session")
	eq(state.pane({ pid = 1, sessionId = "t", cwd = "/" }, before).last_message, nil, "new session")
end)

test("transcript is read when a turn ends, not while working", function()
	local working = state.pane({ pid = 1, sessionId = "s", cwd = "/", status = "busy", statusUpdatedAt = 1 }, nil)
	local idle = state.pane({ pid = 1, sessionId = "s", cwd = "/", status = "idle", statusUpdatedAt = 2 }, working)
	eq(state.wants_transcript(working, nil), false, "working")
	eq(state.wants_transcript(idle, working), true, "turn ended")
	eq(state.wants_transcript(idle, idle), false, "unchanged")
	eq(state.wants_transcript(idle, nil), true, "first sight")
	local waiting = state.pane({ pid = 1, sessionId = "s", cwd = "/", status = "waiting", statusUpdatedAt = 3 }, idle)
	eq(waiting.state, "waiting_input", "waiting state")
	eq(state.wants_transcript(waiting, idle), true, "waiting")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("claude-state tests failed")
end

return nil
