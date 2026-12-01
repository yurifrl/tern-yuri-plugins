--!strict
-- The Claude Code snapshot the claude-state feature publishes and tab-status
-- and chirp read, through ctx.shared (kv "shared.claude-panes"):
--
--   { version = 1, updated = <epoch ms>, panes = { ["<pane id>"] = Pane } }
--
-- Pane: pid, session, cwd, status (Claude's word: busy | shell | waiting |
-- idle), state (Tern's agent word: working | waiting_input | idle),
-- waiting_for?, since? (epoch ms of the last status change), last_message?.

local M = {}

M.KEY = "claude-panes"
M.VERSION = 1
-- Older than this, the snapshot is stale: claude-state stopped or is off.
M.STALE_MS = 15000

--- The snapshot's panes when it is fresh at `now_ms`, else nil.
function M.fresh(snapshot: any, now_ms: number): { [string]: any }?
	if type(snapshot) ~= "table" or type(snapshot.updated) ~= "number" or type(snapshot.panes) ~= "table" then
		return nil
	end
	if now_ms - snapshot.updated > M.STALE_MS then
		return nil
	end
	return snapshot.panes
end

--- The fresh panes from `shared` (ctx.shared), or nil.
function M.panes(shared: any): { [string]: any }?
	return M.fresh(shared.get(M.KEY), os.time() * 1000)
end

return M
