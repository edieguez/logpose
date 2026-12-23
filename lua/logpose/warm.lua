--- Build the index in the background once Neovim is up (`index.warm`), so the first command
--- doesn't pay for reading the whole journal: later builds only check each file's date and size.
local M = {}

--- Done once per session.
M.done = false

local function run()
  if M.done or vim.g.logpose_no_warm then
    return
  end
  local config = require("logpose.config")
  if not config.get().index.warm then
    return
  end
  M.done = true
  local root = config.resolve_root()
  if root then
    pcall(require("logpose.index").build, root)
  end
end

--- Called by setup(): a moment after startup (or now, when Neovim is up already).
function M.schedule()
  if M.done or vim.g.logpose_no_warm then
    return
  end
  local delay = require("logpose.config").get().index.warm_delay_ms
  if vim.v.vim_did_enter == 1 then
    vim.defer_fn(run, delay)
  else
    vim.api.nvim_create_autocmd("VimEnter", {
      once = true,
      callback = function()
        vim.defer_fn(run, delay)
      end,
    })
  end
end

return M
