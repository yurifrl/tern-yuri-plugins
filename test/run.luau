-- Checks for lib/bundle.luau: `luau test/run.luau` from the repo root.
local bundle = require("../lib/bundle")

local passed, failed = 0, 0
local function test(name: string, fn: () -> ())
	local ok, err = pcall(fn)
	if ok then
		passed += 1
	else
		failed += 1
		print("FAIL " .. name .. ": " .. tostring(err))
	end
end
local function eq(a: any, b: any, label: string)
	assert(a == b, label .. ": expected " .. tostring(b) .. ", got " .. tostring(a))
end

local function facts(name: string, o: { [string]: any }): bundle.Facts
	return {
		name = name,
		linked = o.linked == true,
		installed = o.installed,
		bundled = o.bundled or "v2",
		attempted = o.attempted,
		hash = o.hash or "h2",
	}
end

test("status", function()
	eq(bundle.status(facts("a", { linked = true, installed = "v1" })), "linked", "linked wins")
	eq(bundle.status(facts("a", {})), "missing", "missing")
	eq(bundle.status(facts("a", { installed = "v2" })), "current", "same manifest")
	eq(bundle.status(facts("a", { installed = "v1" })), "outdated", "other manifest")
end)

test("installs the first missing plugin, plain", function()
	local a = bundle.next({ facts("a", { installed = "v2" }), facts("b", {}), facts("c", {}) })
	assert(a, "an action")
	eq(a.name, "b", "first missing")
	eq(a.force, false, "no force for a fresh install")
end)

test("replaces an outdated copy with --force (an upstream chirp, say)", function()
	local a = bundle.next({ facts("chirp", { installed = "upstream" }) })
	assert(a, "an action")
	eq(a.force, true, "force")
	local argv = bundle.argv("/bin/tern", "/root", a)
	eq(table.concat(argv, " "), "/bin/tern plugin install /root/plugins/chirp --force", "argv")
end)

test("never touches linked plugins", function()
	eq(bundle.next({ facts("claude", { linked = true }) }), nil, "linked and missing copy")
	eq(bundle.next({ facts("claude", { linked = true, installed = "old" }) }), nil, "linked and outdated")
end)

test("does not retry a manifest it already attempted", function()
	eq(bundle.next({ facts("a", { attempted = "h2" }) }), nil, "attempted same hash")
	local a = bundle.next({ facts("a", { attempted = "h1" }) })
	assert(a and a.name == "a", "a newer bundled manifest is tried again")
end)

test("a plugin that landed forgets its attempt, so a later removal reinstalls it", function()
	local list = bundle.settled({
		facts("a", { installed = "v2", attempted = "h2" }),
		facts("b", { attempted = "h2" }),
		facts("c", { linked = true, attempted = "h2" }),
		facts("d", { installed = "v2" }),
	})
	eq(table.concat(list, ","), "a,c", "current and linked are settled; failed and unattempted are not")
	local again = bundle.next({ facts("a", {}) })
	assert(again and again.name == "a", "removed after settling: installed again")
end)

test("nothing to do when all are current", function()
	eq(bundle.next({ facts("a", { installed = "v2" }), facts("b", { linked = true }) }), nil, "idle")
end)

test("bundled list installs claude-state first", function()
	eq(bundle.BUNDLED[1], "claude-state", "producer before readers")
	eq(#bundle.BUNDLED, 4, "four plugins")
end)

print(string.format("%d passed, %d failed", passed, failed))
if failed > 0 then
	error("bundle tests failed")
end
