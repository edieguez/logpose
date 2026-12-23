--- Problems in the journal, each with where it is and what to do: broken links, links to tasks
--- that are gone, task files with an unknown status, frontmatter that doesn't close, dates and
--- repeats that don't read, aliases two people share, columns over their WIP limit.
--- `:checkhealth logpose` lists them; `:Logpose doctor` puts them in the quickfix list.
local config = require("logpose.config")
local fs = require("logpose.util.fs")
local ui = require("logpose.util.ui")

local M = {}

---@class logpose.Finding
---@field check string     what kind of problem ("broken links")
---@field severity "warn"|"info"
---@field file? string
---@field lnum? integer
---@field text string      what's wrong
---@field fix string       what to do

--- The checks, in the order they're listed.
M.CHECKS = {
  "broken links",
  "orphan task links",
  "task files",
  "frontmatter",
  "dates",
  "repeats",
  "people",
  "WIP limits",
}

--- Frontmatter keys holding a day (`created`/`modified` are timestamps, checked elsewhere).
local DATE_KEYS = { "due", "scheduled", "date" }

---@param v string
---@return boolean
local function is_date_value(v)
  local date = require("logpose.util.date")
  local d = v:match("^(%d%d%d%d%-%d%d%-%d%d)$") or v:match("^(%d%d%d%d%-%d%d%-%d%d)[T ]%d%d:%d%d$")
  return d ~= nil and date.is_iso(d)
end

--- Every problem found in the journal at `root`.
---@param root string
---@return logpose.Finding[]
function M.findings(root)
  local index = require("logpose.index")
  local taskfile = require("logpose.taskfile")
  local out = {}
  local function add(check, severity, file, lnum, text, fix)
    table.insert(out, { check = check, severity = severity, file = file, lnum = lnum, text = text, fix = fix })
  end
  local items = index.build(root)

  -- links: to a note that isn't there, or to a task that's gone
  local tasks_dir = config.get().dirs.tasks .. "/"
  for _, l in ipairs(require("logpose.links").all(root, items)) do
    if not l.target then
      if vim.startswith(l.raw, tasks_dir) then
        add(
          "orphan task links",
          "warn",
          l.from,
          l.lnum,
          ("[[%s]]: that task is gone"):format(l.raw),
          "remove the line, or point it at the task's new name"
        )
      else
        add(
          "broken links",
          "info",
          l.from,
          l.lnum,
          ("[[%s]] points nowhere"):format(l.raw),
          "gx on it creates the note; or fix the link"
        )
      end
    end
  end

  -- task files: a status that isn't a column
  for _, t in ipairs(taskfile.list(root, { archived = true })) do
    if not taskfile.column_index(t.status) and not taskfile.is_cancelled(t.status) then
      add(
        "task files",
        "warn",
        t.path,
        1,
        ("status: %s isn't a board column"):format(t.status),
        ":Logpose edit on it picks one; or add the column to board.columns"
      )
    end
  end

  -- every note's frontmatter: closed, its dates and repeat readable
  local fm_mod = require("logpose.frontmatter")
  for _, file in ipairs(index.files(root)) do
    local lines = fs.read_lines(file) or {}
    if lines[1] == "---" and not fm_mod.close(lines) then
      add("frontmatter", "warn", file, 1, "the frontmatter has no closing ---", "add a --- line after its fields")
    elseif lines[1] == "---" then
      local fm = index.frontmatter(lines)
      local function line_of(key)
        for i, l in ipairs(lines) do
          if l:match("^" .. key .. ":") then
            return i
          end
        end
        return 1
      end
      for _, key in ipairs(DATE_KEYS) do
        local v = fm[key]
        if type(v) == "string" and v ~= "" and not is_date_value(v) then
          add(
            "dates",
            "warn",
            file,
            line_of(key),
            ("%s: %s isn't a date"):format(key, v),
            ":Logpose edit on it reads dates in words (fri, next week)"
          )
        end
      end
      local r = fm["repeat"]
      if type(r) == "string" and r ~= "" and not require("logpose.util.when").parse_repeat(r) then
        add(
          "repeats",
          "warn",
          file,
          line_of("repeat"),
          ("repeat: %s isn't a repeat"):format(r),
          ":Logpose edit on it: every monday, every 2 weeks, every 15th…"
        )
      end
    end
  end

  -- people: an alias (or name) two pages share
  local owners = {}
  for _, person in ipairs(require("logpose.people").pages(items)) do
    for slug in pairs(person.slugs) do
      owners[slug] = owners[slug] or {}
      table.insert(owners[slug], person)
    end
  end
  local slugs = vim.tbl_keys(owners)
  table.sort(slugs)
  for _, slug in ipairs(slugs) do
    local who = owners[slug]
    if #who > 1 then
      local names = vim.tbl_map(function(x)
        return x.name
      end, who)
      table.sort(names)
      add(
        "people",
        "warn",
        who[1].page,
        1,
        ("%s means %s"):format(slug, table.concat(names, " and ")),
        "drop the alias from one page, or :Logpose rename-person to merge them"
      )
    end
  end

  -- columns over their WIP limit (every project)
  for _, msg in ipairs(require("logpose.board.wip").over(root, nil)) do
    add("WIP limits", "info", nil, nil, msg, "finish or move some of its tasks")
  end
  return out
end

--- `:checkhealth logpose`: the findings, by check (a few of each).
---@param root string
function M.health(root)
  local h = vim.health
  h.start("logpose: journal problems")
  local found = M.findings(root)
  if #found == 0 then
    h.ok("No problems found")
    return
  end
  local by = {}
  for _, f in ipairs(found) do
    by[f.check] = by[f.check] or {}
    table.insert(by[f.check], f)
  end
  for _, check in ipairs(M.CHECKS) do
    local list = by[check] or {}
    for i, f in ipairs(list) do
      if i > 10 then
        h.info(("%s: …and %d more (:Logpose doctor lists them all)"):format(check, #list - 10))
        break
      end
      local where = f.file and (require("logpose.link").relpath(root, f.file) .. (f.lnum and (":" .. f.lnum) or ""))
      local msg = ("%s: %s%s"):format(check, where and (where .. ": ") or "", f.text)
      if f.severity == "warn" then
        h.warn(msg, { f.fix })
      else
        h.info(msg .. " (" .. f.fix .. ")")
      end
    end
  end
  h.info(":Logpose doctor puts these in the quickfix list, to go through them one by one")
end

---@param _ logpose.CommandOpts
function M.command(_)
  config.with_root(ui.safely(function(root)
    local found = M.findings(root)
    if #found == 0 then
      ui.notify("logpose: no problems found", vim.log.levels.INFO)
      return
    end
    local entries = vim.tbl_map(function(f)
      return {
        filename = f.file,
        lnum = f.lnum or 0,
        type = f.severity == "warn" and "W" or "I",
        text = ("%s: %s → %s"):format(f.check, f.text, f.fix),
      }
    end, found)
    vim.fn.setqflist({}, " ", {
      title = ("logpose doctor: %d finding%s"):format(#found, #found == 1 and "" or "s"),
      items = entries,
    })
    vim.cmd("copen")
  end))
end

return M
