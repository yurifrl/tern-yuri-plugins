# Yuri Plugins

One [Tern](https://stencil.so/tern) plugin, five features: Claude Code as a
first-class agent in Tern, and the omp statusline. Install it once; switch
each feature on or off in one config file.

```sh
tern plugin install github.com/yurifrl/tern-yuri-plugins
```

| Feature | Runs in | In one line |
| --- | --- | --- |
| [claude-state](#claude-state) | host | Knows what every Claude Code TUI in a pane is doing |
| [claude-restore](#claude-restore) | host + window | Brings Claude sessions back after the session daemon restarts |
| [tab-status](#tab-status) | host + window | Status dots on tabs for Claude Code, omp and pi |
| [chirp](#chirp) | window | A short beep when an agent finishes or needs you |
| [statusline](#statusline) | host + window | The omp statusline as Tern widgets, plus a detail card |

All settings live in [`~/.config/tern-yuri-plugins/config.yaml`](#configuration).

## claude-state

Tern knows its own agent blocks (omp, `tern acp`), but a Claude Code TUI
(`claude`, `c`) is just a program in a shell pane. claude-state fills that
gap: Claude Code keeps `~/.claude/sessions/<pid>.json` current with a
`status` (`busy`, `shell`, `waiting`, `idle`), and every process started in a
Tern pane inherits `TERN_PANE`. Once a second claude-state joins the two
(`claude-panes.sh` reads each pid's `TERN_PANE` and start time; nothing else
leaves the script), and when a turn ends it reads Claude's last message from
the transcript. The result, one record per pane, is what tab-status and chirp
read. With it off, they fall back to what Tern itself knows.

It runs once per session daemon, however many windows are open. A reused pid
can't masquerade as a Claude: the process's start time must match the
session's.

## claude-restore

**After a daemon restart** (a crash, an update, a reboot), Tern starts every
pane's shell again. A Claude Code SessionStart/SessionEnd hook writes one
record per pane, `<records>/<TERN_PANE>.json` with `session_id`,
`transcript_path`, `cwd`, `flags` and `args` (cly's `cly claude-tern-pane`
does). When the daemon starts that pane's shell again, claude-restore has fish
type the `resume` command at its first prompt (`c --resume <session>`), or
`replay` when the session never wrote a transcript. It's typed rather than run
so Tern sees the command and names the tab. fish only.

**ACP chats** (`c --acp`, which runs `tern acp claude`) Tern reopens itself,
but as plain `tern acp claude`, without the wrapper. claude-restore swaps the
wrapper back in (keeping `--yolo`), so cly sets up its proxy and session name
again. It only does so when Tern's command is exactly `tern acp claude`.

Every decision (resumed, no record, not fish, …) is kept: **Claude Restore:
Show last restores** lists the latest. It also gives Claude panes the
Anthropic icon on tabs and cards.

## tab-status

A dot at the right of each tab, in the tab bar and the sidebar:

| Dot | Means |
| --- | --- |
| Blue | An agent in the tab is working |
| Yellow | An agent waits for you (a permission prompt or a question) |
| Green | A turn finished while you were elsewhere; goes when you focus the tab |
| Red | An unseen failure |

It covers omp, pi and Claude Code. For Claude panes blue and yellow come from
claude-state, and green is Tern's own unseen-turn alert. Which panes count as
Claude is the `claude` config section.

Commands: **New OMP Tab**, **New Pi Tab**, **Tab Status: Pause** / **Resume**,
**Tab Status: Disable / Enable Sweep Effects** (Tern's running-tab shimmer).

Forked from [yoyooyooo/tern-tab-status](https://github.com/yoyooyooo/tern-tab-status)
(MIT, `features/tab-status/LICENSE`).

## chirp

When an agent finishes a turn or stops to wait for you, chirp plays one short,
soft beep whose shape says how the turn went: a question rises, a win arcs up,
trouble droops. It hears Tern's agent blocks and, through claude-state, Claude
Code TUIs. Turns under 12 s in the pane you're watching stay quiet, and each
turn is spoken once however many windows are open.

[Jev](https://typesafe.ai) reads the end of the agent's message and picks
mood, voice, pitch, pace and energy; set `TYPESAFE_API_KEY`, or on macOS
`security add-generic-password -s typesafe-api-key -a default -w`. Without a
key a local reading is used. Each spoken turn sends up to ~900 characters of
the message to TypeSafe.

Commands: **Chirp: Mute or unmute the voice**, **Say the focused agent's last
turn**, **Replay the last chirp**, **What did that chirp mean?**, **Louder**,
**Softer** (20% volume by default). `features/chirp/samples/` has examples.

Forked from [Noctivoro/tern-chirp](https://github.com/Noctivoro/tern-chirp)
(MIT, `features/chirp/LICENSE`).

## statusline

The omp statusline as Tern widgets. Place them from the palette: **Edit
widgets…**, then add `tern-yuri-plugins/<id>` (named `SL <Label>`). A widget
hides when it doesn't apply to the focused pane.

| Widget | Shows | Applies on |
| --- | --- | --- |
| `provider` | The provider behind the model (`aihub`, `zai`, `claude`) | agent panes, Claude TUIs |
| `usage` | Per-provider usage: `ZAI 5H ━━●─── 50% left` | omp panes |
| `context` | Context used: `󰆧 23%` | omp panes |
| `budget` | AIHub daily spend: `󰆼 $12/$200` (needs `AIHUB_API_KEY`) | provider `aihub` |
| `cost` | Session cost and per-message average | omp panes |
| `aws` | The AWS profile of a login fish | every pane |
| `kube` | The kubectl context: `⎈ talos-default` | every pane |

Clicking a widget, **Statusline: Show / Hide Card** or `ctrl+alt+s` floats a
detail card over the pane: provider tabs, usage meters with reset times,
context, budget, cost, kube and aws, a refresh button and a button that opens
`config.yaml`.

The usage, context and cost data come from a small omp extension that writes
`~/.omp/cache/statusline/<cwd>.json` after each turn; link it with
`omp plugin link <this repo>/features/statusline/omp`.

From [yurifrl/tern-statusline](https://github.com/yurifrl/tern-statusline)
(MIT, `features/statusline/LICENSE`).

## Configuration

`~/.config/tern-yuri-plugins/config.yaml` (`TERN_YURI_PLUGINS_CONFIG`
overrides the path). Every key is optional:

```yaml
features:                      # each on unless false; run "Yuri Plugins: Reload" after changing
  claude-state: true
  claude-restore: true
  tab-status: true
  chirp: true
  statusline: true

claude:                        # which panes run Claude Code
  programs: [c, claude, headroom]       # pane program names          (default: [claude])
  command_prefixes: [c, claude]         # first word of a shell command (default: [claude])

claude-restore:
  records: ~/.local/state/cly/tern-claude   # where the hook writes <pane>.json (default: none = off)
  resume: "c {flags} --resume {session}"    # default: claude {flags} --resume {session}
  replay: "c {flags} {args}"                # default: claude {flags} {args}
  default_flags: []                         # when a record has no flags
  drop_flags: [--cli]                       # recorded flags never typed back

statusline:
  segments:
    usage: { warnAt: 25, badAt: 10, barGlyphs: 8 }
    kube: { strip: ["^arn:aws:eks:[^:]+:[0-9]+:cluster/"], refreshMs: 10000 }
    cost: { enabled: false }
```

- `claude`, `claude-restore` and `statusline` are read while running, so edits
  apply within seconds. `features` and the Claude icon list are read at load:
  run **Yuri Plugins: Reload**.
- Every statusline segment takes `enabled`, `inapplicable` (`hide` or
  `compact`), `compact` and `compactIcon`; `usage`/`context`/`budget` take
  `warnAt`/`badAt`; `kube` and `aws` take `refreshMs` and `timeoutMs`; `kube`
  takes `strip` (regexes cut from the context name). `statusSegments: true`
  brings back the old single status-bar formatter.
- A wrong type or unknown key is logged once and keeps its default; a file
  that doesn't parse is logged with its line, and defaults apply. The plugin
  never fails on a bad config.
- The YAML reader (`lib/yaml.luau`) takes a subset: maps, block and flow
  lists, flow maps, quoted and plain scalars, comments. No anchors, tags or
  multi-line strings.

## Commands

| Command | Does |
| --- | --- |
| Yuri Plugins: Show features | Which features run now, and whether that matches config.yaml |
| Yuri Plugins: Reload | Reloads the plugin, applying `features` |
| Claude Restore: Show last restores | The restore hook's latest decisions |
| Tab Status: … / New OMP Tab / New Pi Tab | See [tab-status](#tab-status) |
| Chirp: … | See [chirp](#chirp) |
| Statusline: Show / Hide Card | See [statusline](#statusline) |

## Layout

```
plugin.toml  host.luau  window.luau   entry points: start the enabled features
lib/
  boot.luau        reads config.yaml, builds ctx, starts features
  features.luau    the loader: each feature gets a scoped Tern API
  config.luau      config.yaml reader
  yaml.luau        YAML subset parser
  claude.luau      the Claude snapshot claude-state publishes
features/<name>/   host.luau / window.luau: each returns function(tern, ctx)
test/              one file per part; test/run.luau runs them all
```

A feature's `tern` is scoped by `lib/features.luau`: its kv keys, command ids,
CSS sheets and block ids carry the feature's name (so commands are
`plugin.tern-yuri-plugins.<feature>-<id>`), its event handlers share one
dispatcher per event, and `tern.plugin.dir` is its folder. `ctx.config` reads
config.yaml; `ctx.shared` is how features hand data to each other, one JSON
file per key under the plugin's data folder.

## Develop

```sh
mise install      # luau
mise run test     # luau-analyze + every check in test/
mise run types    # tern.d.luau, Tern's API types, for luau-lsp
```

`tern plugin link .` runs the working copy in place while developing.
