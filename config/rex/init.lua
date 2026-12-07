-- Rex configuration, shared across machines.
--
-- tmux, Herdr and Ghostty had no bindings with a Rex counterpart, so this file
-- binds no keys and Rex's defaults apply.


-- Machine-specific config lives outside this public repo, in the work_sync
-- Syncthing folder. It loads last, so it can override bindings above. A missing
-- file is skipped; an error in a file that exists is reported.
local local_config = os.getenv("HOME") .. "/work_sync/dev/rex/local.lua"

local f = io.open(local_config, "r")
if f then
  f:close()
  dofile(local_config)
end
