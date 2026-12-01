--!strict
-- Bundle root, window half: palette commands to see and redo the bundle's
-- installs. The installing itself is the host half's (host.luau).

local bundle = require("./lib/bundle")

local function tern_bin(): string
	local override = tern.getenv("TERN_EXE")
	if override and override ~= "" then
		return override
	end
	local path = (tern.getenv("HOME") or "") .. "/.local/bin/tern"
	return if tern.fs.exists(path) then path else "tern"
end

local function manifest(path: string): string?
	if not tern.fs.exists(path) then
		return nil
	end
	local ok, text = pcall(tern.fs.read, path, 65536)
	return if ok then text else nil
end

tern.command({
	id = "status",
	title = "Yuri's Plugins: Bundle status",
	icon = "puzzle",
	run = function(cx: WindowCx)
		tern.process.run({ tern_bin(), "plugin", "dir" }, { timeout_ms = 10000 }, function(result: ProcessResult)
			if result.status ~= 0 then
				cx:toast("error", "Yuri's Plugins: tern plugin dir failed", result.stderr)
				return
			end
			local dir = (string.gsub(result.stdout, "%s+$", ""))
			local lines: { string } = {}
			local pending = 0
			for _, name in bundle.BUNDLED do
				local s = bundle.status({
					name = name,
					linked = tern.fs.exists(dir .. "/" .. name .. ".path"),
					installed = manifest(dir .. "/" .. name .. "/plugin.toml"),
					bundled = manifest(tern.plugin.dir .. "/plugins/" .. name .. "/plugin.toml") or "",
					attempted = nil,
					hash = "",
				})
				if s == "missing" or s == "outdated" then
					pending += 1
				end
				table.insert(lines, name .. ": " .. s)
			end
			cx:toast(if pending == 0 then "success" else "info", if pending == 0 then "Yuri's Plugins: bundle current" else "Yuri's Plugins: " .. pending .. " to install", table.concat(lines, " · "))
		end)
	end,
})

tern.command({
	id = "reinstall",
	title = "Yuri's Plugins: Retry bundled installs",
	icon = "puzzle",
	run = function(cx: WindowCx)
		-- Forget past attempts and reload this plugin: its host half then runs a fresh pass.
		tern.kv.set("attempted", nil)
		tern.process.run({ tern_bin(), "plugin", "reload", "tern-yuri-plugins" }, { timeout_ms = 30000 }, function(result: ProcessResult)
			if result.status ~= 0 then
				cx:toast("error", "Yuri's Plugins: reload failed", result.stderr)
			end
		end)
	end,
})
