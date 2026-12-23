--- Work-in-progress limits (`board.columns[].limit`): how full a column is, and what happens
--- when a move takes it over its limit. By default the move happens and a warning says so;
--- with `board.over_limit = "ask"`, moves from the board ask first.
local config = require("logpose.config")

local M = {}

--- Set while a move asked about is running: it doesn't warn again.
local quiet = false

--- The limit of the column `key` (nil: none).
---@param key string
---@return integer?
function M.limit(key)
  for _, c in ipairs(config.get().board.columns) do
    if c.key == key then
      return c.limit
    end
  end
  return nil
end

--- Tasks per column, for `project` (its tasks, and those tagged with it) or all of them.
---@param root string
---@param project? string
---@return table<string, integer>
function M.counts(root, project)
  local out = {}
  for _, t in ipairs(require("logpose.taskfile").list(root)) do
    if not project or t.project == project or vim.tbl_contains(t.tags, project) then
      out[t.status] = (out[t.status] or 0) + 1
    end
  end
  return out
end

--- "In progress is over its limit (4/3)".
---@param key string
---@param n integer
---@param limit integer
---@return string
local function over_text(key, n, limit)
  return ("%s is over its limit (%d/%d)"):format(require("logpose.taskfile").label(key), n, limit)
end

--- The columns over their limit, as messages (empty when none).
---@param root string
---@param project? string
---@return string[]
function M.over(root, project)
  local counts = M.counts(root, project)
  local out = {}
  for _, c in ipairs(config.get().board.columns) do
    local n = counts[c.key] or 0
    if c.limit and n > c.limit then
      table.insert(out, over_text(c.key, n, c.limit))
    end
  end
  return out
end

--- After a task moved into `key`: warn when that took the column over its limit.
---@param key string
---@param root? string
function M.after_move(key, root)
  local limit = M.limit(key)
  root = root or config.resolve_root()
  if quiet or not limit or not root then
    return
  end
  local n = M.counts(root, require("logpose.project").resolve(root))[key] or 0
  if n > limit then
    require("logpose.util.ui").notify("logpose: " .. over_text(key, n, limit), vim.log.levels.WARN)
  end
end

--- Before moving cards (`moves`: where each goes, and from where): run `fn` now, or, with
--- `board.over_limit = "ask"` and a column going over its limit, after asking.
---@param root string
---@param project? string  the board's project (its counts)
---@param moves { from?: string, to: string }[]
---@param fn fun()
function M.guard(root, project, moves, fn)
  if config.get().board.over_limit ~= "ask" then
    return fn()
  end
  local adding = {}
  for _, m in ipairs(moves) do
    if m.to ~= m.from then
      adding[m.to] = (adding[m.to] or 0) + 1
    end
  end
  local counts, problems = M.counts(root, project), {}
  for key, n in pairs(adding) do
    local limit = M.limit(key)
    local after = (counts[key] or 0) + n
    if limit and after > limit then
      table.insert(
        problems,
        ("%s would be over its limit (%d/%d)"):format(require("logpose.taskfile").label(key), after, limit)
      )
    end
  end
  if #problems == 0 then
    return fn()
  end
  table.sort(problems)
  vim.ui.select(
    { "Move anyway", "Cancel" },
    { prompt = table.concat(problems, "; ") .. ". Move anyway?" },
    require("logpose.util.ui").safely(function(choice)
      if choice == "Move anyway" then
        quiet = true
        local ok, err = pcall(fn)
        quiet = false
        if not ok then
          error(err, 0)
        end
      end
    end)
  )
end

return M
