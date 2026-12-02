# Yuri Plugins

One [Tern](https://stencil.so/tern) plugin that makes Claude Code a
first-class agent in Tern. Install it once; switch each feature on or off in
a config file.

```sh
tern plugin install github.com/yurifrl/tern-yuri-plugins
```

## Features

| Feature | Runs in | What it does |
| --- | --- | --- |
| `claude-state` | host | Watches every Claude Code TUI in a Tern pane: working, waiting for you, idle, and its last message. The other features read this. |
| `claude-restore` | host + window | After the session daemon restarts, types the command that resumes each pane's Claude session. Gives Claude panes the Anthropic icon. |
| `tab-status` | host + window | Status dots in the tab bar and sidebar for OMP, pi and Claude Code panes: blue working, yellow waiting for you, green an unseen finished turn, red an unseen failure. |
| `chirp` | window | A short robot beep when an agent finishes a turn or needs you; the sound follows how the turn went. |

`tab-status` is forked from
[yoyooyooo/tern-tab-status](https://github.com/yoyooyooo/tern-tab-status) and
`chirp` from [Noctivoro/tern-chirp](https://github.com/Noctivoro/tern-chirp),
both MIT (their licenses sit in their folders); both gained Claude Code
support here.

### How Claude Code support works

A Claude Code TUI (`claude`, `c --cli`) is a plain program in a shell pane,
not a Tern agent block, so Tern's agent list never has it. But Claude Code
keeps `~/.claude/sessions/<pid>.json` current with a `status` (`busy`,
`shell`, `waiting`, `idle`), and every process started in a Tern pane
inherits `TERN_PANE`. `claude-state` joins the two once a second and, when a
turn ends, reads the last message from the transcript. For a Claude pane, tab-status
shows blue while Claude works and yellow while it waits for you; green is
Tern's own unseen-turn alert, which Tern clears when you focus the tab. chirp
beeps when a turn ends or Claude stops to ask. tab-status and chirp
fall back to Tern's own information when `claude-state` is off.

### claude-restore

A Claude Code SessionStart/SessionEnd hook writes one record per pane,
`<records>/<TERN_PANE>.json` with `session_id`, `transcript_path`, `cwd`,
`flags` and `args` (cly's `cly claude-tern-pane` does). When the daemon starts
that pane's shell again, fish gets the `resume` command typed at its first
prompt, or `replay` when the session has no transcript yet. fish only.

ACP chats (`c --acp`, which runs `tern acp claude`) Tern reopens itself, but
only as plain `tern acp claude`, skipping the wrapper. claude-restore's
`reopen` hook swaps the wrapper back in, keeping `--yolo`: the chat comes back
through `c --acp`, so cly sets up its proxy and session name again. It does
this only when Tern's command is exactly `tern acp claude`; otherwise Tern's
own reopen stands. Every reopen is logged in **Claude Restore: Show last
restores**.

## Configuration

`~/.config/tern-yuri-plugins/config.yaml` (`TERN_YURI_PLUGINS_CONFIG`
overrides the path). Every key is optional; this is everything, with the
defaults in comments:

```yaml
features:                      # on unless set to false; run "Yuri Plugins: Reload" after changing
  claude-state: true
  claude-restore: true
  tab-status: true
  chirp: true

claude:                        # which panes run Claude Code (tab-status, the icons)
  programs: [c, claude, headroom]       # pane program names       (default: [claude])
  command_prefixes: [c, claude]         # first word of a shell's command line (default: [claude])

claude-restore:
  records: ~/.local/state/cly/tern-claude   # where the hook writes <pane>.json (default: none, restore off)
  resume: "c {flags} --resume {session}"    # default: claude {flags} --resume {session}
  replay: "c {flags} {args}"                # default: claude {flags} {args}
  default_flags: []                         # when a record has no flags (default: [])
  drop_flags: [--cli]                       # recorded flags never typed back (default: [])
```

- `claude` and `claude-restore` are read when used, so edits apply at once.
  `features` and the icon list are read at load: run **Yuri Plugins: Reload**.
- A wrong type or unknown key is logged once and keeps its default; a file
  that doesn't parse is logged with its line number and the defaults apply.
  The plugin never fails on a bad config.
- The YAML reader (`lib/yaml.luau`) takes a subset: maps, block and flow
  lists, flow maps, quoted and plain scalars, comments. No anchors, tags or
  multi-line strings.

Chirp asks [Jev](https://typesafe.ai) how each turn feels: set
`TYPESAFE_API_KEY`, or on macOS store the key with
`security add-generic-password -s typesafe-api-key -a default -w`. Without a
key it uses a local reading. Each spoken turn sends up to ~900 characters of
the agent's last message to TypeSafe.

## Commands

| Command | Does |
| --- | --- |
| Yuri Plugins: Show features | Which features are running, and whether that matches config.yaml |
| Yuri Plugins: Reload | Reloads the plugin, applying `features` |
| Claude Restore: Show last restores | What the restore hook decided for the last shells that started |
| New OMP Tab / New Pi Tab | Start that agent in a new tab |
| Tab Status: Pause / Resume | Hide or show the dots |
| Tab Status: Disable / Enable Sweep Effects | Tern's running-tab shimmer |
| Chirp: Mute or unmute, Say the focused agent's last turn, Replay, What did that chirp mean?, Louder, Softer | Chirp's voice |

## Upgrading from the separate plugins

Remove `chirp`, `tern-tab-status`, `claude-cli-restore`, `claude-state` and
the old bundle root (`tern plugin remove <id>`) or every dot and beep happens
twice. Command ids are now `plugin.tern-yuri-plugins.<feature>-<id>` (for
example `…tab-status-pause`), so keybindings to the old ids need updating; the
old plugins' saved settings (chirp volume and mute, tab-status pause and sweep)
are not carried over.

## Layout

```
plugin.toml  host.luau  window.luau    entry points: start the enabled features
lib/
  boot.luau        reads config.yaml, builds ctx, starts features
  features.luau    the loader: each feature gets a scoped Tern API
  config.luau      config.yaml reader (typed merge over defaults)
  yaml.luau        YAML subset parser
  claude.luau      the Claude snapshot claude-state publishes
features/<name>/   host.luau / window.luau return function(tern, ctx)
test/              one file per part; test/run.luau runs them all
```

Each feature half is a module returning `function(tern, ctx)`. The `tern` it
gets is scoped by `lib/features.luau`: its kv keys, command ids and CSS
sheets carry the feature's name, its `tern.on` handlers share one dispatcher
per event with the other features, and `tern.plugin.dir` is its own folder.
`ctx.config` is the config reader and `ctx.shared` is how features talk to
each other: one JSON file per key under the plugin's data folder, kept out of
`kv.json` (claude-state publishes `claude-panes` there; each half records which
features it started, for **Show features**).

## Develop

```sh
mise install      # luau
mise run test     # luau-analyze + every check in test/
mise run types    # tern.d.luau, Tern's API types, for luau-lsp
```

`features/chirp/audition.mjs --play` (node) renders and plays chirp's preset
sounds; `features/chirp/samples/` holds them.

`tern plugin link .` runs the working copy in place while developing.
