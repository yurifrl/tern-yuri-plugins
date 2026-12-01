--!strict
-- claude-state (host): publishes what each Claude Code TUI running in a Tern
-- pane is doing, for features that otherwise only see Tern's agent blocks
-- (tab-status, chirp).
--
-- Claude Code keeps <config>/sessions/<pid>.json up to date with a `status`
-- (busy, shell, waiting, idle), and every process started in a Tern pane
-- inherits TERN_PANE. Each poll this reads those records, asks
-- claude-panes.sh which pids still run and in which pane, reads the transcript
-- tail of any pane whose turn just ended, and publishes the snapshot as
-- ctx.shared "claude-panes" (lib/claude.luau). The host half runs once per
-- session daemon, so there is one poller however many windows are open.

local claude = require("../../lib/claude")
local state = require("./state")

local POLL_MS = 1000
local HEARTBEAT_S = 5
local TAIL_BYTES = 262144
local SESSION_BYTES = 65536

return function(tern: any, ctx: any)
	local HOME = tern.getenv("HOME") or ""
	local CONFIG = tern.getenv("CLAUDE_CONFIG_DIR")
	CONFIG = if CONFIG and CONFIG ~= "" then CONFIG else HOME .. "/.claude"
	local SESSIONS = CONFIG .. "/sessions"
	local SCRIPT = tern.plugin.dir .. "/claude-panes.sh"

	local panes: { [string]: state.Pane } = {}
	local last_json: string? = nil
	local last_write = 0
	local scanning = false
	local reading: { [string]: boolean } = {}

	local function sessions(): { state.Session }
		local out: { state.Session } = {}
		if not tern.fs.exists(SESSIONS) then
			return out
		end
		for _, name in tern.fs.list(SESSIONS) do
			if string.match(name, "^%d+%.json$") then
				local ok, s = pcall(function(): state.Session?
					return state.session(tern.json.decode(tern.fs.read(SESSIONS .. "/" .. name, SESSION_BYTES)))
				end)
				if ok and s then
					table.insert(out, s)
				end
			end
		end
		return out
	end

	-- Writes on change, and at least every HEARTBEAT_S so readers can tell a
	-- live publisher from a stopped one.
	local function publish()
		local now = os.time()
		local json = tern.json.encode(panes)
		if json == last_json and now - last_write < HEARTBEAT_S then
			return
		end
		last_json, last_write = json, now
		ctx.shared.set(claude.KEY, { version = claude.VERSION, updated = now * 1000, panes = panes })
	end

	-- Reads the pane's transcript tail, then publishes `p` with its last message.
	-- Until then the pane keeps its previous record, so readers see a turn's end
	-- and its message in the same snapshot.
	local function finish_turn(pane: string, p: state.Pane)
		local path = CONFIG .. "/projects/" .. state.slug(p.cwd) .. "/" .. p.session .. ".jsonl"
		local function settle(text: string?)
			reading[pane] = nil
			local current = panes[pane]
			if current and current.session == p.session and current.pid == p.pid then
				if text then
					p.last_message = text
				end
				panes[pane] = p
				publish()
			end
		end
		if not tern.fs.exists(path) then
			panes[pane] = p
			return
		end
		reading[pane] = true
		local started = pcall(tern.process.run, { "/usr/bin/tail", "-c", tostring(TAIL_BYTES), path }, { timeout_ms = 5000 }, function(res: any)
			settle(if res.status == 0 then state.last_message(res.stdout, tern.json.decode) else nil)
		end)
		if not started then
			settle(nil)
		end
	end

	local tick: () -> ()

	local function schedule()
		tern.timer(POLL_MS, function()
			tick()
		end)
	end

	tick = function()
		if scanning then
			schedule()
			return
		end
		local list = sessions()
		if #list == 0 then
			panes = {}
			publish()
			schedule()
			return
		end
		local argv = { "/bin/sh", SCRIPT }
		for _, s in list do
			table.insert(argv, string.format("%d", s.pid))
		end
		scanning = true
		local started = pcall(tern.process.run, argv, { timeout_ms = 5000 }, function(res: any)
			scanning = false
			if res.status == 0 then
				local next_panes: { [string]: state.Pane } = {}
				local turns: { [string]: state.Pane } = {}
				for pane, s in state.pick(list, state.panes(res.stdout)) do
					local before = panes[pane]
					local p = state.pane(s, before)
					if reading[pane] and before then
						next_panes[pane] = before
					elseif before and before.session == p.session and state.wants_transcript(p, before) then
						next_panes[pane] = before
						turns[pane] = p
					else
						next_panes[pane] = p
						if state.wants_transcript(p, before) then
							turns[pane] = p
						end
					end
				end
				panes = next_panes
				for pane, p in turns do
					finish_turn(pane, p)
				end
				publish()
			else
				tern.log.warn("claude-panes.sh exited", res.status, res.stderr)
			end
			schedule()
		end)
		if not started then
			scanning = false
			schedule()
		end
	end

	-- On start, not on an event: a plugin reload must restart the poll.
	tick()
end
