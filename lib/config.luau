--!strict
-- The bundle's one config file, shared by every plugin that reads settings:
--
--   ~/.config/tern-yuri-plugins/config.yaml   (TERN_YURI_PLUGINS_CONFIG overrides)
--
-- One top-level section per concern (`features`, `claude`, `claude-restore`).
-- Each read compares the file's text with the last one and parses only on
-- change, so callers may read on every use and edits apply without a reload.

local yaml = require("./yaml")

local M = {}

export type Json = { [string]: any }

-- Defaults of the sections more than one plugin reads. `claude`: which panes
-- run Claude Code, by program name (`c`, `headroom`, … for wrappers) and by
-- the first word of a shell's command line.
M.CLAUDE = {
	programs = { "claude" },
	command_prefixes = { "claude" },
} :: Json

-- Files never read whole beyond this.
local MAX_BYTES = 262144

function M.path(getenv: (string) -> string?): string
	local override = getenv("TERN_YURI_PLUGINS_CONFIG")
	if override and override ~= "" then
		return override
	end
	return (getenv("HOME") or "") .. "/.config/tern-yuri-plugins/config.yaml"
end

--- `path` with a leading `~/` (or a bare `~`) made absolute.
function M.expand(path: string, home: string): string
	if path == "~" then
		return home
	end
	return (string.gsub(path, "^~/", home .. "/", 1))
end

local function same_kind(value: any, default: any): boolean
	if type(default) ~= "table" then
		return type(value) == type(default)
	end
	if type(value) ~= "table" then
		return false
	end
	-- A list default takes a list (strings only when the default's are).
	local first = default[1]
	if first ~= nil then
		for _, item in value do
			if type(item) ~= type(first) then
				return false
			end
		end
	end
	return true
end

--- `defaults` with each key the section sets to a value of the default's kind;
--- a wrong kind is reported in `problems` and the default kept. Keys absent from
--- `defaults` are ignored (and reported), so typos don't pass silently.
function M.merge(defaults: Json, section: any): (Json, { string })
	local out: Json = {}
	local problems: { string } = {}
	for key, default in defaults do
		out[key] = default
	end
	if section == nil then
		return out, problems
	end
	if type(section) ~= "table" then
		table.insert(problems, "section is not a map")
		return out, problems
	end
	for key, value in section do
		local default = defaults[key]
		if default == nil then
			table.insert(problems, "unknown key '" .. tostring(key) .. "'")
		elseif value ~= nil then
			if same_kind(value, default) then
				out[key] = value
			else
				table.insert(problems, "'" .. tostring(key) .. "' should be a " .. (if type(default) == "table" then "list" else type(default)))
			end
		end
	end
	table.sort(problems)
	return out, problems
end

export type Io = {
	getenv: (string) -> string?,
	exists: (string) -> boolean,
	read: (string, number?) -> string,
	warn: (string) -> (),
}

export type Reader = {
	--- The section `name` merged over `defaults`.
	section: (name: string, defaults: Json) -> Json,
	--- The section `name` as written (nil when absent), for a feature that
	--- validates its own nested settings; the same table until the file changes.
	raw: (name: string) -> any,
	--- The config file's path.
	path: () -> string,
}

--- A reader over `io` (the tern APIs in a plugin, fakes in tests). A missing
--- file means defaults; an unreadable or invalid one warns once per change and
--- means defaults too, so a typo never breaks a plugin.
function M.reader(io: Io): Reader
	local last_text: string? = nil
	local last_doc: any = nil
	local warned: { [string]: boolean } = {}

	local function doc(): any
		local path = M.path(io.getenv)
		local ok, result = pcall(function(): string?
			if not io.exists(path) then
				return nil
			end
			-- A capped read refuses symlinks (tern.fs), and a dotfiles-managed
			-- config usually is one: then read it whole.
			local capped, text = pcall(io.read, path, MAX_BYTES)
			if capped then
				return text
			end
			return io.read(path)
		end)
		local text: string? = if ok then result else nil
		if not ok and text ~= last_text then
			io.warn("tern-yuri-plugins: cannot read " .. path .. ": " .. tostring(result))
		end
		if text == last_text then
			return last_doc
		end
		last_text, warned = text, {}
		if text == nil then
			last_doc = nil
			return nil
		end
		local parsed, decoded = pcall(yaml.decode, text :: string)
		if parsed and (decoded == nil or type(decoded) == "table") then
			last_doc = decoded
		else
			last_doc = nil
			io.warn("tern-yuri-plugins: " .. path .. ": " .. (if parsed then "top level is not a map" else tostring(decoded)) .. "; using defaults")
		end
		return last_doc
	end

	return {
		section = function(name: string, defaults: Json): Json
			local d = doc()
			local merged, problems = M.merge(defaults, if type(d) == "table" then d[name] else nil)
			if #problems > 0 and not warned[name] then
				warned[name] = true
				io.warn("tern-yuri-plugins: " .. M.path(io.getenv) .. " [" .. name .. "]: " .. table.concat(problems, "; "))
			end
			return merged
		end,
		raw = function(name: string): any
			local d = doc()
			return if type(d) == "table" then d[name] else nil
		end,
		path = function(): string
			return M.path(io.getenv)
		end,
	}
end

return M
