--!strict
-- Resume a Claude Code TUI in its pane after the session daemon restarts.
--
-- Tern reopens `tern acp` and omp chats itself; a claude started in a shell is
-- just a program there, so a daemon restart (crash, update it can't take in
-- place) leaves a bare shell. A Claude Code SessionStart/SessionEnd hook (for
-- example `cly claude-tern-pane`) keeps one record per pane in the configured
-- `records` folder: <records>/<TERN_PANE>.json. When the daemon spawns that
-- pane's shell again (same pane id), this hook has fish run the configured
-- `resume` command at its first prompt, or `replay` when the session was never
-- saved (lib/restore.luau). The line is typed at the prompt rather than run by
-- `-C`, so Tern sees the command, names the tab after it and shows its icon.
--
-- Settings: `claude-cli-restore` in ~/.config/tern-yuri-plugins/config.yaml,
-- read at each spawn. Without `records` nothing is restored.

local config = require("./lib/config")
local restore = require("./lib/restore")

local HOME = tern.getenv("HOME") or ""

local settings = config.reader({
	getenv = tern.getenv,
	exists = tern.fs.exists,
	read = tern.fs.read,
	warn = function(msg: string)
		tern.log.warn(msg)
	end,
})

local function record(dir: string, pane: string): restore.Record?
	local path = dir .. "/" .. pane .. ".json"
	if not tern.fs.exists(path) then
		return nil
	end
	local ok, rec = pcall(function(): any
		return restore.record(tern.json.decode(tern.fs.read(path, 65536)))
	end)
	return if ok then rec else nil
end

tern.on("spawn", function(spec: SpawnSpec): SpawnSpec
	local pane = spec.env.TERN_PANE
	if not pane or not string.match(pane, "^%d+$") then
		return spec
	end
	-- `-C` (init command, then interactive) is fish's; other shells keep a plain prompt.
	if string.match(spec.program, "[^/]+$") ~= "fish" then
		return spec
	end
	local cfg = settings.section("claude-cli-restore", restore.DEFAULTS) :: any
	if cfg.records == "" then
		return spec
	end
	local rec = record(config.expand(cfg.records, HOME), pane)
	if not rec then
		return spec
	end
	local line = restore.command(rec, cfg, tern.fs.exists)
	local cwd = if type(rec.cwd) == "string" and rec.cwd ~= "" and tern.fs.exists(rec.cwd) then rec.cwd else nil
	local args = table.clone(spec.args)
	table.insert(args, "-C")
	table.insert(args, restore.init(line, cwd))
	spec.args = args
	return spec
end)
