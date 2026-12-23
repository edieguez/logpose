--- UI helpers shared by commands.
local M = {}

--- An error that offers a way out: `actions` are { label, fn(retry) } choices shown with it
--- (`retry` runs again what failed). Raised with `M.fail`, shown by `M.handle`.
local Failure = {}
Failure.__index = Failure
Failure.__tostring = function(e)
  return e.msg
end

--- A failure (not raised): `msg`, and what can be done about it.
---@param msg string
---@param actions? { [1]: string, [2]: fun(retry: fun()) }[]
---@return table
function M.failure(msg, actions)
  return setmetatable({ msg = msg, actions = actions or {} }, Failure)
end

--- Raise a failure that offers `actions` (see `M.failure`).
---@param msg string
---@param actions { [1]: string, [2]: fun(retry: fun()) }[]
function M.fail(msg, actions)
  error(M.failure(msg, actions), 0)
end

--- Save the buffers showing `paths`.
---@param paths string[]
local function save(paths)
  local fs = require("logpose.util.fs")
  for _, path in ipairs(paths) do
    local buf = fs.find_buf(path)
    if buf and vim.bo[buf].modified then
      vim.api.nvim_buf_call(buf, function()
        vim.cmd("silent write")
      end)
    end
  end
end

--- A failure for files with unsaved changes: it offers to save them and go on.
---@param paths string[]
---@param msg string
---@return table
function M.unsaved(paths, msg)
  return M.failure(msg, {
    {
      "Save and continue",
      function(retry)
        save(paths)
        retry()
      end,
    },
  })
end

--- Show an error: a failure with actions asks which to take (or Cancel); anything else is a
--- notification. `retry` runs again what failed.
---@param err any
---@param retry? fun()
function M.handle(err, retry)
  if getmetatable(err) == Failure and #err.actions > 0 and retry then
    local labels = vim.tbl_map(function(a)
      return a[1]
    end, err.actions)
    table.insert(labels, "Cancel")
    vim.ui.select(labels, { prompt = (err.msg:gsub("^logpose:%s*", "")) }, function(choice)
      for _, a in ipairs(err.actions) do
        if a[1] == choice then
          local ok, e = pcall(a[2], retry)
          if not ok then
            M.handle(e, retry)
          end
          return
        end
      end
    end)
    return
  end
  M.notify(M.message(err), vim.log.levels.ERROR)
end

---@param err any
---@return string
function M.message(err)
  if getmetatable(err) == Failure then
    err = err.msg
  end
  local msg = type(err) == "string" and err or vim.inspect(err)
  if not msg:find("^logpose:") then
    msg = "logpose: " .. msg
  end
  return msg
end

--- Whether a notifier plugin that shows titles (snacks, nvim-notify, noice) is in use.
---@return boolean
function M.titled_notifier()
  return package.loaded["snacks.notifier"] ~= nil or package.loaded["notify"] ~= nil or package.loaded["noice"] ~= nil
end

--- Notify with a "logpose" title. With a notifier that shows titles the "logpose: " prefix is
--- dropped (the title says it); with plain messages it's kept, so you know where it came from.
---@param msg string
---@param level? integer vim.log.levels
function M.notify(msg, level)
  msg = tostring(msg)
  if M.titled_notifier() then
    msg = msg:gsub("^logpose:%s*", "")
    msg = msg:sub(1, 1):upper() .. msg:sub(2)
  end
  vim.notify(msg, level or vim.log.levels.INFO, { title = "logpose" })
end

--- Wrap a callback (e.g. for vim.ui.input/select) so errors become notifications.
---@param fn function
---@return function
function M.safely(fn)
  local function run(...)
    local args = vim.F.pack_len(...)
    local ok, err = pcall(fn, ...)
    if not ok then
      M.handle(err, function()
        run(unpack(args, 1, args.n))
      end)
    end
  end
  return run
end

--- Is `win` a window a screen shouldn't replace: a float, a window fixed to its buffer
--- ('winfixbuf'), or a plugin's side window (a snacks.nvim explorer, terminal or dashboard)?
---@param win integer
---@return boolean
local function special(win)
  if vim.api.nvim_win_get_config(win).relative ~= "" then
    return true
  end
  if vim.fn.exists("+winfixbuf") == 1 and vim.wo[win].winfixbuf then
    return true
  end
  return vim.w[win].snacks_win ~= nil
end

--- A new scratch buffer named `name` for a screen (the board, a list…); an old one by that
--- name is deleted first.
---@param name string
---@param filetype string
---@param bufhidden? string default "wipe"
---@return integer buf
function M.screen_buf(name, filetype, bufhidden)
  local existing = vim.fn.bufnr(name)
  if existing > 0 then
    pcall(vim.api.nvim_buf_delete, existing, { force = true })
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, name)
  vim.bo[buf].bufhidden = bufhidden or "wipe"
  vim.bo[buf].filetype = filetype
  return buf
end

--- `map(lhs, fn, desc)`: a normal-mode key in `buf`, errors in `fn` shown as notifications.
---@param buf integer
---@return fun(lhs: string, fn: function, desc?: string)
function M.mapper(buf)
  return function(lhs, fn, desc)
    vim.keymap.set("n", lhs, M.safely(fn), { buffer = buf, nowait = true, silent = true, desc = desc })
  end
end

--- `lines` in a scratch buffer, in a split at the bottom; `q` closes it. Returns its window.
---@param lines string[]
---@param opts { name?: string, height?: integer, filetype?: string, locked?: boolean }
---@return integer win
function M.scratch(lines, opts)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = not opts.locked
  vim.bo[buf].bufhidden = "wipe"
  if opts.filetype then
    vim.bo[buf].filetype = opts.filetype
  end
  if opts.name then
    pcall(vim.api.nvim_buf_set_name, buf, opts.name)
  end
  vim.cmd(opts.height and ("botright %dsplit"):format(opts.height) or "botright split")
  local win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(win, buf)
  require("logpose.util.screen").window(buf, win)
  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = buf, nowait = true, silent = true })
  return win
end

--- Show `buf` (a logpose screen) in the current window, or in a regular one when the current
--- window is a float or a plugin's side window. The buffer can't be wiped while it is being shown
--- (a plugin moving it to another window hides it for a moment). Returns the window it's in.
---@param buf integer
---@return integer win
function M.show(buf)
  local cur = vim.api.nvim_get_current_win()
  if special(cur) then
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if not special(win) then
        vim.api.nvim_set_current_win(win)
        break
      end
    end
  end
  local hidden = vim.bo[buf].bufhidden
  vim.bo[buf].bufhidden = "hide"
  vim.api.nvim_win_set_buf(0, buf)
  if vim.api.nvim_buf_is_valid(buf) then
    vim.bo[buf].bufhidden = hidden
  end
  -- moved to another window by a plugin: go there
  local win = vim.fn.bufwinid(buf)
  if win ~= -1 and win ~= vim.api.nvim_get_current_win() then
    vim.api.nvim_set_current_win(win)
  end
  return vim.api.nvim_get_current_win()
end

return M
