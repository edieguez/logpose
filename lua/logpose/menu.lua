--- `:Logpose` with no subcommand: every command in a picker, with what it does and your keymap
--- for it. Commands you use most come first (when usage stats are on).
local M = {}

--- Your normal/visual-mode mappings that run each command: `<Plug>(logpose-x)` or `:Logpose x…`.
---@return table<string, string> name -> lhs as typed (e.g. "<Space>jd")
function M.keymaps()
  local out = {}
  for _, mode in ipairs({ "n", "x" }) do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      local rhs = map.rhs or ""
      local name = rhs:match("^<Plug>%(logpose%-([%w%-]+)%)$") or rhs:match("Logpose!?%s+([%w%-]+)")
      if name and not map.lhs:match("^<Plug>") and not out[name] then
        out[name] = vim.fn.keytrans(map.lhs)
      end
    end
  end
  return out
end

--- Uses per command over the last 30 days (empty when usage stats are off).
---@return table<string, integer>
local function usage()
  local ok, counts = pcall(function()
    return require("logpose.telemetry").totals(30)
  end)
  local out = {}
  for key, n in pairs(ok and counts or {}) do
    local name = key:match("^(%S+)")
    out[name] = (out[name] or 0) + n
  end
  return out
end

--- What fits the note you're in, per kind of note: the command (with its arguments) and what it
--- does there. The menu lists these first, as its Here group.
M.HERE = {
  task = {
    { "done", "move this task to Done" },
    { "cancel", "cancel this task: closed, not done" },
    { "edit", "edit this task's fields" },
    { "promote", "a note from this task's write-up" },
  },
  meeting = {
    { "actions", "meeting action items" },
    { "check", "check off the to-do on this line" },
    { "promote", "make the to-do on this line a task" },
    { "edit", "edit this meeting's fields" },
  },
  daily = {
    { "daily refresh", "bring this note's status up to date" },
    { "daily copy", "copy this note's status" },
    { "check", "check off the to-do on this line" },
    { "promote", "make the to-do on this line a task" },
  },
  project = {
    { "hub", "update this page's list of docs, notes and meetings" },
    { "doc", "a new doc for this project" },
    { "projects", "manage projects" },
    { "edit", "edit this project's fields" },
  },
  person = {
    { "people", "everyone you work with" },
    { "edit", "edit this person's fields" },
  },
  topic = {
    { "backlinks", "links into this note" },
    { "links", "links out of this note" },
    { "rename", "rename this note (title, file, links)" },
    { "edit", "edit this note's fields" },
  },
}
M.HERE.doc = M.HERE.topic

--- The Here group for the current buffer: nothing outside a journal note.
---@return { [1]: string, [2]: string }[]
local function here()
  local name = vim.api.nvim_buf_get_name(0)
  if name == "" or vim.bo.buftype ~= "" or not name:match("%.md$") then
    return {}
  end
  local root = require("logpose.config").resolve_root()
  local fs = require("logpose.util.fs")
  local path = root and fs.in_root(name, root)
  if not path then
    return {}
  end
  local commands = require("logpose.commands").subcommands
  return vim.tbl_filter(function(h)
    return commands[h[1]:match("^%S+")] ~= nil
  end, M.HERE[require("logpose.index").file_type(path, root)] or {})
end

--- Menu entries: the Here group (what fits the note you're in), then every other command, most
--- used first, then alphabetical.
---@return { display: string, name: string }[]
function M.entries()
  local commands = require("logpose.commands")
  local keys, used = M.keymaps(), usage()
  local group = here()
  local in_group = {}
  for _, h in ipairs(group) do
    in_group[h[1]] = true
  end
  local names = vim.tbl_filter(function(n)
    return not in_group[n]
  end, commands.names())
  table.sort(names, function(a, b)
    local ua, ub = used[a] or 0, used[b] or 0
    if ua ~= ub then
      return ua > ub
    end
    return a < b
  end)
  local width = 0
  for _, name in ipairs(names) do
    width = math.max(width, #name)
  end
  local out = {}
  for _, h in ipairs(group) do
    local key = keys[h[1]] and ("  " .. keys[h[1]]) or ""
    table.insert(out, { display = ("Here · %s  %s%s"):format(h[1], h[2], key), name = h[1] })
  end
  for _, name in ipairs(names) do
    local desc = (commands.subcommands[name].desc or ""):gsub("^logpose:%s*", "")
    local key = keys[name] and ("  " .. keys[name]) or ""
    table.insert(out, { display = ("%-" .. width .. "s  %s%s"):format(name, desc, key), name = name })
  end
  return out
end

function M.open()
  require("logpose.picker").pick(M.entries(), {
    prompt = "Logpose",
    on_choice = function(choice)
      vim.schedule(function()
        vim.cmd("Logpose " .. choice.name)
      end)
    end,
  })
end

return M
