--!strict
-- A small YAML reader for hand-written config files. Tern parses JSON only,
-- so this covers the subset a config needs and rejects the rest loudly:
--
--   maps (`key: value`, nested by indentation), block lists (`- item`, items
--   may be maps), flow lists `[a, "b", 3]` and flow maps `{ k: v }`, scalars
--   (plain, 'single' and "double" quoted, true/false, null/~, numbers),
--   comments (`# …`) and a leading `---`.
--
-- Not supported: anchors/aliases, tags, multi-line strings (`|`, `>`),
-- multiple documents, complex keys. Errors name the line.
--
-- Source of truth: shared/yaml.luau at the repo root; scripts/sync-shared.sh
-- copies it into each plugin's lib/. Edit it there only.

local M = {}

type Line = { n: number, indent: number, text: string }

local function fail(n: number, msg: string): never
	error(string.format("config.yaml line %d: %s", n, msg), 0)
end

-- `text` without a trailing comment; a '#' inside quotes stays.
local function strip_comment(text: string): string
	local quote: string? = nil
	local i = 1
	while i <= #text do
		local c = string.sub(text, i, i)
		if quote then
			if c == "\\" and quote == '"' then
				i += 1
			elseif c == quote then
				quote = nil
			end
		elseif c == '"' or c == "'" then
			quote = c
		elseif c == "#" and (i == 1 or string.match(string.sub(text, i - 1, i - 1), "%s")) then
			return string.sub(text, 1, i - 1)
		end
		i += 1
	end
	return text
end

local function trim(s: string): string
	return (string.match(s, "^%s*(.-)%s*$") :: string)
end

