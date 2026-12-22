--- Undo and redo for changes to many files (renames, merges, archives, relinks): `:Logpose
--- undo[!]` / `:Logpose redo[!]`. Each change is recorded as it's written, as a step: a file's
--- content before and after, or a move. Only for this session (nothing is saved), and a file
--- changed since is left as it is (and named), never overwritten.
local fs = require("logpose.util.fs")
local ui = require("logpose.util.ui")

local M = {}

--- How many changes are kept to undo.
M.MAX = 20

---@class logpose.UndoStep
---@field write? string    the file written
---@field before? string   its content before (nil: it didn't exist)
---@field after? string    its content after
---@field from? string     a move
---@field to? string

---@class logpose.UndoOp
---@field label string
---@field steps logpose.UndoStep[]

---@type logpose.UndoOp[]
M.undo_stack = {}
---@type logpose.UndoOp[]
M.redo_stack = {}

---@type logpose.UndoOp?
local current

---@param op logpose.UndoOp
local function push(op)
  if #op.steps == 0 then
    return
  end
  table.insert(M.undo_stack, op)
  if #M.undo_stack > M.MAX then
    table.remove(M.undo_stack, 1)
  end
  M.redo_stack = {}
end

---@param step logpose.UndoStep
local function record(step)
  if current then
    table.insert(current.steps, step)
  else
    push({ label = "Change", steps = { step } })
  end
end

--- Run `fn`, recording every file it writes or moves (through `write` and `move`) as one change
--- to undo, called `label`. Nested calls belong to the outermost one.
---@param label string
---@param fn fun(): ...
---@return ...
function M.batch(label, fn)
  if current then
    return fn()
  end
  current = { label = label, steps = {} }
  local op = current
  local res = vim.F.pack_len(pcall(fn))
  current = nil
  push(op) -- what was written before a failure can be undone too
  if not res[1] then
    error(res[2], 0)
  end
  return unpack(res, 2, res.n)
end

--- `fs.write_file`, recorded.
---@param path string
---@param content string
---@param opts? table
---@return boolean ok, string? err
function M.write(path, content, opts)
  local before = fs.exists(path) and fs.read_file(path) or nil
  local ok, err = fs.write_file(path, content, opts)
  if ok then
    record({ write = path, before = before, after = fs.read_file(path) })
  end
  return ok, err
end

--- Run `fn`, which changes the file at `path` some other way (`fs.update_lines`), recorded.
---@param path? string
---@param fn fun()
function M.track(path, fn)
  local before = path and fs.exists(path) and fs.read_file(path) or nil
  fn()
  local after = path and fs.exists(path) and fs.read_file(path) or nil
  if path and after ~= before then
    record({ write = path, before = before, after = after })
  end
end

--- Buffers showing `from` (or a file under it) follow it to `to`, so a later `:w` doesn't
--- bring the old file back.
---@param from string
---@param to string
local function follow(from, to)
  local errmsg = vim.v.errmsg
  for _, b in ipairs(fs.bufs_under(from)) do
    vim.api.nvim_buf_call(b.buf, function()
      vim.cmd("silent! file " .. vim.fn.fnameescape(to .. b.rest))
      vim.cmd("silent! edit!")
    end)
  end
  vim.v.errmsg = errmsg
end

--- Rename a file or folder, recorded. Buffers showing it follow when `opts.follow`.
---@param from string
---@param to string
---@param opts? { follow?: boolean }
---@return boolean? ok, string? err
function M.move(from, to, opts)
  fs.mkdir_p(vim.fs.dirname(to))
  local ok, err = (vim.uv or vim.loop).fs_rename(from, to)
  if ok then
    record({ from = from, to = to })
    if opts and opts.follow then
      follow(from, to)
    end
  end
  return ok, err
end

--- Play `op` back (`dir` "undo") or forward again ("redo"). A step whose file changed since is
--- skipped. Returns the files skipped.
---@param op logpose.UndoOp
---@param dir "undo"|"redo"
---@return string[] skipped
local function play(op, dir)
  local skipped = {}
  local steps = op.steps
  local n = #steps
  for i = 1, n do
    local s = dir == "undo" and steps[n + 1 - i] or steps[i]
    if s.write then
      local want, put = s.after, s.before -- undo: the file is as written, goes back to before
      if dir == "redo" then
        want, put = s.before, s.after
      end
      local now = fs.exists(s.write) and fs.read_file(s.write) or nil
      local buf = fs.find_buf(s.write)
      if now ~= want or (buf and vim.bo[buf].modified) then
        table.insert(skipped, s.write)
      elseif put == nil then
        os.remove(s.write)
      else
        local ok = fs.write_file(s.write, put, { raw = true })
        if not ok then
          table.insert(skipped, s.write)
        end
      end
    else
      local from, to = s.to, s.from -- undo: back where it was
      if dir == "redo" then
        from, to = s.from, s.to
      end
      if fs.exists(from) and not fs.exists(to) then
        fs.mkdir_p(vim.fs.dirname(to))
        if (vim.uv or vim.loop).fs_rename(from, to) then
          follow(from, to)
          if dir == "undo" then
            (vim.uv or vim.loop).fs_rmdir(vim.fs.dirname(from)) -- a folder the move made, now empty
          end
        else
          table.insert(skipped, from)
        end
      else
        table.insert(skipped, from)
      end
    end
  end
  require("logpose.index").clear_cache()
  require("logpose.project").changed()
  return skipped
end

--- What playing `op` back or forward does, one line per step.
---@param op logpose.UndoOp
---@param dir "undo"|"redo"
---@param root? string
---@return string[]
function M.describe(op, dir, root)
  local rel = function(path)
    return root and require("logpose.link").relpath(root, path) or path
  end
  local lines = { ("%s %s"):format(dir == "undo" and "Undo" or "Redo", op.label), "" }
  for _, s in ipairs(op.steps) do
    if s.write then
      local what = dir == "undo" and (s.before and "restore" or "delete") or (s.before and "rewrite" or "create")
      table.insert(lines, ("  %s %s"):format(what, rel(s.write)))
    elseif dir == "undo" then
      table.insert(lines, ("  move %s back to %s"):format(rel(s.to), rel(s.from)))
    else
      table.insert(lines, ("  move %s → %s"):format(rel(s.from), rel(s.to)))
    end
  end
  return lines
end

---@param dir "undo"|"redo"
---@param bang boolean
local function run(dir, bang)
  local stack = dir == "undo" and M.undo_stack or M.redo_stack
  local op = stack[#stack]
  if not op then
    ui.notify(("logpose: nothing to %s"):format(dir), vim.log.levels.INFO)
    return
  end
  local root = require("logpose.config").resolve_root()
  local function go()
    table.remove(stack)
    local skipped = play(op, dir)
    table.insert(dir == "undo" and M.redo_stack or M.undo_stack, op)
    ui.notify(
      ("logpose: %s %s · :Logpose %s"):format(
        dir == "undo" and "undid" or "redid",
        op.label,
        dir == "undo" and "redo puts it back" or "undo reverts it"
      ),
      vim.log.levels.INFO
    )
    if #skipped > 0 then
      local names = vim.tbl_map(function(path)
        return root and require("logpose.link").relpath(root, path) or path
      end, skipped)
      ui.notify("logpose: changed since, left as they are: " .. table.concat(names, ", "), vim.log.levels.WARN)
    end
  end
  if bang then
    return go()
  end
  local lines = M.describe(op, dir, root)
  local win = ui.scratch(lines, { height = math.min(#lines, 20) })
  local verb = dir == "undo" and "Undo" or "Redo"
  vim.ui.select(
    { verb, "Cancel" },
    { prompt = ("%s %s?"):format(verb, op.label) },
    ui.safely(function(choice)
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
      if choice == verb then
        go()
      end
    end)
  )
end

---@param opts logpose.CommandOpts
function M.undo_command(opts)
  run("undo", opts.bang)
end

---@param opts logpose.CommandOpts
function M.redo_command(opts)
  run("redo", opts.bang)
end

return M
