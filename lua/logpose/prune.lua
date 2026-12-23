--- Leaving a note drops its template's sections you left empty (`templates.prune_empty`), so a
--- retro without decisions doesn't keep an empty `## Decisions` forever. Only the headings its
--- template has, only when they have nothing under them, and only once something was written:
--- a note nobody has filled in yet keeps every section for later. Daily notes are left alone.
local config = require("logpose.config")
local fs = require("logpose.util.fs")

local M = {}

--- The template a note was made from (nil: none to go by).
---@param path string
---@param root string
---@param lines string[]
---@return string?
function M.template_of(path, root, lines)
  local kind = require("logpose.index").file_type(path, root)
  local fm = require("logpose.index").frontmatter(lines)
  if kind == "meeting" then
    local spec = type(fm.type) == "string" and config.get().meeting_types[fm.type] or nil
    return spec and spec.template or "meeting"
  elseif kind == "doc" then
    local spec = type(fm.type) == "string" and config.get().doc_types[fm.type] or nil
    return spec and spec.template or nil
  elseif kind == "project" or kind == "task" then
    return kind
  end
  return nil
end

--- The `## ` headings of a template.
---@param name string
---@param root string
---@return table<string, boolean>
local function headings(name, root)
  local ok, content = pcall(require("logpose.template").load, name, root)
  local out = {}
  for h in (ok and content or ""):gmatch("\n?##%s+([^\n]-)%s*\n") do
    out[h] = true
  end
  return out
end

--- `lines` without the sections named in `names` that have nothing under them; nil when there's
--- nothing to drop, or nothing was written under any of them (a note not filled in yet).
---@param lines string[]
---@param names table<string, boolean>
---@return string[]?
function M.prune(lines, names)
  local md = require("logpose.markdown")
  local start = 1
  if lines[1] == "---" then
    for i = 2, #lines do
      if lines[i] == "---" then
        start = i + 1
        break
      end
    end
  end
  local code = md.code_rows(lines, start)
  -- the template's sections: where each starts and ends, and whether it has anything in it
  local sections, cur = {}, nil
  for i = start, #lines do
    local level, name = lines[i]:match("^(#+)%s+(.-)%s*$")
    if level and not code[i] and #level <= 2 then
      if cur then
        cur.last = i - 1
      end
      cur = level == "##" and names[name] and { first = i, empty = true } or nil
      if cur then
        table.insert(sections, cur)
      end
    elseif cur and vim.trim(lines[i]) ~= "" then
      cur.empty = false
    end
  end
  if cur then
    cur.last = #lines
  end
  local drop, written = {}, false
  for _, s in ipairs(sections) do
    if s.empty then
      for i = s.first, s.last do
        drop[i] = true
      end
    else
      written = true
    end
  end
  if not written or not next(drop) then
    return nil
  end
  local out = {}
  for i, l in ipairs(lines) do
    if not drop[i] then
      table.insert(out, l)
    end
  end
  return md.tidy(out)
end

--- Drop the empty template sections of the note at `path`, on disk (its buffer is clean).
---@param path string
function M.file(path)
  if not config.get().templates.prune_empty then
    return
  end
  local root = config.resolve_root()
  path = root and fs.in_root(path, root)
  if not path or not fs.exists(path) then
    return
  end
  local buf = fs.find_buf(path)
  if buf and vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
    return -- unsaved changes: not ours to touch
  end
  local lines = fs.read_lines(path) or {}
  local name = M.template_of(path, root, lines)
  if not name then
    return
  end
  local out = M.prune(lines, headings(name, root))
  if out then
    -- bookkeeping: modified: stays
    fs.write_file(path, table.concat(out, "\n") .. "\n", { raw = true })
    require("logpose.index").clear_cache()
  end
end

function M.setup_autocmd()
  local group = vim.api.nvim_create_augroup("logpose.prune", { clear = true })
  vim.api.nvim_create_autocmd({ "BufHidden", "BufUnload" }, {
    group = group,
    pattern = "*.md",
    callback = function(ev)
      local buf = ev.buf
      local path = vim.api.nvim_buf_get_name(buf)
      if path == "" or vim.bo[buf].buftype ~= "" or vim.bo[buf].modified then
        return
      end
      -- after the buffer is gone: writing reloads buffers showing the file
      vim.schedule(function()
        pcall(M.file, path)
      end)
    end,
  })
end

return M