local function lines_of(src: string): { Line }
	local out: { Line } = {}
	local n = 0
	for raw in string.gmatch(src .. "\n", "([^\n]*)\n") do
		n += 1
		raw = string.gsub(raw, "\r$", "")
		if string.find(raw, "^%s*\t") then
			fail(n, "tabs are not allowed for indentation")
		end
		local body = strip_comment(raw)
		if trim(body) ~= "" and not (n == 1 and trim(body) == "---") then
			local spaces = string.match(body, "^( *)") :: string
			table.insert(out, { n = n, indent = #spaces, text = trim(body) })
		end
	end
	return out
end

-- Scalars and flow collections ------------------------------------------------

local parse_flow: (s: string, i: number, n: number) -> (any, number)

local function skip_ws(s: string, i: number): number
	return (string.find(s, "[^%s]", i) or #s + 1) :: number
end

local function quoted(s: string, i: number, n: number): (string, number)
	local q = string.sub(s, i, i)
	local buf: { string } = {}
	local j = i + 1
	while j <= #s do
		local c = string.sub(s, j, j)
		if q == "'" then
			if c == "'" then
				if string.sub(s, j + 1, j + 1) == "'" then
					table.insert(buf, "'")
					j += 2
					continue
				end
				return table.concat(buf), j + 1
			end
			table.insert(buf, c)
		else
			if c == "\\" then
				local e = string.sub(s, j + 1, j + 1)
				local map = { n = "\n", t = "\t", ['"'] = '"', ["\\"] = "\\", ["/"] = "/", r = "\r", ["0"] = "\0" }
				local v = map[e]
				if not v then
					fail(n, "unsupported escape \\" .. e)
				end
				table.insert(buf, v :: string)
				j += 2
				continue
			elseif c == '"' then
				return table.concat(buf), j + 1
			end
			table.insert(buf, c)
		end
		j += 1
	end
	fail(n, "unterminated quoted string")
	return "", j
end

local function plain(s: string): any
	if s == "" or s == "~" or s == "null" or s == "Null" or s == "NULL" then
		return nil
	elseif s == "true" or s == "True" or s == "TRUE" then
		return true
	elseif s == "false" or s == "False" or s == "FALSE" then
		return false
	elseif string.match(s, "^[-+]?%d+$") or string.match(s, "^[-+]?%d*%.%d+$") or string.match(s, "^[-+]?%d+%.%d*$") then
		return tonumber(s)
	end
	return s
end

-- One value inside a flow collection, ending at `,` `]` or `}`.
local function flow_item(s: string, i: number, n: number): (any, number)
	i = skip_ws(s, i)
	local c = string.sub(s, i, i)
	if c == "[" or c == "{" then
		return parse_flow(s, i, n)
	elseif c == '"' or c == "'" then
		return quoted(s, i, n)
	end
	local j = (string.find(s, "[,%]}]", i) or #s + 1) :: number
	return plain(trim(string.sub(s, i, j - 1))), j
end

parse_flow = function(s: string, i: number, n: number): (any, number)
	local open = string.sub(s, i, i)
	local close = if open == "[" then "]" else "}"
	local out: { [any]: any } = {}
	local count = 0
	i = skip_ws(s, i + 1)
	if string.sub(s, i, i) == close then
		return out, i + 1
	end
	while true do
		if open == "[" then
			local v
			v, i = flow_item(s, i, n)
			count += 1
			out[count] = v
		else
			i = skip_ws(s, i)
			local key
			if string.match(string.sub(s, i, i), "[\"']") then
				key, i = quoted(s, i, n)
			else
				local j = string.find(s, ":", i, true)
				if not j then
					fail(n, "expected key: value in flow map")
				end
				key = trim(string.sub(s, i, (j :: number) - 1))
				i = j :: number
			end
			i = skip_ws(s, i)
			if string.sub(s, i, i) ~= ":" then
				fail(n, "expected ':' after flow map key")
			end
			local v
			v, i = flow_item(s, i + 1, n)
			out[key] = v
		end
		i = skip_ws(s, i)
		local c = string.sub(s, i, i)
		if c == "," then
			i += 1
		elseif c == close then
			return out, i + 1
		else
			fail(n, "expected ',' or '" .. close .. "'")
		end
	end
end

local function scalar(text: string, n: number): any
	local c = string.sub(text, 1, 1)
	if c == "[" or c == "{" then
		local v, j = parse_flow(text, 1, n)
		if trim(string.sub(text, j)) ~= "" then
			fail(n, "unexpected text after flow collection")
		end
		return v
	elseif c == '"' or c == "'" then
		local v, j = quoted(text, 1, n)
		if trim(string.sub(text, j)) ~= "" then
			fail(n, "unexpected text after quoted string")
		end
		return v
	elseif c == "&" or c == "*" or c == "!" or c == "|" or c == ">" then
		fail(n, "anchors, aliases, tags and block strings are not supported")
	end
	return plain(text)
end

-- `key: rest` split at the first ': ' (or a trailing ':') outside quotes.
local function split_key(text: string, n: number): (string?, string)
	local c = string.sub(text, 1, 1)
	if c == '"' or c == "'" then
		local key, j = quoted(text, 1, n)
		local after = string.sub(text, j)
		local rest = string.match(after, "^%s*:%s(.*)$") or (if string.match(after, "^%s*:$") then "" else nil)
		if rest == nil then
			return nil, text
		end
		return key, trim(rest :: string)
	end
	if c == "[" or c == "{" then
		return nil, text
	end
	local key, rest = string.match(text, "^([^:]-)%s*:%s+(.*)$")
	if key == nil then
		key = string.match(text, "^([^:]-)%s*:$")
		rest = ""
	end
	if key == nil or key == "" then
		return nil, text
	end
	return key, trim(rest :: string)
end

-- Blocks ------------------------------------------------------------------------

local parse_block: (lines: { Line }, pos: number, indent: number) -> (any, number)

local function is_item(text: string): boolean
	return text == "-" or string.sub(text, 1, 2) == "- "
end

-- The value after `key:` or `-`: inline, or the block on the following lines.
local function value_after(lines: { Line }, pos: number, rest: string, parent: number, n: number, allow_same: boolean): (any, number)
	if rest ~= "" then
		return scalar(rest, n), pos
	end
	local next_line = lines[pos]
	if next_line and (next_line.indent > parent or (allow_same and next_line.indent == parent and is_item(next_line.text))) then
		return parse_block(lines, pos, next_line.indent)
	end
	return nil, pos
end

local function parse_map(lines: { Line }, pos: number, indent: number): ({ [string]: any }, number)
	local out: { [string]: any } = {}
	while pos <= #lines do
		local line = lines[pos]
		if line.indent < indent then
			break
		elseif line.indent > indent then
			fail(line.n, "unexpected indentation")
		elseif is_item(line.text) then
			fail(line.n, "list item where a key was expected")
		end
		local key, rest = split_key(line.text, line.n)
		if not key then
			fail(line.n, "expected 'key: value'")
		end
		if out[key :: string] ~= nil then
			fail(line.n, "duplicate key '" .. (key :: string) .. "'")
		end
		local v
		v, pos = value_after(lines, pos + 1, rest, indent, line.n, true)
		out[key :: string] = v
	end
	return out, pos
end

local function parse_list(lines: { Line }, pos: number, indent: number): ({ any }, number)
	local out: { any } = {}
	while pos <= #lines do
		local line = lines[pos]
		if line.indent < indent or (line.indent == indent and not is_item(line.text)) then
			break
		elseif line.indent > indent then
			fail(line.n, "unexpected indentation")
		end
		local rest = trim(string.sub(line.text, 2))
		local key = if rest ~= "" then split_key(rest, line.n) else nil
		if key then
			-- `- key: value`: a map whose first entry sits on the dash line.
			local inner = indent + 2 + (#line.text - 2 - #string.gsub(string.sub(line.text, 3), "^%s+", ""))
			local copy = table.clone(lines)
			copy[pos] = { n = line.n, indent = inner, text = rest }
			local v
			v, pos = parse_map(copy, pos, inner)
			table.insert(out, v)
		else
			local v
			v, pos = value_after(lines, pos + 1, rest, indent, line.n, false)
			table.insert(out, v)
		end
	end
	return out, pos
end

parse_block = function(lines: { Line }, pos: number, indent: number): (any, number)
	if is_item(lines[pos].text) then
		return parse_list(lines, pos, indent)
	end
	return parse_map(lines, pos, indent)
end

--- Decodes `src`. An empty document is an empty table. Raises with the line
--- number on anything outside the supported subset.
function M.decode(src: string): any
	local lines = lines_of(src)
	if #lines == 0 then
		return {}
	end
	local first = lines[1]
	if #lines == 1 and not is_item(first.text) and split_key(first.text, first.n) == nil then
		return scalar(first.text, first.n)
	end
	local v, pos = parse_block(lines, 1, first.indent)
	if pos <= #lines then
		fail(lines[pos].n, "unexpected indentation")
	end
	return v
end

return M
