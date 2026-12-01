-- Checks for features/claude-restore/restore.luau (run by test/run.luau).
local restore = require("../features/claude-restore/restore")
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
	assert(a == b, label .. ": expected [" .. tostring(b) .. "], got [" .. tostring(a) .. "]")
end
local function yes(_: string): boolean return true end
local function no(_: string): boolean return false end

-- cly's settings, as the dotfiles config.yaml sets them.
local CLY = config.merge(restore.DEFAULTS, {
	records = "~/.local/state/cly/tern-claude",
	resume = "c {flags} --resume {session}",
	replay = "c {flags} {args}",
	default_flags = { "--cli" },
}) :: any

test("defaults are plain claude and leave restore off", function()
	eq(restore.DEFAULTS.records, "", "no records folder")
	local rec = assert(restore.record({ session_id = "abc-123" }))
	eq(restore.command(rec, restore.DEFAULTS :: any, yes), "claude --resume abc-123", "generic resume")
end)

test("resume with the record's flags", function()
	local rec = assert(restore.record({ session_id = "s-1", transcript_path = "/t.jsonl", flags = { "--cli", "--model-x" } }))
	eq(restore.command(rec, CLY, yes), "c --cli --model-x --resume s-1", "resume")
end)

test("default flags only when the record has none", function()
	local rec = assert(restore.record({ session_id = "s-1" }))
	eq(restore.command(rec, CLY, yes), "c --cli --resume s-1", "default flags")
	local empty = assert(restore.record({ session_id = "s-1", flags = {} }))
	eq(restore.command(empty, CLY, yes), "c --resume s-1", "an empty list is the record's choice")
end)

test("replay the original args when the transcript is missing", function()
	local rec = assert(restore.record({ session_id = "s-1", transcript_path = "/gone.jsonl", flags = { "--cli" }, args = { "fix it's bug", "-p" } }))
	eq(restore.command(rec, CLY, no), "c --cli 'fix it\\'s bug' '-p'", "replay quotes args")
	local bare = assert(restore.record({ session_id = "s-1", transcript_path = "/gone.jsonl" }))
	eq(restore.command(bare, CLY, no), "c --cli", "no args, no trailing space")
end)

test("unsafe flags and session ids are refused", function()
	local rec = assert(restore.record({ session_id = "s-1", flags = { "--ok", "-x", "--bad;rm", 5 } }))
	eq(restore.command(rec, CLY, yes), "c --ok --resume s-1", "only --word flags")
	eq(restore.record({ session_id = "a b" }), nil, "space in id")
	eq(restore.record({ session_id = "x;y" }), nil, "shell char in id")
	eq(restore.record({}), nil, "no id")
	eq(restore.record("nope"), nil, "not a table")
end)

test("unknown placeholders vanish, literal text stays", function()
	local cfg = config.merge(restore.DEFAULTS, { resume = "headroom wrap claude {flags} --resume {session} {nope}" }) :: any
	local rec = assert(restore.record({ session_id = "s-1" }))
	eq(restore.command(rec, cfg, yes), "headroom wrap claude --resume s-1", "unknown placeholder")
end)

test("drop_flags leaves out flags that are now the default", function()
	local cfg = config.merge(restore.DEFAULTS, {
		resume = "c {flags} --resume {session}",
		replay = "c {flags} {args}",
		drop_flags = { "--cli" },
	}) :: any
	local rec = assert(restore.record({ session_id = "s-1", flags = { "--cli", "--yolo" }, args = { "-r" } }))
	eq(restore.command(rec, cfg, yes), "c --yolo --resume s-1", "--cli dropped, others kept")
	local cly = assert(restore.record({ session_id = "s-1", transcript_path = "/gone", flags = { "--cli" }, args = { "-r" } }))
	eq(restore.command(cly, cfg, no), "c '-r'", "replay without --cli")
end)

test("an ACP chat started as c --acp reopens through c --acp", function()
	local prefixes = { "c", "claude" }
	local function ev(line: string?, command: string?, agent: string?): any
		return { agent = agent or "acp", line = line, command = command or "tern acp claude", session = "x", how = "resume", pane = 1 }
	end
	eq(restore.reopen(ev("c --acp"), prefixes), "c --acp", "plain")
	eq(restore.reopen(ev("c --acp --yolo"), prefixes), "c --acp --yolo", "yolo kept")
	eq(restore.reopen(ev("c --yolo --acp -r abc"), prefixes), "c --acp --yolo", "resume args dropped, Tern adds its own")
	eq(restore.reopen(ev("tern acp claude"), prefixes), nil, "started without the wrapper: Tern's")
	eq(restore.reopen(ev("c"), prefixes), nil, "a TUI line is not an ACP chat")
	eq(restore.reopen(ev("c --acp", "tern acp"), prefixes), nil, "Tern's command lacks the agent: not equivalent")
	eq(restore.reopen(ev("c --acp", "tern acp claude --mode plan"), prefixes), nil, "extra args Tern keeps: not equivalent")
	eq(restore.reopen(ev("c --acp", nil, "omp"), prefixes), nil, "omp chats untouched")
	eq(restore.reopen(ev(nil), prefixes), nil, "no line")
	eq(restore.reopen(ev("x --acp"), prefixes), nil, "unknown wrapper")
end)

test("fish init cds, then types and runs the line once", function()
	local init = restore.init("c --cli --resume s-1", "/w/it's here")
	eq(string.sub(init, 1, 20), "cd '/w/it\\'s here'; ", "quoted cd")
	assert(string.find(init, "commandline -r 'c --cli --resume s-1'; commandline -f execute", 1, true), "types and runs")
	assert(string.find(init, "functions -e __tern_claude_restore", 1, true), "runs once")
	eq(string.sub(restore.init("x", nil), 1, 8), "function", "no cwd, no cd")
end)

test("the shared claude defaults are generic", function()
	eq(#config.CLAUDE.programs, 1, "one program")
	eq(config.CLAUDE.programs[1], "claude", "claude only")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("claude-restore tests failed")
end

return nil
