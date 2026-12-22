--- The frontmatter editor's model: which fields a note has, reading and writing them, checking
--- what was typed (returning a message instead of failing, so the form can show it as you
--- type), and describing what saving will do.
local config = require("logpose.config")
local date = require("logpose.util.date")
local fs = require("logpose.util.fs")

local M = {}

--- Fields offered per note type, in order (keys a note already has are shown too).
M.FIELDS = {
  task = { "title", "status", "project", "assignee", "stakeholders", "tags", "due", "scheduled", "repeat", "blocked" },
  meeting = { "title", "type", "date", "project", "attendees", "tags" },
  project = { "title", "description", "stakeholders", "paths", "color" },
  topic = { "title", "project", "tags" },
  doc = { "title", "type", "status", "project", "stakeholders", "tags" },
  other = { "title", "project", "tags" },
  person = {}, -- see M.fields_for: its own fields, then the configured ways to reach people
}

--- Fields offered for a kind of note.
---@param kind string
---@return string[]
function M.fields_for(kind)
  if kind == "person" then
    local keys = { "name", "aliases", "role", "projects" }
    for _, c in ipairs(require("logpose.people").contact_kinds()) do
      table.insert(keys, c.key)
    end
    return keys
  end
  return M.FIELDS[kind]
end

--- Fields of a new task (`context` is a line under `## Context`, not frontmatter).
M.NEW_FIELDS = {
  "title",
  "status",
  "project",
  "assignee",
  "stakeholders",
  "tags",
  "due",
  "scheduled",
  "repeat",
  "blocked",
  "context",
}

--- Fields of a new note, per kind. A new meeting's `title` follows its type: empty for the
--- type's own ("Retro"), or the answer to what the type asks (a 1:1's person).
M.NEW_NOTE_FIELDS = {
  meeting = { "type", "title", "date", "project", "attendees", "tags" },
  topic = { "title", "project", "tags" },
  doc = { "type", "title", "project", "status", "stakeholders", "tags" },
  project = { "title", "description", "stakeholders", "paths" },
}

--- Fields a bulk edit of tasks offers (a title is per task).
M.BULK_FIELDS = { "status", "project", "assignee", "tags", "due", "scheduled", "blocked" }

--- Keys logpose maintains itself: shown, not editable.
M.MANAGED = {
  created = true,
  modified = true,
  started = true,
  done = true,
  series = true,
  order = true,
  merged_into = true,
  archived = true,
}

--- Keys whose value is a list (`[a, b]` in the file, `a, b` in the form).
M.LISTS = { tags = true, attendees = true, stakeholders = true, paths = true, aliases = true, projects = true }

--- Keys holding a date.
M.DATES = { due = true, date = true, scheduled = true }

--- Keys with a fixed set of values: `<CR>` picks one and `<C-a>`/`<C-x>` cycle through them.
M.CHOICES = { status = true, type = true, project = true, content = true }

--- What to type, shown in an empty field.
M.HINTS = {
  title = "a short title",
  status = "<CR> to pick · <C-a>/<C-x> to cycle",
  project = "<CR> to pick, or type a name",
  tags = "comma-separated · <Tab> completes",
  due = "fri, next fri 5pm, in 3 days, eom, dec 25",
  date = "today, -1d, 2026-10-14",
  scheduled = "tomorrow 9am, fri, next week, the 15th",
  ["repeat"] = "every monday, every 2 weeks, every 15th, every weekday 9am",
  blocked = "what it's waiting on (empty: not blocked)",
  cancelled = "why it was dropped (empty: no reason)",
  attendees = "names, comma-separated · <Tab> completes",
  assignee = "who does it · <Tab> completes · empty: nobody (counts as yours)",
  stakeholders = "who cares about it, comma-separated · <Tab> completes",
  type = "<CR> to pick",
  description = "one line about the project",
  paths = "repo folders, comma-separated",
  color = "#rrggbb or a highlight group",
  context = "a line of context (optional)",
  name = "their full name",
  aliases = "other ways you write them: Ana, ana.lopez (for @ana…)",
  role = "what they do (optional)",
  projects = "projects they work on · <Tab> completes",
  content = "copy (keep it in the task too) or move · <CR> to pick",
}

