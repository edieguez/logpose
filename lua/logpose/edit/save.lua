--- Saving the frontmatter editor's changes the way logpose would: a task's status, project,
--- assignee and blocker through `taskfile` (logged, `started`/`done` kept), a meeting moved to
--- another project's folder with the links to it fixed.
local fields = require("logpose.edit.fields")
local fs = require("logpose.util.fs")

local M = {}

--- How many links in the journal point at `path`.
---@param root string
---@param path string
---@return integer
function M.links_to(root, path)
  return #require("logpose.links").backlinks(root, path)
end

--- Move a meeting note to another project's folder: frontmatter, series, links to it (and the
--- `- project:` label of daily-note links).
---@param root string
---@param path string
---@param from? string
---@param to? string
---@return string new_path
function M.move_meeting(root, path, from, to)
  local meeting = require("logpose.notes.meeting")
  local link = require("logpose.link")
  local maintenance = require("logpose.maintenance")
  local dest = fs.join(meeting.dir(root, to), vim.fs.basename(path))
  if dest == path then
    return path
  end
  if fs.exists(dest) then
    error(("logpose: %s already exists"):format(link.relpath(root, dest)), 0)
  end
  local buf = fs.find_buf(path)
  if buf and vim.bo[buf].modified then
    error(require("logpose.util.ui").unsaved({ path }, "logpose: the note has unsaved changes"), 0)
  end
  local pair = maintenance.link_pair(root, path, dest)
  local changes = {}
  -- the note itself: series follows the project
  local lines = fs.read_lines(path) or {}
  for _, e in ipairs(fields.read(lines)) do
    if e.key == "series" and type(e.value) == "string" and e.value ~= "" then
      local rest = (from and e.value:match("^" .. vim.pesc(from) .. "/(.+)$")) or e.value
      local series = to and (to .. "/" .. rest) or rest
      lines = require("logpose.frontmatter").set(lines, { series = series })
    end
  end
  -- its own links: markdown ones are relative to where it is
  local code = require("logpose.markdown").code_rows(lines)
  for i, l in ipairs(lines) do
    if not code[i] then
      lines[i] = maintenance.rewrite_links(l, { pair }, path)
    end
  end
  table.insert(changes, { path = path, content = table.concat(lines, "\n"), count = 1 }) -- lines end in ""
  for _, file in ipairs(require("logpose.index").files(root)) do
    if file ~= path then
      local flines = fs.read_lines(file) or {}
      local n = 0
      for i, l in ipairs(flines) do
        local nl, moved = maintenance.rewrite_links(l, { pair }, file)
        if moved > 0 then
          -- the daily note's "- acme: [[…]]" label
          if from then
            nl = nl:gsub("^(%s*[-*] )" .. vim.pesc(from) .. ": ", "%1" .. (to and (to .. ": ") or ""))
          elseif to then
            nl = nl:gsub("^(%s*[-*] )(%[%[)", "%1" .. to .. ": %2")
          end
          flines[i], n = nl, n + 1
        end
      end
      if n > 0 then
        table.insert(changes, { path = file, content = table.concat(flines, "\n"), count = n })
      end
    end
  end
  table.insert(changes, { path = path, move_to = dest, count = 0 })
  -- the old project's meeting folder, if this was its last note (only removed when empty)
  table.insert(changes, { path = vim.fs.dirname(path), rmdir = true, count = 0 })
  maintenance.apply(changes, "Move " .. vim.fn.fnamemodify(path, ":t:r"))
  if buf then
    -- show the moved note where the old one was
    local errmsg = vim.v.errmsg
    for _, win in ipairs(vim.fn.win_findbuf(buf)) do
      vim.api.nvim_win_call(win, function()
        vim.cmd.edit(vim.fn.fnameescape(dest))
      end)
    end
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    vim.v.errmsg = errmsg -- a filetype plugin's silenced unmapping isn't an error
  end
  return dest
end

--- The day a repeat starts on (its first from today), with its time.
---@param text string
---@return string?
local function repeat_start(text)
  local when = require("logpose.util.when")
  local rule = when.parse_repeat(text)
  return rule and require("logpose.taskfile").when_value(when.first(rule), rule.time) or nil
end

