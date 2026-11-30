--!strict
-- Claude Code TUIs as agent blocks. They are plain programs in shell panes, so
-- cx.agents:list() never has them; the claude-state plugin publishes them in a
-- shared file (claude-state/CONTRACT.md) and this turns that snapshot into
-- AgentBlock-shaped records the watcher already understands.

local M = {}

-- How old a snapshot may be before it counts as gone (claude-state stopped).
M.STALE_MS = 15000

export type Block = {
	pane: number,
	command: string?,
	model: string?,
	cwd: string,
	state: string,
	last_message: string?,
}

-- `blocks` plus the snapshot's panes; a pane already in `blocks` (a tern acp
-- or tclaude chat) keeps Tern's own record. `now_ms` is epoch milliseconds.
function M.merge(blocks: { Block }, snapshot: any, now_ms: number): { Block }
	if type(snapshot) ~= "table" or type(snapshot.updated) ~= "number" or type(snapshot.panes) ~= "table" then
		return blocks
	end
	if now_ms - snapshot.updated > M.STALE_MS then
		return blocks
	end
	local have: { [number]: boolean } = {}
	for _, a in blocks do
		have[a.pane] = true
	end
	local out = table.clone(blocks)
	for key, p in snapshot.panes do
		local pane = tonumber(key)
		if pane and not have[pane] and type(p) == "table" and type(p.state) == "string" then
			table.insert(out, {
				pane = pane,
				command = "claude",
				model = nil,
				cwd = if type(p.cwd) == "string" then p.cwd else "",
				state = p.state,
				last_message = if type(p.last_message) == "string" then p.last_message else nil,
			})
		end
	end
	return out
end

return M
