# Claude State contract

`claude-state` writes one JSON file, and plugins that want to know about
Claude Code TUIs read it:

```
~/.local/state/tern-yuri-plugins/claude-panes.json
```

```jsonc
{
  "version": 1,
  "updated": 1796057385000,          // epoch ms of the last write (heartbeat every 5 s)
  "panes": {
    "14405320310814": {              // Tern pane id, as an exact string
      "pid": 1664,                   // the claude process
      "session": "db8c216b-…",       // Claude Code session id
      "cwd": "/Users/…/tern",
      "status": "busy",              // Claude Code's word: busy | shell | waiting | idle
      "state": "working",            // Tern's agent word: working | waiting_input | idle
      "waiting_for": "permission",   // only while waiting, when Claude Code says
      "since": 1796057385052,        // when status last changed, epoch ms
      "last_message": "Done. …"      // last assistant text, read when a turn ends
    }
  }
}
```

Rules for readers:

- Treat the file as absent when `updated` is more than 15 s old: Tern (or the
  plugin) stopped, and the states are stale.
- A read can land mid-write; on a decode failure keep the previous snapshot.
- `state` uses the same words as `AgentBlock.state`, so a reader can merge
  these panes with `cx.agents:list()`. Prefer the agent block when a pane is in
  both (a `tern acp` or `tclaude` chat).
- Optional fields may be missing; `panes` may be an empty array when no Claude
  runs.
