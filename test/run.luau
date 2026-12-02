-- Every check in the repo: `luau test/run.luau` from the repo root.
require("./config")
require("./features")
require("./claude-state")
require("./claude-restore")
require("./chirp")
require("./statusline")
local cases = require("./tab-status")
print(string.format("tab-status: %d behavioral scenarios pass", cases))
