--!strict
-- What claude-restore types into a respawned pane: pure, so test/claude-restore.luau
-- checks it without Tern.
--
-- A pane record (written by a Claude Code SessionStart/SessionEnd hook, e.g.
-- `cly claude-tern-pane`) is { session_id, transcript_path, cwd, flags, args }.
-- The config's `resume` / `replay` templates turn it into a command line:
--   {session}  the session id (letters, digits and dashes only)
--   {flags}    the record's flags (`--word` only), else `default_flags`;
--              any in `drop_flags` left out (a flag that is now the default)
--   {args}     the record's original arguments, fish-quoted (replay only)

local M = {}

export type Config = {
	records: string,
	resume: string,
	replay: string,
	default_flags: { string },
	drop_flags: { string },
}

-- No cly-specific behaviour without a config: plain `claude`, and no records
-- folder, which leaves restore off until one is configured.
M.DEFAULTS = {
	records = "",
	resume = "claude {flags} --resume {session}",
	replay = "claude {flags} {args}",
	default_flags = {} :: { string },
	drop_flags = {} :: { string },
}

export type Record = {
	session_id: string,
	transcript_path: string?,
	cwd: string?,
	flags: { any }?,
	args: { any }?,
}

-- fish single quotes: only \ and ' need escaping.
function M.quote(s: string): string
	return "'" .. string.gsub(string.gsub(s, "\\", "\\\\"), "'", "\\'") .. "'"
end

--- A decoded record, or nil when it is not one this plugin trusts.
function M.record(decoded: any): Record?
	if type(decoded) ~= "table" then
		return nil
	end
	if type(decoded.session_id) ~= "string" or not string.match(decoded.session_id, "^[%w%-]+$") then
		return nil
	end
	return decoded :: Record
end

local function fill(template: string, values: { [string]: string }): string
	local line = string.gsub(template, "{(%w+)}", function(name: string): string
		return values[name] or ""
	end)
	return (string.gsub(string.gsub(line, "%s+", " "), "^ ?(.-) ?$", "%1"))
end

--- The command line for a record. `exists` says whether a path exists: a
--- session with no transcript yet (nothing was sent) cannot be resumed, so the
--- original arguments are replayed instead.
function M.command(rec: Record, cfg: Config, exists: (string) -> boolean): string
	local flags: { string } = {}
	local drop: { [string]: boolean } = {}
	for _, f in cfg.drop_flags or {} do
		drop[f] = true
	end
	local source: { any } = if type(rec.flags) == "table" then rec.flags :: { any } else cfg.default_flags
	for _, f in source do
		if type(f) == "string" and string.match(f, "^%-%-[%w%-]+$") and not drop[f] then
			table.insert(flags, f)
		end
	end
	local args: { string } = {}
	if type(rec.args) == "table" then
		for _, a in rec.args :: { any } do
			if type(a) == "string" then
				table.insert(args, M.quote(a))
			end
		end
	end
	local transcript = rec.transcript_path
	local resumable = type(transcript) ~= "string" or transcript == "" or exists(transcript)
	local values = { session = rec.session_id, flags = table.concat(flags, " "), args = table.concat(args, " ") }
	return fill(if resumable then cfg.resume else cfg.replay, values)
end

--- The command an ACP chat started through a wrapper (`c --acp`) reopens
--- with, or nil to leave Tern's. Tern only knows the agent command it would
--- run (`tern acp claude`) and appends the flag and session itself, so the
--- wrapper is swapped in only when it means exactly that command: the shell
--- line starts with one of `prefixes` followed by `--acp`, and Tern's command
--- is `tern acp claude` with nothing after it. `--yolo` on the original line
--- is kept (cly maps it to bypassPermissions).
function M.reopen(ev: any, prefixes: { string }): string?
	if type(ev) ~= "table" or ev.agent ~= "acp" or type(ev.line) ~= "string" or type(ev.command) ~= "string" then
		return nil
	end
	if not string.match(ev.command, "^%s*tern acp claude%s*$") then
		return nil
	end
	local first = string.match(ev.line, "^%s*(%S+)")
	local known = false
	for _, p in prefixes do
		if p == first then
			known = true
		end
	end
	if not known or not string.find(" " .. ev.line .. " ", " --acp ", 1, true) then
		return nil
	end
	local yolo = string.find(" " .. ev.line .. " ", " --yolo ", 1, true) ~= nil
	return (first :: string) .. " --acp" .. (if yolo then " --yolo" else "")
end

--- fish's `-C` init: cd to the record's folder, then type `line` at the first
--- prompt and run it, so Tern sees the command (tab title, program icon).
function M.init(line: string, cwd: string?): string
	local init = if cwd then "cd " .. M.quote(cwd) .. "; " else ""
	return init
		.. "function __tern_claude_restore --on-event fish_prompt; functions -e __tern_claude_restore; "
		.. "commandline -r "
		.. M.quote(line)
		.. "; commandline -f execute; end"
end

return M
