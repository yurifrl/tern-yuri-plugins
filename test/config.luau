-- Checks for lib/yaml.luau and lib/config.luau (run by test/run.luau).
local yaml = require("../lib/yaml")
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
local function raises(fn: () -> (), needle: string, label: string)
	local ok, err = pcall(fn)
	assert(not ok, label .. ": expected an error")
	assert(string.find(tostring(err), needle, 1, true), label .. ": error '" .. tostring(err) .. "' lacks '" .. needle .. "'")
end

test("yaml: the bundle's example config", function()
	local d = yaml.decode([[
---
# comment line
claude:
  programs: [c, claude, headroom]   # trailing comment
  command_prefixes:
    - c
    - "claude"
claude-restore:
  records: ~/.local/state/cly/tern-claude
  resume: "c {flags} --resume {session}"
  replay: 'c {flags} {args}'
  default_flags: [--cli]
]])
	eq(d.claude.programs[3], "headroom", "flow list")
	eq(d.claude.command_prefixes[2], "claude", "block list, quoted")
	eq(d["claude-restore"].records, "~/.local/state/cly/tern-claude", "plain string with ~ and /")
	eq(d["claude-restore"].resume, "c {flags} --resume {session}", "double quoted")
	eq(d["claude-restore"].replay, "c {flags} {args}", "single quoted")
	eq(d["claude-restore"].default_flags[1], "--cli", "flow list of a dashed word")
end)

test("yaml: scalars", function()
	local d = yaml.decode("a: 1\nb: -2.5\nc: true\nd: false\ne: null\nf: ~\ng:\nh: 'it''s'\ni: \"tab\\there # not a comment\"\nj: a#b\nk: \"\"\n")
	eq(d.a, 1, "int")
	eq(d.b, -2.5, "float")
	eq(d.c, true, "true")
	eq(d.d, false, "false")
	eq(d.e, nil, "null")
	eq(d.f, nil, "~")
	eq(d.g, nil, "empty value")
	eq(d.h, "it's", "'' escape")
	eq(d.i, "tab\there # not a comment", "escapes and # in quotes")
	eq(d.j, "a#b", "# without space is text")
	eq(d.k, "", "empty quoted")
end)

test("yaml: lists of maps, flow maps, list at the key's indent", function()
	local d = yaml.decode([[
items:
- name: one
  size: 1
-   name: two
    tags: [x, y]
- plain
flow: { a: 1, "b c": [1, 2], d: {e: f} }
nested:
  deeper:
    deepest: yes
]])
	eq(d.items[1].name, "one", "map item")
	eq(d.items[1].size, 1, "map item second key")
	eq(d.items[2].name, "two", "extra spaces after dash")
	eq(d.items[2].tags[2], "y", "flow list in item")
	eq(d.items[3], "plain", "scalar item")
	eq(d.flow.a, 1, "flow map")
	eq(d.flow["b c"][2], 2, "quoted flow key")
	eq(d.flow.d.e, "f", "nested flow map")
	eq(d.nested.deeper.deepest, "yes", "yes stays a string")
end)

