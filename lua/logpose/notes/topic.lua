--- Evergreen notes: `:Logpose note [title]` and `:Logpose project-page [name]`.
local config = require("logpose.config")
local date = require("logpose.util.date")
local fs = require("logpose.util.fs")
local template = require("logpose.template")
local text = require("logpose.util.text")
local ui = require("logpose.util.ui")

local M = {}

---@param path string
---@param cursor? integer[]
local function open(path, cursor)
  vim.cmd.edit(vim.fn.fnameescape(path))
  if cursor then
    pcall(vim.api.nvim_win_set_cursor, 0, cursor)
  end
end

--- Create (if needed) and open a note from `tpl` with frontmatter `fm` (ordered pairs).
---@param path string
---@param tpl string template name
---@param vars table
---@param fm string[][]
---@param root string
---@param no_open? boolean only create it
---@param body? string[]  the note's text instead of the template's (the cursor goes at its end)
---@return string path, integer[]? cursor, boolean? existed
local function create(path, tpl, vars, fm, root, no_open, body)
  if fs.exists(path) then
    if not no_open then
      open(path)
    end
    return path, nil, true
  end
  local rendered = body and { text = table.concat(body, "\n") .. "\n", cursor = { #body + 1, 0 } }
    or template.render(template.load(tpl, root), template.vars(date.today(), vars))
  local lines = { "---" }
  for _, kv in ipairs(fm) do
    table.insert(lines, kv[1] .. ": " .. kv[2])
  end
  vim.list_extend(lines, require("logpose.timestamps").lines())
  table.insert(lines, "---")
  local text, cursor = require("logpose.markdown").tidy_text(
    table.concat(lines, "\n") .. "\n" .. rendered.text,
    { rendered.cursor[1] + #lines, rendered.cursor[2] }
  )
  local ok, err = fs.write_file(path, text)
  if not ok then
    error(err, 0)
  end
  require("logpose.index").clear_cache()
  if not no_open then
    open(path, cursor)
  end
  return path, cursor, false
end

--- Where the topic note titled `title` lives: `notes/<slug>.md`, or `<slug>-2.md`… when another
--- title already has that name.
---@param root string
---@param title string
---@return string
function M.note_path(root, title)
  local slug = text.slugify(title)
  slug = slug ~= "" and slug or "note"
  local dir = config.path("notes", root)
  return fs.titled_path(title, function(n)
    return fs.join(dir, (n and (slug .. "-" .. n) or slug) .. ".md")
  end)
end

--- Topic note `notes/<slug>.md`: created (or, if it exists, just opened). `opts.project` (default:
--- the active one; false for none) and `opts.tags` go in its frontmatter; `opts.open = false`
--- only creates it.
---@param root string
---@param title string
---@param opts? { project?: string|false, tags?: string[], open?: boolean, body?: string[] }
---@return string path, integer[]? cursor, boolean? existed
function M.note(root, title, opts)
  opts = opts or {}
  local path = M.note_path(root, title)
  local project = opts.project
  if project == nil then
    project = require("logpose.project").resolve(root)
  end
  local fmt = require("logpose.frontmatter")
  local fm = { { "title", fmt.quote(title) } }
  if project then
    table.insert(fm, { "project", project })
  end
  table.insert(fm, { "tags", fmt.render("tags", opts.tags or {}) })
  return create(path, "note", { title = title, project = project or "" }, fm, root, opts.open == false, opts.body)
end

--- Project page `projects/<slug>.md`, created if needed and opened (unless `opts.open == false`).
--- `opts.fields` (description, stakeholders, paths) go in a new page's frontmatter.
---@param root string
---@param name string
---@param opts? { open?: boolean, fields?: { description?: string, stakeholders?: string[], paths?: string[] } }
---@return string path, integer[]? cursor, boolean? existed
function M.project_page(root, name, opts)
  local slug = require("logpose.project").normalize(name)
  if not slug then
    error(("logpose: invalid project name %q"):format(name), 0)
  end
  local existing = require("logpose.project").pages(root)[slug]
  if existing then -- archived pages live in projects/archive/
    if not (opts and opts.open == false) then
      open(existing.path)
    end
    return existing.path, nil, true
  end
  local fmt = require("logpose.frontmatter")
  local fm = {
    { "title", fmt.quote(name) },
    { "type", "project" },
    { "project", slug },
  }
  local extra = opts and opts.fields or {}
  for _, key in ipairs({ "description", "stakeholders", "paths" }) do
    local v = extra[key]
    if v ~= nil and v ~= "" and not (type(v) == "table" and #v == 0) then
      table.insert(fm, { key, fmt.render(key, v) })
    end
  end
  table.insert(fm, { "tags", "[]" })
  return create(
    fs.join(config.path("projects", root), slug .. ".md"),
    "project",
    { title = name, project = slug },
    fm,
    root,
    opts and opts.open == false
  )
end

---@param opts logpose.CommandOpts
function M.note_command(opts)
  local title = vim.trim(table.concat(opts.args, " "))
  config.with_root(ui.safely(function(root)
    M.open_note(root, title)
  end))
end

--- Open the topic note titled `title`; when there is none (or no title), the new-note form with
--- the title and the active project filled in: nothing is written until you save it.
---@param root string
---@param title? string
function M.open_note(root, title)
  local path = title and title ~= "" and M.note_path(root, title)
  if path and fs.exists(path) then
    open(path)
    return
  end
  require("logpose.edit").open_new_note(root, "topic", {
    title = title ~= "" and title or nil,
    project = require("logpose.project").resolve(root),
  })
end

--- Open the project page `name`; when there is none, the new-project-page form with the name
--- filled in: nothing is written until you save it.
---@param root string
---@param name string
function M.open_project_page(root, name)
  local slug = require("logpose.project").normalize(name)
  if not slug or require("logpose.project").pages(root)[slug] then
    return M.project_page(root, name)
  end
  require("logpose.edit").open_new_note(root, "project", { title = name })
end

--- A wiki link to a note that doesn't exist yet: open the form that creates it, when the note
--- it makes is the one the link points to: `[[projects/acme]]` a project page,
--- `[[people/ana-lopez]]` a person, `[[queue-design|Queue design]]` (or `[[notes/…]]`) a topic
--- note. Returns false for any other link (nothing opened).
---@param root string
---@param link { target: string, label?: string }
---@return boolean
function M.create_for_link(root, link)
  local target = link.target:gsub("%.md$", "")
  local base = config.get().link_base
  if base ~= "" then
    target = vim.fs.normalize(fs.join(base, target)):gsub("^%./", "")
  end
  local dir, stem = target:match("^(.-)/?([^/]+)$")
  -- the title the link suggests, if its slug is the link's own name: its label, or its name
  -- with spaces ("Queue design", or "Bob Smith" for a person)
  local function title(person)
    local words = stem:gsub("[-_]+", " ")
    words = person and words:gsub("(%w)(%w*)", function(a, b)
      return a:upper() .. b
    end) or words:gsub("^%l", string.upper)
    if link.label and text.slugify(link.label) == stem then
      return link.label
    end
    return text.slugify(words) == stem and words or nil
  end
  if dir == config.get().dirs.projects then
    local slug = require("logpose.project").normalize(stem)
    if slug == stem then
      require("logpose.edit").open_new_note(root, "project", { title = link.label or stem })
      return true
    end
  elseif dir == config.get().dirs.people then
    local name = title(true)
    if name then
      require("logpose.lists.people").open_person(root, name)
      return true
    end
  elseif dir == "" or dir == config.get().dirs.notes then
    local t = title()
    if t and M.note_path(root, t) == fs.join(config.path("notes", root), stem .. ".md") then
      M.open_note(root, t)
      return true
    end
  end
  return false
end

---@param opts logpose.CommandOpts
function M.project_page_command(opts)
  local name = vim.trim(table.concat(opts.args, " "))
  config.with_root(ui.safely(function(root)
    if name == "" then
      name = require("logpose.project").resolve(root) or ""
    end
    if name ~= "" then
      return M.open_project_page(root, name)
    end
    local known = require("logpose.search").projects(root, require("logpose.index").build(root))
    if #known == 0 then
      vim.ui.input(
        { prompt = "Project: " },
        ui.safely(function(input)
          if input and vim.trim(input) ~= "" then
            M.open_project_page(root, vim.trim(input))
          end
        end)
      )
      return
    end
    vim.ui.select(
      known,
      { prompt = "Project page" },
      ui.safely(function(choice)
        if choice then
          M.project_page(root, choice)
        end
      end)
    )
  end))
end

function M.complete_projects(_, args)
  if #args > 0 then
    return {}
  end
  local root = config.resolve_root()
  return root and require("logpose.search").projects(root, require("logpose.index").build(root)) or {}
end

return M
