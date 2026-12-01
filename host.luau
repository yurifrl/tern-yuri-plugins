--!strict
-- Bundle root, host half: installs the plugins this package ships.
--
-- `tern plugin install` copies one package and Tern's loader reads only the
-- plugins folder's direct children, so the copies inside this package stay
-- inert until installed. On every load this asks the CLI where the plugins
-- folder is and installs at most one bundled plugin that is missing, or whose
-- installed plugin.toml differs from the bundled one (with --force, so it also
-- replaces an upstream copy with the same id). That install reloads every
-- plugin and the reload starts the next pass. Linked plugins (`<id>.path`) are
-- never touched. The host half runs once per session daemon, so windows don't
-- race each other's installs.

local bundle = require("./lib/bundle")

local MANIFEST_BYTES = 65536

local function tern_bin(): string
	local override = tern.getenv("TERN_EXE")
	if override and override ~= "" then
		return override
	end
	local path = (tern.getenv("HOME") or "") .. "/.local/bin/tern"
	return if tern.fs.exists(path) then path else "tern"
end

local function read(path: string): string?
	if not tern.fs.exists(path) then
		return nil
	end
	local ok, text = pcall(tern.fs.read, path, MANIFEST_BYTES)
	return if ok then text else nil
end

local function facts(plugins_dir: string): { bundle.Facts }
	local attempted = tern.kv.get("attempted")
	attempted = if type(attempted) == "table" then attempted else {}
	local out: { bundle.Facts } = {}
	for _, name in bundle.BUNDLED do
		local bundled = read(tern.plugin.dir .. "/plugins/" .. name .. "/plugin.toml") or ""
		table.insert(out, {
			name = name,
			linked = tern.fs.exists(plugins_dir .. "/" .. name .. ".path"),
			installed = read(plugins_dir .. "/" .. name .. "/plugin.toml"),
			bundled = bundled,
			attempted = attempted[name],
			hash = tern.sha256(bundled),
		})
	end
	return out
end

local function check()
	tern.process.run({ tern_bin(), "plugin", "dir" }, { timeout_ms = 10000 }, function(result)
		if result.status ~= 0 then
			tern.log.error("tern-yuri-plugins: tern plugin dir failed", result.status, result.stderr)
			return
		end
		local plugins_dir = (string.gsub(result.stdout, "%s+$", ""))
		local found = facts(plugins_dir)
		local settled = bundle.settled(found)
		if #settled > 0 then
			local attempted = tern.kv.get("attempted")
			attempted = if type(attempted) == "table" then attempted else {}
			for _, name in settled do
				attempted[name] = nil
			end
			tern.kv.set("attempted", attempted)
		end
		local action = bundle.next(found)
		if not action then
			tern.log.debug("tern-yuri-plugins: bundled plugins current")
			return
		end
		-- Record the attempt first: the install's reload replaces this VM.
		local attempted = tern.kv.get("attempted")
		attempted = if type(attempted) == "table" then attempted else {}
		attempted[action.name] = action.hash
		tern.kv.set("attempted", attempted)
		local argv = bundle.argv(tern_bin(), tern.plugin.dir, action)
		tern.log.info("tern-yuri-plugins: installing", action.name, if action.force then "(replacing)" else "")
		tern.process.run(argv, { timeout_ms = 60000 }, function(res)
			if res.status == 0 then
				tern.log.info("tern-yuri-plugins: installed", action.name, res.stdout)
			else
				tern.log.error("tern-yuri-plugins: installing", action.name, "failed", res.status, res.stderr)
			end
		end)
	end)
end

-- On load, not on an event: the reload each install causes must run the next pass.
check()