test("yaml: empty documents and edge input", function()
	eq(next(yaml.decode("")), nil, "empty")
	eq(next(yaml.decode("# only a comment\n\n")), nil, "comments only")
	eq(yaml.decode("a: 1\r\nb: 2\r\n").b, 2, "CRLF")
	eq(#yaml.decode("[]"), 0, "empty flow list")
end)

test("yaml: unsupported or broken input names the line", function()
	raises(function() yaml.decode("a: 1\n\tb: 2\n") end, "line 2", "tab indent")
	raises(function() yaml.decode("a: &x 1\n") end, "not supported", "anchor")
	raises(function() yaml.decode("a: |\n  text\n") end, "not supported", "block string")
	raises(function() yaml.decode("a: 1\na: 2\n") end, "duplicate key", "duplicate")
	raises(function() yaml.decode("a: [1, 2\n") end, "line 1", "unterminated flow")
	raises(function() yaml.decode("a: \"open\n") end, "unterminated", "unterminated quote")
	raises(function() yaml.decode("a:\n  b: 1\n c: 2\n") end, "line 3", "bad dedent")
	raises(function() yaml.decode("just words\nmore: 1\n") end, "line 1", "not a key")
end)

test("config: path and ~ expansion", function()
	local env = { HOME = "/home/u" }
	local function getenv(k: string): string? return env[k] end
	eq(config.path(getenv), "/home/u/.config/tern-yuri-plugins/config.yaml", "default path")
	env.TERN_YURI_PLUGINS_CONFIG = "/tmp/x.yaml"
	eq(config.path(getenv), "/tmp/x.yaml", "override")
	eq(config.expand("~/a/b", "/home/u"), "/home/u/a/b", "~/")
	eq(config.expand("~", "/home/u"), "/home/u", "~")
	eq(config.expand("/abs/~/x", "/home/u"), "/abs/~/x", "only a leading ~")
end)

test("config: merge keeps defaults for missing, wrong-kind and unknown keys", function()
	local defaults = { programs = { "claude" }, resume = "claude --resume {session}", enabled = true }
	local out, problems = config.merge(defaults, { programs = { "c", "claude" }, resume = 5, extra = 1, enabled = false })
	eq(out.programs[1], "c", "list taken")
	eq(out.resume, "claude --resume {session}", "wrong kind keeps default")
	eq(out.enabled, false, "boolean taken")
	eq(#problems, 2, "two problems")
	eq(problems[1], "'resume' should be a string", "kind problem")
	eq(problems[2], "unknown key 'extra'", "unknown key")
	local _, p2 = config.merge(defaults, { programs = { "c", 3 } })
	eq(p2[1], "'programs' should be a list", "mixed list rejected")
	local d3 = config.merge(defaults, nil)
	eq(d3.resume, defaults.resume, "no section")
	local _, p4 = config.merge(defaults, "oops")
	eq(p4[1], "section is not a map", "non-map section")
end)

test("config: reader parses on change, warns once, survives bad files", function()
	local files: { [string]: string } = {}
	local reads, warnings = 0, {}
	local reader = config.reader({
		getenv = function(k: string): string? return if k == "HOME" then "/h" else nil end,
		exists = function(p: string): boolean return files[p] ~= nil end,
		read = function(p: string, _max: number): string reads += 1; return files[p] end,
		warn = function(m: string) table.insert(warnings, m) end,
	})
	local P = "/h/.config/tern-yuri-plugins/config.yaml"
	local defaults = { programs = { "claude" } }
	eq(reader.section("claude", defaults).programs[1], "claude", "no file: defaults")
	eq(#warnings, 0, "no file is not a problem")
	files[P] = "claude:\n  programs: [c]\n"
	eq(reader.section("claude", defaults).programs[1], "c", "file read")
	eq(reader.section("claude", defaults).programs[1], "c", "same text, cached result")
	files[P] = "claude:\n  programs: [c\n"
	eq(reader.section("claude", defaults).programs[1], "claude", "broken file: defaults")
	eq(reader.section("claude", defaults).programs[1], "claude", "still broken")
	eq(#warnings, 1, "one warning per broken text")
	assert(string.find(warnings[1], "line 2", 1, true), "warning names the line")
	files[P] = "claude:\n  programz: [c]\n"
	reader.section("claude", defaults)
	reader.section("claude", defaults)
	eq(#warnings, 2, "typo warned once")
	assert(string.find(warnings[2], "unknown key 'programz'", 1, true), "typo named")
	eq(reader.path(), P, "path")
end)

test("config: a symlinked file (capped read refused) is read whole", function()
	local reader = config.reader({
		getenv = function(k: string): string? return if k == "HOME" then "/h" else nil end,
		exists = function(_p: string): boolean return true end,
		read = function(_p: string, max: number?): string
			if max then error("not a regular non-symlink file") end
			return "claude-restore:\n  records: ~/r\n"
		end,
		warn = function(m: string) error("unexpected warning: " .. m) end,
	})
	eq(reader.section("claude-restore", { records = "" }).records, "~/r", "symlinked config read")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("shared tests failed")
end

return nil
