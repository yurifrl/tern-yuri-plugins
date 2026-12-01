--!strict
-- claude-restore (host): resume a Claude Code TUI in its pane after the
-- session daemon restarts.
--
-- Tern reopens `tern acp` and omp chats itself; a claude started in a shell is
-- just a program there, so a daemon restart (crash, update it can't take in
-- place) leaves a bare shell. A Claude Code SessionStart/SessionEnd hook (for
-- example `cly claude-tern-pane`) keeps one record per pane in the configured
-- `records` folder: <records>/<TERN_PANE>.json. When the daemon spawns that
-- pane's shell again (same pane id), this has fish run the configured `resume`
-- command at its first prompt, or `replay` when the session was never saved
-- (restore.luau). The line is typed at the prompt rather than run by `-C`, so
-- Tern sees the command, names the tab after it and shows its icon.
--
-- Settings: `claude-restore` in config.yaml, read at each spawn. Without
-- `records` nothing is restored.

local config = require("../../lib/config")
local restore = require("./restore")

-- The last decisions, newest last, shared as "restore-log" for the window's
-- "Claude Restore: Show last restores" command.
local LOG_SIZE = 30

return function(tern: any, ctx: any)
	local HOME = tern.getenv("HOME") or ""
	local log: { any } = {}
	local flushing = false

	-- Notes one decision. The shared file is written from a timer, after the
	-- filter has answered, so the 50 ms spawn wait never pays for the write.
	local function note(pane: string?, program: string, outcome: string, started: number)
		table.insert(log, {
			at = os.time(),
			pane = pane or "",
			shell = string.match(program, "[^/]+$") or program,
			outcome = outcome,
			ms = math.floor((os.clock() - started) * 1000 * 10 + 0.5) / 10,
		})
		while #log > LOG_SIZE do
			table.remove(log, 1)
		end
		if not flushing then
			flushing = true
			tern.timer(0, function()
				flushing = false
				ctx.shared.set("restore-log", log)
			end)
		end
	end

	local function record(dir: string, pane: string): restore.Record?
		local path = dir .. "/" .. pane .. ".json"
		if not tern.fs.exists(path) then
			return nil
		end
		local ok, rec = pcall(function(): restore.Record?
			return restore.record(tern.json.decode(tern.fs.read(path, 65536)))
		end)
		return if ok then rec else nil
	end

	-- An ACP chat started as `c --acp` comes back through `c --acp`, keeping
	-- cly's environment (proxy, session name, --yolo); see restore.reopen.
	tern.on("reopen", function(ev: any): string?
		local started = os.clock()
		local names = ctx.config.section("claude", config.CLAUDE)
		local command = restore.reopen(ev, names.command_prefixes)
		note(
			tostring(ev.pane),
			"reopen",
			string.format(
				"%s %s [%s] line=%q tern=%q session=%q",
				tostring(ev.how), tostring(ev.agent), if command then "via " .. command else "Tern's own",
				tostring(ev.line), tostring(ev.command), tostring(ev.session)
			),
			started
		)
		return command
	end)

	tern.on("spawn", function(spec: any): any
		local started = os.clock()
		local pane = spec.env and spec.env.TERN_PANE
		if not pane or not string.match(pane, "^%d+$") then
			note(pane, spec.program, "no TERN_PANE", started)
			return nil
		end
		-- `-C` (init command, then interactive) is fish's; other shells keep a plain prompt.
		if string.match(spec.program, "[^/]+$") ~= "fish" then
			note(pane, spec.program, "not fish", started)
			return nil
		end
		local cfg = ctx.config.section("claude-restore", restore.DEFAULTS)
		if cfg.records == "" then
			note(pane, spec.program, "off: no records folder configured", started)
			return nil
		end
		local rec = record(config.expand(cfg.records, HOME), pane)
		if not rec then
			note(pane, spec.program, "no record", started)
			return nil
		end
		local line = restore.command(rec, cfg, tern.fs.exists)
		local cwd = if type(rec.cwd) == "string" and rec.cwd ~= "" and tern.fs.exists(rec.cwd) then rec.cwd else nil
		local args = table.clone(spec.args)
		table.insert(args, "-C")
		table.insert(args, restore.init(line, cwd))
		spec.args = args
		note(pane, spec.program, "restoring: " .. line, started)
		return spec
	end)
end