--- In a bulk edit: an empty field leaves each task as it is.
M.BULK_HINTS = {
  status = "unchanged · <CR> to pick",
  project = "unchanged · <CR> to pick · none removes it",
  assignee = "unchanged · <Tab> completes · none: nobody",
  tags = "unchanged · a, b replaces · +a -b adds or removes",
  due = "unchanged · today, fri, +3d · none clears it",
  scheduled = "unchanged · today, fri, +3d · none clears it",
  blocked = "unchanged · a reason blocks · none unblocks",
}

M.read = require("logpose.frontmatter").read

--- Current lines of a note: its buffer when loaded, else the file.
---@param path string
---@return string[]
function M.note_lines(path)
  local buf = fs.find_buf(path)
  if buf and vim.api.nvim_buf_is_loaded(buf) then
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  return fs.read_lines(path) or {}
end

--- A list value as typed ("a, #b") split into items.
---@param key string
---@param text string
---@return string[]
function M.split(key, text)
  local items = {}
  for item in text:gmatch("[^,]+") do
    item = vim.trim(item)
    if key == "tags" then
      item = item:gsub("^#", "")
    end
    if item ~= "" then
      table.insert(items, item)
    end
  end
  return items
end

--- A value as the form shows it.
---@param v string|string[]|nil
---@return string
function M.text(v)
  if type(v) == "table" then
    return table.concat(v, ", ")
  end
  return v or ""
end

--- Equal as far as the file is concerned (nil, "" and {} are all "empty").
---@param a string|string[]|nil
---@param b string|string[]|nil
---@return boolean
function M.same(a, b)
  local function norm(v)
    if type(v) == "table" then
      return table.concat(v, "\0")
    end
    return v or ""
  end
  return norm(a) == norm(b)
end

---@class logpose.EditModel
---@field root string
---@field kind string            task | meeting | project | topic | other
---@field keys string[]          editable fields, in form order
---@field old table<string, string|string[]>  values as read (single note)
---@field info { key: string, value: string }[]  managed fields, shown for reference
---@field path? string           the note (single edit)
---@field title string           shown in the window's border
---@field bulk? { paths: string[], olds: table<string, table<string, string|string[]>> }
---@field initial table<string, string>  the form's starting text per field

--- The model for one note.
---@param path string
---@param root string
---@return logpose.EditModel
function M.load(path, root)
  local kind = require("logpose.index").file_type(path, root)
  kind = M.FIELDS[kind] and kind or "other"
  local entries = M.read(M.note_lines(path))
  local old, keys, seen, info = {}, {}, {}, {}
  for _, e in ipairs(entries) do
    old[e.key] = e.value
  end
  local function add(key)
    if not seen[key] and not M.MANAGED[key] then
      seen[key] = true
      table.insert(keys, key)
    end
  end
  for _, key in ipairs(M.fields_for(kind)) do
    add(key)
  end
  for _, e in ipairs(entries) do
    add(e.key)
    if M.MANAGED[e.key] and e.value ~= "" then
      table.insert(info, { key = e.key, value = M.text(e.value) })
    end
  end
  local initial = {}
  for _, key in ipairs(keys) do
    initial[key] = M.text(old[key])
  end
  local title = type(old.title) == "string" and old.title ~= "" and old.title or vim.fs.basename(path)
  if kind == "person" and type(old.name) == "string" and old.name ~= "" then
    title = old.name
  end
  return { root = root, kind = kind, keys = keys, old = old, info = info, path = path, title = title, initial = initial }
end

--- The model for a task that doesn't exist yet: the form starts from `defaults` (the column,
--- the detected project…) and saving creates the file.
---@param root string
---@param defaults? { title?: string, status?: string, project?: string, assignee?: string, stakeholders?: string[], tags?: string[], due?: string, scheduled?: string }
---@return logpose.EditModel
function M.load_new(root, defaults)
  defaults = defaults or {}
  local initial = {
    title = defaults.title or "",
    status = defaults.status or config.get().tasks.capture_status,
    project = defaults.project or "",
    tags = table.concat(defaults.tags or {}, ", "),
    assignee = defaults.assignee or "",
    stakeholders = table.concat(defaults.stakeholders or {}, ", "),
    due = defaults.due or "",
    scheduled = defaults.scheduled or "",
    blocked = "",
    context = "",
  }
  return {
    root = root,
    kind = "task",
    keys = vim.deepcopy(M.NEW_FIELDS),
    old = {},
    info = {},
    title = "New task",
    new = true,
    initial = initial,
  }
