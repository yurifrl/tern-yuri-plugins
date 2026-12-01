--!strict
-- Claude Code TUIs as agent blocks. They are plain programs in shell panes, so
-- cx.agents:list() never has them; the claude-state feature publishes them
-- (lib/claude.luau) and this turns its panes into AgentBlock-shaped records
-- the watcher already understands.

local M = {}

export type Block = {
	pane: number,
	command: string?,
	model: string?,
	cwd: string,
	state: string,
	last_message: string?,
	-- When Claude's status last changed (epoch ms): two prompts in one turn can
	-- share their text, so this tells them apart. Nil for agent blocks.
	since: number?,
}

-- What makes one spoken turn different from the next, for the once-per-turn
-- record: the state and its text, plus `since` for Claude panes.
function M.signature(state: string, text_hash: number, since: number?): string
	return if since then string.format("%s:%d:%d", state, text_hash, since) else string.format("%s:%d", state, text_hash)
end

-- `blocks` plus Claude's fresh `panes` (nil: none); a pane already in
-- `blocks` (a tern acp chat) keeps Tern's own record.
function M.merge(blocks: { Block }, panes: { [string]: any }?): { Block }
	if not panes then
		return blocks
	end
	local have: { [number]: boolean } = {}
	for _, a in blocks do
		have[a.pane] = true
	end
	local out = table.clone(blocks)
	for key, p in panes do
		local pane = tonumber(key)
		if pane and not have[pane] and type(p) == "table" and type(p.state) == "string" then
			table.insert(out, {
				pane = pane,
				command = "claude",
				model = nil,
				cwd = if type(p.cwd) == "string" then p.cwd else "",
				state = p.state,
				last_message = if type(p.last_message) == "string" then p.last_message else nil,
				since = if type(p.since) == "number" then p.since else nil,
			})
		end
	end
	return out
end

return M
