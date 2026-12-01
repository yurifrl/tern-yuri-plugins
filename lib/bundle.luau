--!strict
-- What the bundle root should do about each plugin it ships. Pure: the host
-- half gathers the facts from disk and runs the action, test/run.luau checks
-- the decisions.

local M = {}

-- In install order: claude-state first, since tab-status and chirp read it.
-- Each is plugins/<id> in this package; the folder name is the plugin id.
M.BUNDLED = { "claude-state", "claude-cli-restore", "tab-status", "chirp" }

export type Facts = {
	name: string,
	-- A `<id>.path` link: the user runs their own copy; never touched.
	linked: boolean,
	-- The installed copy's plugin.toml text, nil when not installed.
	installed: string?,
	-- The bundled copy's plugin.toml text.
	bundled: string,
	-- The bundled manifest's hash this root already tried to install, if any.
	attempted: string?,
	-- Hash of `bundled`.
	hash: string,
}

export type Status = "linked" | "current" | "missing" | "outdated"

export type Action = { name: string, force: boolean, hash: string }

function M.status(f: Facts): Status
	if f.linked then
		return "linked"
	elseif f.installed == nil then
		return "missing"
	elseif f.installed == f.bundled then
		return "current"
	end
	return "outdated"
end

-- The one install to run now, or nil. One per pass: every install reloads all
-- plugins, and the reload starts the next pass. A manifest already attempted
-- is not retried while it has not landed, so a failing or diverging install
-- cannot loop on reloads; once it lands, `settled` clears the record.
function M.next(facts: { Facts }): Action?
	for _, f in facts do
		local s = M.status(f)
		if (s == "missing" or s == "outdated") and f.attempted ~= f.hash then
			return { name = f.name, force = s == "outdated", hash = f.hash }
		end
	end
	return nil
end

-- Plugins whose attempt record should go: they are current (or linked) now,
-- so if one is later removed or replaced, the root installs it again.
function M.settled(facts: { Facts }): { string }
	local out: { string } = {}
	for _, f in facts do
		local s = M.status(f)
		if f.attempted ~= nil and (s == "current" or s == "linked") then
			table.insert(out, f.name)
		end
	end
	return out
end

-- The install command line for an action.
function M.argv(tern_bin: string, root: string, a: Action): { string }
	local argv = { tern_bin, "plugin", "install", root .. "/plugins/" .. a.name }
	if a.force then
		table.insert(argv, "--force")
	end
	return argv
end

return M