end

--- The model for a note that doesn't exist yet (a meeting or a topic note): the form starts from
--- `defaults` and saving creates the note.
---@param root string
---@param kind "meeting"|"topic"|"doc"|"person"|"project"
---@param defaults? { type?: string, title?: string, date?: string, project?: string, attendees?: string[], tags?: string[], from_task?: table }
---@return logpose.EditModel
function M.load_new_note(root, kind, defaults)
  defaults = defaults or {}
  local initial = {
    title = defaults.title or "",
    project = defaults.project or "",
    tags = table.concat(defaults.tags or {}, ", "),
  }
  if kind == "person" then
    initial = {
      name = defaults.name or "",
      aliases = table.concat(defaults.aliases or {}, ", "),
      role = defaults.role or "",
      projects = defaults.project or "",
    }
    for key, v in pairs(defaults.contacts or {}) do
      initial[key] = v
    end
  end
  if kind == "project" then
    initial = {
      title = defaults.title or "",
      description = defaults.description or "",
      stakeholders = table.concat(defaults.stakeholders or {}, ", "),
      paths = table.concat(defaults.paths or {}, ", "),
    }
  end
  if kind == "doc" then
    initial.type = defaults.type or require("logpose.notes.doc").default_type()
    initial.status = ""
    initial.stakeholders = table.concat(defaults.stakeholders or {}, ", ")
  end
  if kind == "meeting" then
    initial.type = defaults.type or require("logpose.notes.meeting").default_type()
    initial.date = defaults.date or date.today()
    initial.attendees = table.concat(defaults.attendees or {}, ", ")
  end
  local keys = vim.deepcopy(kind == "person" and M.fields_for("person") or M.NEW_NOTE_FIELDS[kind])
  if defaults.from_task then
    -- a task's write-up becoming a note: copy it, or move it out of the task
    table.insert(keys, "content")
    initial.content = "copy"
  end
  return {
    root = root,
    kind = kind,
    keys = keys,
    old = {},
    info = {},
    title = defaults.from_task and "Note from task"
      or ({
        meeting = "New meeting",
        person = "New person",
        doc = "New project doc",
        project = "New project page",
      })[kind]
      or "New topic note",
    new = true,
    initial = initial,
    from_task = defaults.from_task,
  }
end