--- Create a task from a new-task form's values. Returns its path.
---@param root string
---@param v table<string, any>  checked values (`context` goes under `## Context`)
---@return string path
function M.create(root, v)
  local taskfile = require("logpose.taskfile")
  local str = require("logpose.util.text").nonempty
  local new_project = str(v.project) and not vim.tbl_contains(require("logpose.project").known(root), v.project)
  local path = taskfile.create(root, {
    title = v.title,
    status = str(v.status),
    project = str(v.project),
    assignee = str(v.assignee),
    stakeholders = type(v.stakeholders) == "table" and v.stakeholders or nil,
    tags = type(v.tags) == "table" and v.tags or {},
    due = str(v.due),
    scheduled = str(v.scheduled) or (str(v["repeat"]) and repeat_start(v["repeat"])),
    ["repeat"] = str(v["repeat"]),
    body = str(v.context) and { v.context } or nil,
  })
  if str(v.blocked) then
    taskfile.set_blocked(path, v.blocked)
  end
  require("logpose.tasks").last = path
  require("logpose.index").clear_cache()
  if new_project then
    require("logpose.project").changed() -- completion and the projects screen learn it
  end
  return path
end

--- Create a note from a new-note form (a meeting or a topic note), without opening it.
--- Returns its path, where the cursor goes, and whether it existed already (then it's untouched).
---@param root string
---@param kind "meeting"|"topic"
---@param r logpose.EditResult
---@param ctx? table  the form's cache (a meeting already built for the preview)
---@param model? logpose.EditModel
---@return string? path, integer[]? cursor, boolean? existed, string? message
function M.create_note(root, kind, r, ctx, model)
  local v = r.values
  if kind == "person" then
    local people = require("logpose.people")
    local path = people.page_path(root, vim.trim(v.name or ""))
    if path and fs.exists(path) then
      return path, nil, true
    end
    local p, cursor = people.create(root, v)
    return p, cursor, false
  end
  if kind == "project" then
    local title = vim.trim(v.title or "")
    local slug = require("logpose.project").normalize(title)
    if not slug then
      error(("logpose: invalid project name %q"):format(title), 0)
    end
    local page = require("logpose.project").pages(root)[slug]
    if page then
      return page.path, nil, true
    end
    local list = function(x)
      return type(x) == "table" and x or nil
    end
    local path, cursor = require("logpose.notes.topic").project_page(root, title, {
      open = false,
      fields = {
        description = type(v.description) == "string" and vim.trim(v.description) or nil,
        stakeholders = list(v.stakeholders),
        paths = list(v.paths),
      },
    })
    require("logpose.project").changed()
    return path, cursor, false
  end
  if model and model.from_task then
    local path, cursor, message = require("logpose.notes.from_task").apply(root, model.from_task, v)
    return path, cursor, false, message
  end
  local str = require("logpose.util.text").nonempty
  local tags = type(v.tags) == "table" and v.tags or {}
  local project = str(v.project)
  local new_project = project and not vim.tbl_contains(require("logpose.project").known(root), project)
  local path, cursor, existed
  if kind == "doc" then
    path, cursor, existed = require("logpose.notes.doc").create(root, {
      type = v.type,
      title = vim.trim(v.title),
      project = project,
      tags = tags,
      status = str(v.status),
      stakeholders = type(v.stakeholders) == "table" and v.stakeholders or nil,
    })
  elseif kind == "meeting" then
    local note = require("logpose.edit.fields").build_meeting({ root = root }, r, ctx)
    if not note then
      return nil
    end
    if fs.exists(note.path) then
      return note.path, nil, true
    end
    require("logpose.notes.meeting").write(root, note, true)
    path, cursor, existed = note.path, note.cursor, false
  else
    path, cursor, existed = require("logpose.notes.topic").note(
      root,
      vim.trim(v.title),
      { project = project or false, tags = tags, open = false }
    )
  end
  require("logpose.index").clear_cache()
  if new_project then
    require("logpose.project").changed()
  end
  return path, cursor, existed
end

--- Write `changed` to one note. Returns its path (a meeting may have moved) and the keys.
---@param root string
---@param path string
---@param kind string
---@param changed table<string, string|string[]|false>
---@param opts? { batch?: boolean }  batch: leave the index/project notifications to the caller
---@return string path, string[] keys
function M.note(root, path, kind, changed, opts)
  local taskfile = require("logpose.taskfile")
  changed = vim.deepcopy(changed)
  local keys = vim.tbl_keys(changed)
  table.sort(keys)
  if #keys == 0 then
    return path, keys
  end
  local special = {}
  if kind == "task" then
    for _, key in ipairs({ "status", "project", "assignee", "blocked", "cancelled" }) do
      if changed[key] ~= nil then
        special[key] = changed[key]
        changed[key] = nil
      end
    end
  end
  local doc_move
  if kind == "doc" and type(changed.project) == "string" and changed.project ~= "" then
    doc_move, changed.project = changed.project, nil -- the move writes it
  end
  local meeting_move
  if kind == "meeting" and changed.project ~= nil then
    local old = require("logpose.index").frontmatter(fields.note_lines(path)).project
    meeting_move = { from = (old ~= "" and old) or nil, to = changed.project or nil }
    if meeting_move.to == "" then
      meeting_move.to = nil
    end
  end
  if next(changed) then
    local ok, err = fs.update_lines(path, function(lines)
      -- a task's keys go in their place when new (`assignee:` after `project:`…)
      return require("logpose.frontmatter").set(lines, changed, { order = kind == "task" and taskfile.KEYS or nil })
    end, { tidy = true })
    if not ok then
      error(err, 0)
    end
  end
  if special.status ~= nil and special.status ~= "" then
    taskfile.set_status(path, special.status)
  end
  if special.project ~= nil then
    taskfile.set_project(path, special.project ~= "" and special.project or nil)
  end
  if special.assignee ~= nil then
    taskfile.set_assignee(path, special.assignee ~= "" and special.assignee or nil)
  end
  if special.blocked ~= nil then
    taskfile.set_blocked(path, (special.blocked ~= "" and special.blocked) or nil)
  end
  if special.cancelled ~= nil then
    -- the reason: cancels the task if it isn't already; empty means no reason
    taskfile.set_cancelled(path, special.cancelled ~= "" and special.cancelled or false)
  end
  if meeting_move then
    path = M.move_meeting(root, path, meeting_move.from, meeting_move.to)
  end
  if doc_move then
    path = require("logpose.notes.doc").move(root, path, doc_move)
  end
  if not (opts and opts.batch) then
    M.notify_changed(kind, keys)
  end
  return path, keys
end

--- Tell the index (and, when projects may have changed, everything that shows them).
---@param kind string
---@param keys string[]
function M.notify_changed(kind, keys)
  require("logpose.index").clear_cache()
  if
    vim.tbl_contains(keys, "project")
    or vim.tbl_contains(keys, "paths")
    or (kind == "project" and (vim.tbl_contains(keys, "title") or vim.tbl_contains(keys, "color")))
  then
    require("logpose.project").changed()
  end
end

--- Apply a bulk edit to each task: a field left as it was isn't touched, `tags` may add or
--- remove tags (each task keeps its others), and a task already holding the value is skipped.
---@param model logpose.EditModel
---@param changed table<string, any>
---@return integer updated, string[] keys
function M.bulk(model, changed)
  local updated, all_keys, seen = 0, {}, {}
  for _, path in ipairs(model.bulk.paths) do
    local old = model.bulk.olds[path]
    local mine = {}
    for key, v in pairs(changed) do
      if key == "tags" and type(v) == "table" and (v.add or v.remove) then
        local tags = vim.deepcopy(type(old.tags) == "table" and old.tags or {})
        local drop = {}
        for _, t in ipairs(v.remove) do
          drop[t:lower()] = true
        end
        tags = vim.tbl_filter(function(t)
          return not drop[t:lower()]
        end, tags)
        for _, t in ipairs(v.add) do
          local has = false
          for _, x in ipairs(tags) do
            has = has or x:lower() == t:lower()
          end
          if not has then
            table.insert(tags, t)
          end
        end
        v = tags
      end
      if not fields.same(old[key], v) then
        mine[key] = v
      end
    end
    local _, keys = M.note(model.root, path, "task", mine, { batch = true })
    if #keys > 0 then
      updated = updated + 1
    end
    for _, k in ipairs(keys) do
      if not seen[k] then
        seen[k] = true
        table.insert(all_keys, k)
      end
    end
  end
  table.sort(all_keys)
  M.notify_changed("task", all_keys)
  return updated, all_keys
end

return M
