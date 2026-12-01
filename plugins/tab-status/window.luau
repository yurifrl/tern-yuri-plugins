local POLL_MS = 750
local pending = nil
local previous_css = nil
local pi_working = {}
local inspecting = false
local shells = {sh = true, bash = true, zsh = true, fish = true, dash = true, ksh = true, csh = true, tcsh = true}
local config = require("./lib/config")
-- Which panes run Claude Code: `claude` in ~/.config/tern-yuri-plugins/config.yaml
-- (program names and command-line first words), read on every refresh and parsed
-- only when the file changes.
local settings = config.reader({
    getenv = tern.getenv,
    exists = tern.fs.exists,
    read = tern.fs.read,
    warn = function(msg) tern.log.warn(msg) end,
})
local function claude_names()
    local cfg = settings.section("claude", config.CLAUDE)
    local programs, prefixes = {}, {}
    for _, name in ipairs(cfg.programs) do programs[name] = true end
    for _, word in ipairs(cfg.command_prefixes) do prefixes[word] = true end
    return programs, prefixes
end
local function optional(value)
    return if value == tern.json.null then nil else value
end
-- Claude Code TUIs, as the claude-state plugin publishes them (plugins/claude-state/CONTRACT.md).
-- Absent, stale or unreadable: nil, and Claude panes fall back to Tern's own status.
local CLAUDE_FILE = (tern.getenv("HOME") or "") .. "/.local/state/tern-yuri-plugins/claude-panes.json"
local CLAUDE_STALE_MS = 15000
local claude_snapshot = nil
local claude_states = {}
local function claude_panes()
    local ok, value = pcall(function()
        if not tern.fs.exists(CLAUDE_FILE) then return false end
        return tern.json.decode(tern.fs.read(CLAUDE_FILE, 1048576))
    end)
    if ok then claude_snapshot = if type(value) == "table" then value else nil end
    local snap = claude_snapshot
    if not snap or type(snap.updated) ~= "number" or os.time() * 1000 - snap.updated > CLAUDE_STALE_MS then return nil end
    return if type(snap.panes) == "table" then snap.panes else nil
end
local function supported(cx, pane, exact, claude)
    if claude and claude[exact] then return "claude" end
    local program = optional(pane.program)
    local name = program and string.match(program, "([^/\\]+)$")
    if name == "omp" or name == "pi" then return name end
    local programs, prefixes = claude_names()
    if programs[name] then return "claude" end
    local running = optional(pane.running)
    local line = running and optional(running.line)
    if type(line) == "string" and prefixes[string.match(line, "^(%S+)") or ""] then
        return "claude"
    end
    if not shells[name] then return false end
    local tree = optional(cx.session:surface(exact, {nodes = 1, depth = 1, max_chars = 128}))
    local surface = tree and optional(tree.surface)
    return if surface ~= nil and surface.role == "omp.session" then "omp" else nil