--- The model for several task files: a field all of them share starts with that value, a
--- field where they differ starts empty ("leave as is").
---@param paths string[]
---@param root string
---@return logpose.EditModel
function M.load_bulk(paths, root)
  local olds = {}
  for _, p in ipairs(paths) do
    local o = {}
    for _, e in ipairs(M.read(M.note_lines(p))) do
      o[e.key] = e.value
    end
    olds[p] = o
  end
  local initial, common = {}, {}
  for _, key in ipairs(M.BULK_FIELDS) do
    local first = M.text(olds[paths[1]][key])
    local all_same = true
    for _, p in ipairs(paths) do
      if M.text(olds[p][key]) ~= first then
        all_same = false
      end
    end
    initial[key] = all_same and first or ""
    common[key] = all_same
  end
  return {
    root = root,
    kind = "task",
    keys = vim.deepcopy(M.BULK_FIELDS),
    old = {},
    info = {},
    title = ("%d tasks"):format(#paths),
    bulk = { paths = paths, olds = olds, common = common },
    initial = initial,
  }
end

--- What a date in the form means: "Fri 16 Oct · due tomorrow" for a due date (worded as on the
--- board), "Wed 14 Oct · yesterday" for another date.
---@param iso string
---@param key string
---@return string
function M.describe_date(iso, key)
  local today = date.today()
  local day, time = iso:match("^(%d%d%d%d%-%d%d%-%d%d)T(%d%d:%d%d)$")
  if day then
    return M.describe_date(day, key):gsub(" · ", " " .. time .. " · ", 1)
  end
  local rel = key == "due" and (date.due(iso, today))
    or key == "scheduled" and ("scheduled " .. date.relative(iso, today))
    or date.relative(iso, today)
  return date.short(iso, today) .. " · " .. rel
end

---@class logpose.EditCtx
---@field root string
---@field known table<string, boolean>  known projects
---@field people? table<string, boolean>  known person slugs (filled on first use)

---@param root string
---@return logpose.EditCtx
function M.context(root)
  local known = {}
  for _, name in ipairs(require("logpose.project").known(root, { archived = true })) do
    known[name] = true
  end
  return { root = root, known = known }
end

--- Check what was typed in one field. Returns the value to save (normalised), or an error
--- message; and a note shown beside a valid value (what a date means, a project's name).
---@param kind string
---@param key string
---@param text string
---@param ctx logpose.EditCtx
---@return string|string[] value, string? err, string? note
function M.check(kind, key, text, ctx)
  text = vim.trim(text)
  local people_key = require("logpose.people").FIELDS[key]
  -- names nobody has used yet: new people, or typos
  local function new_people(list)
    local slugify = require("logpose.util.text").slugify
    ctx.people = ctx.people
      or (function()
        local set = {}
        for _, p in ipairs(require("logpose.people").known(ctx.root)) do
          for slug in pairs(p.slugs or { [p.slug] = true }) do
            set[slug] = true
          end
        end
        return set
      end)()
    local new = vim.tbl_filter(function(n)
      return not ctx.people[slugify((n:gsub("^@", "")))]
    end, list)
    return #new > 0 and ("new: " .. table.concat(new, ", ")) or nil
  end
  if M.LISTS[key] then
    local list = M.split(key, text)
    if people_key then
      return list, nil, new_people(list)
    end
    return list, nil, nil
  end
  if key == "assignee" and text ~= "" then
    text = (text:gsub("^@", ""))
    return text, nil, new_people({ text })
  end
  if text == "" then
    if key == "title" and (kind == "task" or kind == "meeting" or kind == "project") then
      return "", "a title is needed"
    elseif key == "name" and kind == "person" then
      return "", "a name is needed"
    end
    return "", nil, nil
  end
  if key == "email" and not text:find("@", 1, true) then
    return text, "not an email address"
  end
  if key == "status" and kind == "task" then
    local taskfile = require("logpose.taskfile")
    for _, c in ipairs(taskfile.columns()) do
      if c.key == text:lower() or c.label:lower() == text:lower() then
        -- the column's name, unless that's what was typed
        return c.key, nil, c.label:lower() ~= text:lower() and c.label or nil
      end
    end
    local cancelled = config.get().board.cancelled
    if text:lower() == cancelled or text:lower() == taskfile.label(cancelled):lower() then
      if ctx.new then
        return text, "a new task starts in a column"
      end
      return cancelled, nil, "closed, not done · the reason goes in cancelled"
    end
    return text, "not a board column · <CR> to pick"
  elseif key == "project" then
    local slug = require("logpose.project").normalize(text)
    if not slug then
      return text, "use letters or digits"
    end
    local notes = {}
    if slug ~= text then
      table.insert(notes, "saved as " .. slug)
    end
    if not ctx.known[slug] then
      table.insert(notes, "new project")
    else
      local title = require("logpose.project").title(ctx.root, slug)
      if title ~= slug and title ~= text then
        table.insert(notes, title)
      end
    end
    return slug, nil, #notes > 0 and table.concat(notes, " · ") or nil
  elseif M.DATES[key] then
    -- in words, as Todoist reads them (`when.parse`); due and scheduled keep a time
    local r = require("logpose.util.when").parse(text)
    local iso = r and r.date or (key == "due" and date.resolve_due or date.resolve)(text)
    if not iso then
      return text, "not a date: try " .. M.HINTS[key]
    end
    if r and r.time then
      if key == "date" then
        return text, "a day, without a time"
      end
      iso = iso .. "T" .. r.time
    end
    return iso, nil, M.describe_date(iso, key)
  elseif key == "repeat" then
    local when = require("logpose.util.when")
    local rule = when.parse_repeat(text)
    if not rule then
      return text, "not a repeat: try " .. M.HINTS["repeat"]
    end
    return text, nil, ("%s · next %s"):format(when.describe(rule), date.short(when.first(rule)))
  elseif key == "type" and kind == "meeting" then
    local spec = config.get().meeting_types[text]
    if not spec then
      return text, "not a meeting type · <CR> to pick"
    end
    return text, nil, spec.label
  elseif key == "type" and kind == "doc" then
    local spec = require("logpose.notes.doc").spec(text)
    if not spec then
      return text, "not a doc type · <CR> to pick"
    end
    return text, nil, spec.label
  elseif key == "content" then
    local v = text:lower()
    if v ~= "copy" and v ~= "move" then
      return text, "copy or move · <CR> to pick"
    end
    return v, nil, v == "copy" and "the task keeps it too" or "the task keeps a link to the note"
  elseif key == "color" then
    if text:match("^#%x%x%x%x%x%x$") or vim.fn.hlexists(text) == 1 then
      return text, nil, nil
    end
    return text, "use #rrggbb or a highlight group"
  end
  return text, nil, nil
end

---@class logpose.EditResult
---@field values table<string, any>   checked values per field
---@field errors table<string, string>
---@field notes table<string, string>
---@field changed table<string, any>  what saving writes (single: new values; bulk: see below)
---@field nerrors integer

--- Check every field of the form and work out what changed.
--- In a bulk edit, `changed` holds only fields the user set: `project`/`due`/`blocked` may be
--- "" (from `none`), and `tags` may be `{ add = {...}, remove = {...} }`.
---@param model logpose.EditModel
---@param texts table<string, string>  the form's text per field
---@param ctx logpose.EditCtx
---@return logpose.EditResult
function M.collect(model, texts, ctx)
  local r = { values = {}, errors = {}, notes = {}, changed = {}, nerrors = 0 }
  for _, key in ipairs(model.keys) do
    local text = texts[key] or ""
    local value, err, note
    if model.bulk then
      local trimmed = vim.trim(text)
      if trimmed == vim.trim(model.initial[key] or "") then
        value = nil -- left as it was
      elseif
        trimmed:lower() == "none"
        and (key == "project" or key == "assignee" or key == "due" or key == "scheduled" or key == "blocked")
      then
        value, note = "", key == "blocked" and "unblocks them" or key == "assignee" and "unassigns them" or "clears it"
      elseif key == "tags" and trimmed:match("^[+-]") then
        local delta, ok = { add = {}, remove = {} }, true
        for item in trimmed:gmatch("%S+") do
          local sign, tag = item:match("^([+-])#?(" .. require("logpose.util.text").TAG .. "),?$")
          if not sign then
            ok = false
          elseif sign == "+" then
            table.insert(delta.add, tag)
          else
            table.insert(delta.remove, tag)
          end
        end
        if ok then
          value = delta
          local parts = {}
          if #delta.add > 0 then
            table.insert(parts, "adds " .. table.concat(delta.add, ", "))
          end
          if #delta.remove > 0 then
            table.insert(parts, "removes " .. table.concat(delta.remove, ", "))
          end
          note = table.concat(parts, " · ")
        else
          value, err = trimmed, "use +tag and -tag, or a list to replace them"
        end
      elseif trimmed == "" then
        -- emptied a shared value: the same as typing none (a task always has a status)
        if key == "tags" then
          value = {}
        elseif key ~= "status" then
          value = ""
        end
      else
        value, err, note = M.check(model.kind, key, text, ctx)
      end
      if value ~= nil and not err then
        r.changed[key] = value
      end
    else
      value, err, note = M.check(model.kind, key, text, ctx)
      if model.new and (key == "title" or key == "name") and vim.trim(text) == "" then
        err = nil -- a new title: asked for on save, not shouted at while you start typing
      end
      if not err and model.kind == "project" and key == "project" and not M.same(model.old[key], value) then
        err = "rename a project with R in :Logpose projects (it updates every note)"
      end
      if not err and not M.same(model.old[key], value) then
        -- an absent key left empty stays absent
        if not (model.old[key] == nil and M.same(value, "")) then
          r.changed[key] = value
        end
      end
    end
    r.values[key] = value
    if err then
      r.errors[key] = err
      r.nerrors = r.nerrors + 1
    end
    r.notes[key] = note
  end
  if model.new and model.kind == "meeting" then
    M.meeting_title(r, texts.title or "")
  end
  if model.kind == "doc" then
    M.doc_checks(model, r)
  end
  return r
end

--- A project doc: it needs a project (it lives in that project's folder), and a type with
--- `statuses` takes one of them (empty: the first, for a new doc).
---@param model logpose.EditModel
---@param r logpose.EditResult
function M.doc_checks(model, r)
  local function fail(key, msg)
    if not r.errors[key] then
      r.nerrors = r.nerrors + 1
    end
    r.errors[key] = msg
  end
  local project = r.values.project
  if not r.errors.project and (project == nil or project == "") then
    fail("project", "a doc lives in a project's folder")
  end
  local spec = require("logpose.notes.doc").spec(type(r.values.type) == "string" and r.values.type or nil)
  local status = type(r.values.status) == "string" and r.values.status or ""
  if spec and spec.statuses then
    if status == "" then
      if model.new then
        r.hints = r.hints or {}
        r.hints.status = ("empty: %s · <CR> to pick"):format(spec.statuses[1])
      end
    elseif not vim.tbl_contains(spec.statuses, status) then
      fail("status", table.concat(spec.statuses, ", ") .. " · <CR> to pick")
    end
  end
end

--- A new meeting: what its `title` field means for the type picked, as a hint (empty field), a
--- note (the title it makes) or, on save, what's missing. Sets `r.meeting`, `r.hints.title`.
---@param r logpose.EditResult
---@param field string
function M.meeting_title(r, field)
  r.hints = r.hints or {}
  local key = r.values.type
  if r.errors.type or type(key) ~= "string" or key == "" then
    r.hints.title = "pick a type first"
    return
  end
  local t = require("logpose.notes.meeting").title_for(key, field)
  r.meeting = t
  local spec = config.get().meeting_types[key] or {}
  if t.missing then
    r.hints.title = spec.person
        and ("who it's with · <Tab> completes people → %s"):format(
          require("logpose.util.text").trim(
            require("logpose.template").substitute(spec.title or "{input}", { input = "…" })
          )
        )
      or "a title · <Tab> completes past ones"
  else
    r.hints.title = ("empty: “%s” · or type another title"):format(t.default)
  end
  if t.result ~= "" and t.result ~= vim.trim(field) then
    r.notes.title = "→ " .. t.result
  end
end

--- The meeting note a new-meeting form would create (cached while the values stay the same).
---@param model logpose.EditModel
---@param r logpose.EditResult
---@param ctx? table  a cache
---@return logpose.MeetingNote?
function M.build_meeting(model, r, ctx)
  local v, t = r.values, r.meeting
  if not t or t.result == "" or r.errors.type or r.errors.date or r.errors.project then
    return nil
  end
  local project = type(v.project) == "string" and v.project ~= "" and v.project or nil
  local attendees = type(v.attendees) == "table" and v.attendees or {}
  local tags = type(v.tags) == "table" and v.tags or {}
  local cache_key = table.concat({
    v.type,
    t.input or "",
    t.title or "",
    v.date or "",
    project or "",
    table.concat(attendees, ","),
    table.concat(tags, ","),
  }, "\0")
  ctx = ctx or {}
  if ctx.meeting_key ~= cache_key then
    local ok, note = pcall(
      require("logpose.notes.meeting").build,
      model.root,
      v.type,
      t.input,
      v.date,
      project,
      attendees,
      { title = t.title, tags = tags }
    )
    ctx.meeting_key, ctx.meeting = cache_key, ok and note or nil
  end
  return ctx.meeting
end

--- What saving a new meeting or topic note will do.
---@param model logpose.EditModel
---@param r logpose.EditResult
---@param ctx? table
---@return string[]
local function new_note_effects(model, r, ctx)
  local v = r.values
  local rel = function(path)
    return require("logpose.link").relpath(model.root, path)
  end
  local out = {}
  if model.kind == "person" then
    local name = vim.trim(type(v.name) == "string" and v.name or "")
    local path = name ~= "" and require("logpose.people").page_path(model.root, name)
    if not path then
      return out
    end
    if fs.exists(path) then
      return { "nothing: " .. rel(path) .. " already exists" }
    end
    table.insert(out, "create " .. rel(path))
    local reach = {}
    for _, c in ipairs(require("logpose.people").contact_kinds()) do
      if type(v[c.key]) == "string" and v[c.key] ~= "" then
        table.insert(reach, c.label)
      end
    end
    if #reach > 0 then
      table.insert(out, "reach them by " .. table.concat(reach, ", "))
    end
    table.insert(out, "then open it to write notes")
    return out
  end
  if model.kind == "project" then
    local title = vim.trim(type(v.title) == "string" and v.title or "")
    local slug = title ~= "" and require("logpose.project").normalize(title)
    if not slug then
      return out
    end
    local page = require("logpose.project").pages(model.root)[slug]
    if page then
      return { "open the existing " .. rel(page.path) }
    end
    local path = fs.join(config.path("projects", model.root), slug .. ".md")
    table.insert(out, ("create %s, the page of project %s"):format(rel(path), slug))
    table.insert(out, "then open it to write")
    return out
  end
  if model.kind == "meeting" then
    local note = M.build_meeting(model, r, ctx)
    if not note then
      return out
    end
    if fs.exists(note.path) then
      return { "open the existing " .. rel(note.path) }
    end
    table.insert(out, "create " .. rel(note.path))
    local later = note.date > date.today() and not fs.exists(require("logpose.notes.daily").path(note.date, model.root))
    table.insert(
      out,
      ("link it from the daily note of %s%s"):format(date.short(note.date), later and ", once that's made" or "")
    )
    local function when(it)
      return it.date and (" (" .. date.short(it.date) .. ")") or ""
    end
    local links = config.get().series.links
    if note.previous then
      local n = #note.carried
      if n > 0 then
        table.insert(
          out,
          ("carry over %d open to-do%s from %s%s"):format(
            n,
            n == 1 and "" or "s",
            note.previous.title,
            when(note.previous)
          )
        )
      elseif links then
        table.insert(out, ("link the previous %s%s"):format(note.previous.title, when(note.previous)))
      end
    end
    if note.next and links then
      table.insert(out, ("link the next %s%s"):format(note.next.title, when(note.next)))
    end
  elseif model.kind == "doc" then
    local title = vim.trim(type(v.title) == "string" and v.title or "")
    local project = not r.errors.project and type(v.project) == "string" and v.project ~= "" and v.project
    if title == "" or not project then
      return out
    end
    local path = require("logpose.notes.doc").path(model.root, project, title)
    if fs.exists(path) then
      return { "open the existing " .. rel(path) }
    end
    local spec = require("logpose.notes.doc").spec(v.type)
    table.insert(out, ("create %s, a %s of %s"):format(rel(path), spec and spec.label:lower() or "doc", project))
  else
    local title = vim.trim(type(v.title) == "string" and v.title or "")
    local path = title ~= "" and require("logpose.notes.topic").note_path(model.root, title)
    if not path then
      return out
    end
    local t = model.from_task
    if t then
      if fs.exists(path) then
        table.insert(out, "add the task's write-up to the existing " .. rel(path))
      else
        local line = "create " .. rel(path)
        if type(v.project) == "string" and v.project ~= "" and not r.errors.project then
          line = line .. ", for " .. v.project
        end
        table.insert(out, line)
      end
      local what = t.selection and ("the %d selected line%s"):format(t.lines, t.lines == 1 and "" or "s")
        or ("the task's write-up (%d line%s; ## Log left out)"):format(t.lines, t.lines == 1 and "" or "s")
      table.insert(out, (v.content == "move" and "move " or "copy ") .. what)
      table.insert(out, "link the note and the task to each other")
      if fs.exists(path) then
        table.insert(out, "then open it to write")
        return out
      end
    else
      if fs.exists(path) then
        return { "open the existing " .. rel(path) }
      end
      local line = "create " .. rel(path)
      if type(v.project) == "string" and v.project ~= "" and not r.errors.project then
        line = line .. ", for " .. v.project
      end
      table.insert(out, line)
    end
  end
  if type(v.tags) == "table" and #v.tags > 0 then
    table.insert(out, "tagged " .. table.concat(v.tags, ", "))
  end
  table.insert(out, "then open it to write")
  return out
end

--- What saving a new task (or note) will do.
---@param model logpose.EditModel
---@param r logpose.EditResult
---@param ctx? table
---@return string[]
function M.new_effects(model, r, ctx)
  if model.kind ~= "task" then
    return new_note_effects(model, r, ctx)
  end
  local v = r.values
  local taskfile = require("logpose.taskfile")
  local status = (v.status ~= nil and v.status ~= "" and not r.errors.status) and v.status
    or config.get().tasks.capture_status
  local line = ("create it in %s"):format(taskfile.label(status) or status)
  if type(v.project) == "string" and v.project ~= "" and not r.errors.project then
    line = line .. ", for " .. v.project
  end
  if status == config.get().board.start then
    line = line .. ", setting started"
  end
  local out = { line }
  if type(v.assignee) == "string" and v.assignee ~= "" then
    table.insert(out, "assigned to " .. v.assignee)
  end
  if type(v.stakeholders) == "table" and #v.stakeholders > 0 then
    table.insert(out, "stakeholders: " .. table.concat(v.stakeholders, ", "))
  end
  if type(v.tags) == "table" and #v.tags > 0 then
    table.insert(out, "tagged " .. table.concat(v.tags, ", "))
  end
  if type(v.due) == "string" and v.due ~= "" and not r.errors.due then
    table.insert(out, (date.due(v.due)))
  end
  if type(v.scheduled) == "string" and v.scheduled ~= "" and not r.errors.scheduled then
    table.insert(out, "scheduled for " .. M.describe_date(v.scheduled, "scheduled"))
  end
  if type(v.blocked) == "string" and v.blocked ~= "" then
    table.insert(out, "blocked: " .. v.blocked)
  end
  return out
end

--- What saving will do, one short line each.
---@param model logpose.EditModel
---@param r logpose.EditResult
---@param links_to? fun(): integer  how many links point at the note (for a meeting move)
---@param ctx? table  a cache for previews
---@return string[]
function M.effects(model, r, links_to, ctx)
  if model.new then
    return M.new_effects(model, r, ctx)
  end
  local out = {}
  local changed = r.changed
  local board = config.get().board
  local taskfile = require("logpose.taskfile")
  local plain = {}
  local who = model.bulk and ("%d tasks"):format(#model.bulk.paths) or "it"
  for _, key in ipairs(model.keys) do
    local v = changed[key]
    if v ~= nil then
      if model.kind == "task" and key == "status" and taskfile.is_cancelled(v) then
        table.insert(out, ("cancel %s: closed, not done (logged)"):format(who))
      elseif model.kind == "task" and key == "status" and v ~= "" then
        local line = ("move %s to %s"):format(who, taskfile.label(v))
        if v == board.start then
          line = line .. ", setting started"
        elseif v == board.done then
          line = line .. ", setting done"
        end
        table.insert(out, line .. " (logged)")
      elseif model.kind == "task" and key == "project" then
        local from = not model.bulk and model.old.project
        from = type(from) == "string" and from ~= "" and from or nil
        if v == "" then
          table.insert(out, from and ("remove it from %s (logged)"):format(from) or "remove the project (logged)")
        else
          table.insert(out, ("project %s→ %s (logged)"):format(from and (from .. " ") or "", v))
        end
      elseif model.kind == "task" and key == "assignee" then
        table.insert(
          out,
          v == "" and ("unassign %s (logged)"):format(who) or ("assign %s to %s (logged)"):format(who, v)
        )
      elseif model.kind == "task" and key == "cancelled" then
        table.insert(out, v == "" and "clear the reason" or "set why it was cancelled (logged)")
      elseif model.kind == "task" and key == "blocked" then
        table.insert(out, v == "" and ("unblock %s (logged)"):format(who) or ("block %s (logged)"):format(who))
      elseif model.kind == "doc" and key == "project" and v ~= "" then
        local dir = require("logpose.link").relpath(model.root, require("logpose.notes.doc").dir(model.root, v))
        local n = links_to and links_to() or 0
        table.insert(
          out,
          ("move the doc to %s/%s"):format(
            dir,
            n > 0 and (", fixing %d link%s to it"):format(n, n == 1 and "" or "s") or ""
          )
        )
      elseif model.kind == "meeting" and key == "project" then
        local dir = require("logpose.link").relpath(
          model.root,
          require("logpose.notes.meeting").dir(model.root, v ~= "" and v or nil)
        )
        local n = links_to and links_to() or 0
        table.insert(
          out,
          ("move the note to %s/%s"):format(
            dir,
            n > 0 and (", fixing %d link%s to it"):format(n, n == 1 and "" or "s") or ""
          )
        )
      else
        table.insert(plain, key)
      end
    end
  end
  if #plain > 0 then
    table.insert(out, "update " .. table.concat(plain, ", "))
  end
  -- a new title: the file can follow it (asked after saving)
  local title_key = model.kind == "person" and "name" or "title"
  local new_title = not model.bulk and model.path and changed[title_key]
  if type(new_title) == "string" and new_title ~= "" then
    local old = type(model.old[title_key]) == "string" and model.old[title_key] or ""
    local ok, dest = pcall(require("logpose.notes.rename").target, model.root, model.path, model.kind, old, new_title)
    if ok and dest then
      table.insert(out, ("then ask to rename the file to %s"):format(require("logpose.link").relpath(model.root, dest)))
    end
  end
  return out
end

return M
