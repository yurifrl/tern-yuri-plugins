--!strict
-- Pure helpers for the Claude state producer: no tern.* calls, so test/run.luau
-- exercises them under the standalone luau runtime.
--
-- The contract other plugins read (CONTRACT.md beside this folder's plugin.toml):
--   { version = 1, updated = <epoch ms>, panes = { ["<pane id>"] = Pane } }

local M = {}

M.VERSION = 1

-- Claude Code's live status, from <config>/sessions/<pid>.json.
export type Session = {
	pid: number,
	sessionId: string,
	cwd: string,
	status: string?,
	waitingFor: string?,
	kind: string?,
	startedAt: number?,
	statusUpdatedAt: number?,
	procStart: string?,
}

-- A live process from claude-panes.sh.
export type Proc = { pane: string, start: string }

-- One Tern pane running Claude Code, as written to the shared file.
export type Pane = {
	pid: number,
	session: string,
	cwd: string,
	status: string, -- Claude Code's own word: busy, shell, waiting, idle
	state: string, -- the agent vocabulary Tern uses: working, waiting_input, idle
	waiting_for: string?,
	since: number?, -- statusUpdatedAt, epoch ms
	last_message: string?,
}

-- Claude Code's status mapped onto `AgentBlock.state`.
function M.state(status: string?): string
	if status == "busy" or status == "shell" then
		return "working"
	elseif status == "waiting" then
		return "waiting_input"
	end
	return "idle"
end

-- Claude Code's project folder name for a cwd: every non-alphanumeric byte is "-".
function M.slug(cwd: string): string
	return (string.gsub(cwd, "[^%w]", "-"))
end

-- A sessions/<pid>.json body, or nil when it is not a Claude session record.
function M.session(decoded: any): Session?
	if type(decoded) ~= "table" then
		return nil
	end
	if type(decoded.pid) ~= "number" or type(decoded.sessionId) ~= "string" or type(decoded.cwd) ~= "string" then
		return nil
	end
	if not string.match(decoded.sessionId, "^[%w%-]+$") then
		return nil
	end
	return decoded :: Session
end

-- Whitespace runs as one space, trimmed: `ps` pads a one-digit day.
local function squash(s: string): string
	return (string.gsub(string.gsub(s, "%s+", " "), "^ ?(.-) ?$", "%1"))
end

-- `claude-panes.sh` output ("PID\tPANE\tSTART" lines) as pid -> process;
-- empty pane ids (a claude outside Tern) are left out.
function M.panes(stdout: string): { [number]: Proc }
	local out: { [number]: Proc } = {}
	for row in string.gmatch(stdout, "[^\n]+") do
		local pid, pane, start = string.match(row, "^(%d+)\t(%d*)\t?(.*)$")
		if pid and pane ~= "" then
			out[tonumber(pid) :: number] = { pane = pane :: string, start = squash(start or "") }
		end
	end
	return out
end

-- Whether a live process is the one a session record describes: a crashed
-- claude leaves its record behind, and its pid can come back as anything.
-- Records or processes without a start time are trusted.
function M.same_process(s: Session, p: Proc): boolean
	if type(s.procStart) ~= "string" or s.procStart == "" or p.start == "" then
		return true
	end
	return squash(s.procStart) == p.start
end

-- The session that owns each pane. A claude started inside another (a nested
-- `claude -p`, a test harness) inherits TERN_PANE too, so interactive sessions
-- beat background ones and, among equals, the one that started first wins.
function M.pick(sessions: { Session }, procs: { [number]: Proc }): { [string]: Session }
	local best: { [string]: Session } = {}
	for _, s in sessions do
		local proc = procs[s.pid]
		local pane = if proc and M.same_process(s, proc) then proc.pane else nil
		if pane then
			local cur = best[pane]
			local function rank(x: Session): number
				return if x.kind == nil or x.kind == "interactive" then 0 else 1
			end
			if
				not cur
				or rank(s) < rank(cur)
				or (rank(s) == rank(cur) and (s.startedAt or math.huge) < (cur.startedAt or math.huge))
			then
				best[pane] = s
			end
		end
	end
	return best
end

local function text_of(content: any): string?
	if type(content) == "string" then
		return if content ~= "" then content else nil
	end
	if type(content) ~= "table" then
		return nil
	end
	local parts: { string } = {}
	for _, block in content do
		if type(block) == "table" and block.type == "text" and type(block.text) == "string" and block.text ~= "" then
			table.insert(parts, block.text)
		end
	end
	return if #parts > 0 then table.concat(parts, "\n") else nil
end

-- Longest last_message published: readers cap the shared file's size, and
-- Chirp sends only ~900 characters on anyway.
M.MAX_MESSAGE = 4000

-- `text` cut to its first and last `max / 2` bytes, on UTF-8 boundaries.
function M.clip(text: string, max: number): string
	if #text <= max then
		return text
	end
	local half = max // 2
	local head_end = half
	while head_end > 0 and bit32.band(string.byte(text, head_end + 1) or 0, 0xC0) == 0x80 do
		head_end -= 1
	end
	local tail_start = #text - half + 1
	while tail_start <= #text and bit32.band(string.byte(text, tail_start) or 0, 0xC0) == 0x80 do
		tail_start += 1
	end
	return string.sub(text, 1, head_end) .. "\n…\n" .. string.sub(text, tail_start)
end

-- The text of the last assistant message in a transcript tail. `decode` is
-- tern.json.decode (injected so tests can pass their own); lines that do not
-- decode (the tail's cut first line, a partial last write) are skipped.
function M.last_message(tail: string, decode: (string) -> any): string?
	local lines: { string } = {}
	for line in string.gmatch(tail, "[^\n]+") do
		table.insert(lines, line)
	end
	for i = #lines, 1, -1 do
		local line = lines[i]
		if string.find(line, '"assistant"', 1, true) then
			local ok, entry = pcall(decode, line)
			if ok and type(entry) == "table" and entry.type == "assistant" and type(entry.message) == "table" then
				local text = text_of(entry.message.content)
				if text then
					return M.clip(text, M.MAX_MESSAGE)
				end
			end
		end
	end
	return nil
end

-- The shared record for one pane; `previous` carries the last message across
-- polls so the transcript is only read when a turn ends.
function M.pane(s: Session, previous: Pane?): Pane
	local status = s.status or "idle"
	return {
		pid = s.pid,
		session = s.sessionId,
		cwd = s.cwd,
		status = status,
		state = M.state(status),
		waiting_for = s.waitingFor,
		since = s.statusUpdatedAt,
		last_message = if previous and previous.session == s.sessionId then previous.last_message else nil,
	}
end

-- Whether a pane needs its transcript read: its turn just ended (state left
-- working) or nothing has been read for it yet while it is not working.
function M.wants_transcript(now: Pane, before: Pane?): boolean
	if now.state == "working" then
		return false
	end
	if not before or before.session ~= now.session then
		return true
	end
	return before.state ~= now.state or before.since ~= now.since
end

return M