end
local BASE = [[
:is(#sidebar,#tabbar) .tn-dk {position:static;display:flex;align-items:center;gap:2px;width:auto;height:16px;z-index:1;}
/* Keep wrappers unanimated to prevent split stacking from trapping status beneath manual color; ::before owns the icon sweep. */
:is(#sidebar,#tabbar) .tn-dk-c {position:static;display:grid;width:13px;height:13px;transform:none;filter:none;animation:none;z-index:auto;}
:is(#sidebar,#tabbar) .tn-dk-c .tn-dk-g {position:static;width:100%;height:100%;}
#sidebar .nav-row {padding-right:24px;}
#tabbar .tt {padding-right:24px;}
:is(#sidebar,#tabbar) .tn-tc {position:absolute;right:10px;top:50%;margin-top:-3.5px;z-index:0;}
#tabbar .tt .fc {display:none;}
:is(#sidebar,#tabbar) .tn-dk-c[data-st]::after {display:none;right:10px;top:50%;bottom:auto;margin-top:-3.5px;width:7px;height:7px;animation:none;opacity:1;}
:is(#sidebar,#tabbar) .tn-dk-c[data-st='working']::after {animation:ternTabStatusWorking 2.4s ease-in-out infinite;}
@keyframes ternTabStatusWorking {0%,100%{background-color:#4c9eff;}50%{background-color:#3065a3;}}
@media (prefers-reduced-motion:reduce) {:is(#sidebar,#tabbar) .tn-dk-c[data-st='working']::after {animation:none;}}
]]
local DISABLE_SWEEP = [[
:is(#sidebar,#tabbar) .tn-dk-c[data-st='working']::before {display:none;animation:none;}
#sidebar .tn-vt .nav-row.working .lbl,#tabbar .tt.working .nm {animation:none;background:none;color:inherit;}
]]
local function restore_legacy_colors(cx)
    for _, tab in ipairs(cx.session:tabs()) do
        local key = "tab:" .. tostring(tab.session) .. ":" .. tostring(tab.id)
        local saved = tern.kv.get(key)
        if saved then
            local original = optional(saved.original)
            if optional(tab.color) == optional(saved.applied) then
                cx.layout:color_tab(tab.id, original)
                for _, current in ipairs(cx.session:tabs()) do
                    if current.id == tab.id and optional(current.color) == original then
                        tern.kv.set(key, nil)
                        break
                    end
                end
            else
                tern.kv.set(key, nil)
            end
        end
    end
end
local function sync(cx, sampled)
    restore_legacy_colors(cx)
    local rules = {}
    local has_pi = false
    local late = {}
    local claude = claude_panes()
    if tern.kv.get("enabled") ~= false then
        table.insert(rules, BASE)
        if tern.kv.get("disable_sweep") == true then table.insert(rules, DISABLE_SWEEP) end
        for _, exact in ipairs(tern.kv.get("native-panes") or {}) do
            local pane = cx.session:pane(exact)
            local program = pane and supported(cx, pane, exact, claude)
            if program then
                if program == "pi" then has_pi = true end
                -- Claude's own status, when claude-state publishes it, beats the pane's busy flag.
                local agent = if program == "claude" and claude then claude[exact] else nil
                local agent_state = if type(agent) == "table" then agent.state else nil
                local read_key = "read:" .. tostring(pane.pane)
                -- Claude TUIs send no agent_finished, so a turn that ends while the pane is
                -- unfocused clears its read mark here, as agent_finished does for agent blocks.
                local before = claude_states[exact]
                claude_states[exact] = agent_state
                if before == "working" and agent_state ~= nil and agent_state ~= "working" and not pane.focused then
                    tern.kv.set(read_key, nil)
                end
                local read = tern.kv.get(read_key)
                if pane.focused and pane.alert and not read then
                    read = true
                    tern.kv.set(read_key, true)
                end
                local selector = ':is(#sidebar,#tabbar) .tn-dk-c[data-pane="' .. exact .. '"]'
                local working = if program == "pi" then pi_working[exact] == true
                    elseif agent_state ~= nil then agent_state == "working"
                    else true
                if working then
                    table.insert(rules, selector .. "[data-st='working']::after{display:block;background:#4c9eff;z-index:1;}")
                end
                table.insert(rules, selector .. "[data-st='waiting']::after{display:block;background:#e3c04b;z-index:3;}")
                if agent_state == "waiting_input" then
                    -- Claude asks through a notification, which Tern shows as any status: paint it
                    -- waiting over the working pulse (an animation beats plain declarations) and the
                    -- green/red rules that come later, hence !important.
                    table.insert(late, selector .. "[data-st]::after{display:block !important;background:#e3c04b !important;animation:none !important;}")
                end
                if not read then
                    table.insert(rules, selector .. "[data-st='done']::after," .. selector .. "[data-st='bell']::after{display:block;background:#4cbb70;z-index:2;}")
                    table.insert(rules, selector .. "[data-st='failed']::after{display:block;background:#ef6b73;z-index:4;}")
                end
            end
        end
    end
    for _, rule in ipairs(late) do table.insert(rules, rule) end
    local css = table.concat(rules, "\n")
    if css ~= previous_css then
        tern.css("status", css)
        previous_css = css
    end
    if has_pi and not sampled and not inspecting then
        inspecting = true
        -- Window busy includes the long-lived shell command; daemon working is agent progress.
        local started = pcall(tern.process.run, {"tern", "inspect", "--json"}, {timeout_ms = 1500}, function(result, current)
            inspecting = false
            pi_working = {}
            if result.status == 0 then
                local ok, value = pcall(tern.json.decode, result.stdout)
                if ok and type(value) == "table" and type(value.panes) == "table" then
                    for _, item in ipairs(value.panes) do
                        if type(item.pane) == "number" and type(item.working) == "boolean" then
                            pi_working[string.format("%.0f", item.pane)] = item.working
                        end
                    end
                end
            end
            if current then sync(current, true) end
        end)
        if not started then
            inspecting = false
            pi_working = {}
            sync(cx, true)
        end
    end
end
local tick
local function schedule(ms)
    if pending then pending:cancel() end
    pending = tern.timer(ms, tick)
end
tick = function(cx)
    pending = nil
    if not cx then return end
    sync(cx)
    schedule(POLL_MS)
end
local function refresh(_, cx)
    sync(cx)
    schedule(POLL_MS)
end
tern.on("agent_finished", function(ev, cx)
    tern.kv.set("read:" .. tostring(ev.pane), if cx.session:focused() == ev.pane then true else nil)
    sync(cx)
    schedule(POLL_MS)
end)
tern.on("focus", function(_, cx)
    local pane = cx.session:focused()
    if pane then tern.kv.set("read:" .. tostring(pane), true) end
    sync(cx)
    schedule(POLL_MS)
end)
tern.on("pane_closed", function(ev, cx)
    tern.kv.set("read:" .. tostring(ev.pane), nil)
    refresh(ev, cx)
end)
tern.on("window_start", function(cx) refresh(nil, cx) end)
for _, event in ipairs({"pane_created", "tab_created", "tab_closed", "command_started", "command_finished", "title", "cwd"}) do
    tern.on(event, refresh)
end
local function new_agent_tab(cx, command)
    local original = cx.settings:get("agent_command")
    local placement = cx.settings:get("agent_placement")
    cx.settings:set_many({agent_command = command, agent_placement = "new_tab"})
    local ok, err = pcall(function() cx.actions:run("new_agent_block") end)
    cx.settings:set_many({agent_command = original, agent_placement = placement})
    if not ok then error(err) end
end
tern.command({id = "new_omp_tab", title = "New OMP Tab", group = "Agents", run = function(cx) new_agent_tab(cx, "omp") end})
tern.command({id = "new_pi_tab", title = "New Pi Tab", group = "Agents", run = function(cx) new_agent_tab(cx, "pi") end})
tern.command({id = "pause", title = "Tern Tab Status: Pause and Restore Tab Colors", run = function(cx)
    tern.kv.set("enabled", false)
    sync(cx)
    schedule(POLL_MS)
end})
tern.command({id = "resume", title = "Tern Tab Status: Resume", run = function(cx)
    tern.kv.set("enabled", true)
    sync(cx)
    schedule(POLL_MS)
end})
tern.command({id = "disable_sweep", title = "Tern Tab Status: Disable Sweep Effects",
    available = function() return tern.kv.get("disable_sweep") ~= true end,
    run = function(cx)
        tern.kv.set("disable_sweep", true)
        sync(cx)
        schedule(POLL_MS)
    end,
})
tern.command({id = "enable_sweep", title = "Tern Tab Status: Enable Sweep Effects",
    available = function() return tern.kv.get("disable_sweep") == true end,
    run = function(cx)
        tern.kv.set("disable_sweep", false)
        sync(cx)
        schedule(POLL_MS)
    end,
})
schedule(0)
