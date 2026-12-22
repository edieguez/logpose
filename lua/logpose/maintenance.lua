--- Keep tags and projects tidy: `:Logpose rename-tag[!] old new`, `:Logpose rename-project[!] old new`.
--- Both show a preview and ask first (`!` skips it) and never touch files with unsaved changes.
local config = require("logpose.config")
local fs = require("logpose.util.fs")
local index = require("logpose.index")
local ui = require("logpose.util.ui")

local M = {}

---@param name string
---@return string
local function norm(name)
  return (name:gsub("^#", "")):lower()
end

--- Replace inline `#old` tags (case-insensitive, whole tag) in a line.
---@param line string
---@param old string normalized
---@param new string
---@return string line, integer count
function M.replace_tag(line, old, new)
  local count = 0
  local out = (" " .. line):gsub("([%s%(%[,;])#(" .. require("logpose.util.text").TAG .. ")", function(pre, tag)
    local core, tail = tag:match("^(.-)([%-/]*)$")
    if core:lower() == old then
      count = count + 1
      return pre .. "#" .. new .. tail
    end
    return nil
  end)
  return out:sub(2), count
end

--- Rewrite a frontmatter `tags:` line, renaming `old` to `new`.
---@param line string
---@param old string
---@param new string
---@return string line, integer count
local function replace_fm_tags(line, old, new)
  local list = line:match("^tags:%s*%[(.*)%]%s*$")
  local inline = not list and line:match("^tags:%s*(.-)%s*$")
  local raw = list or inline
  if not raw or raw == "" then
    return line, 0
  end
  local count, items = 0, {}
  for item in raw:gmatch("[^,]+") do
    local v = vim.trim(item)
    local bare = v:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1"):gsub("^#", "")
    if bare:lower() == old then
      count = count + 1
      v = new
    end
    table.insert(items, v)
  end
  if count == 0 then
    return line, 0
  end
  return list and ("tags: [" .. table.concat(items, ", ") .. "]") or ("tags: " .. table.concat(items, ", ")), count
end

---@class logpose.Change
---@field path string
---@field content? string  new content (nil when only moved)
---@field count integer
---@field move_to? string
---@field raw? boolean     bookkeeping, not an edit: the note's `modified:` stays

--- Plan a tag rename over every note.
---@param root string
---@param old string
---@param new string
---@return logpose.Change[]
function M.plan_tag(root, old, new)
  old, new = norm(old), norm(new)
  local changes = {}
  for _, path in ipairs(index.files(root)) do
    local lines = fs.read_lines(path) or {}
    local total, in_fm = 0, lines[1] == "---"
    local code = require("logpose.markdown").code_rows(lines) -- `#tags` in code are code
    for i, line in ipairs(lines) do
      local n
      if in_fm and i > 1 and line == "---" then
        in_fm = false
      elseif in_fm and line:match("^tags:") then
        lines[i], n = replace_fm_tags(line, old, new)
        total = total + n
      elseif not in_fm and not code[i] then
        lines[i], n = M.replace_tag(line, old, new)
        total = total + n
      end
    end
    if total > 0 then
      table.insert(changes, { path = path, content = table.concat(lines, "\n"), count = total })
    end
  end
  return changes
end

--- What to rewrite when the note or folder `old` moves to `new` (absolute paths; a folder ends
--- with "/"): `link_base`-relative paths for wiki links, and, for a note whose name is unique in
--- the journal, short `[[name]]` links. Markdown links are worked out from `abs`.
---@param root string
---@param old string
---@param new string
---@param files? string[] the journal's files (`index.files`), when the caller has them already
---@return logpose.LinkPair
function M.link_pair(root, old, new, files)
  local link = require("logpose.link")
  local is_dir = old:sub(-1) == "/"
  local function rel(from, path)
    local r = link.relpath(from, is_dir and path:sub(1, -2) or path):gsub("%.md$", "")
    return is_dir and (r .. "/") or r
  end
  local base = fs.join(root, config.get().link_base)
  local pair = { rel(root, old), rel(root, new), wiki = { rel(base, old), rel(base, new) }, abs = { old, new } }
  if not is_dir then
    local stem = vim.fn.fnamemodify(old, ":t:r")
    local same = 0
    for _, f in ipairs(files or index.files(root)) do
      same = same + (vim.fn.fnamemodify(f, ":t:r"):lower() == stem:lower() and 1 or 0)
    end
    if same == 1 then
      pair.short = { stem, vim.fn.fnamemodify(new, ":t:r") }
    end
  end
  return pair
end

---@class logpose.LinkPair
---@field [1] string old, journal-relative (no ".md"; a folder ends with "/")
---@field [2] string new
---@field wiki? string[] { old, new } relative to `link_base`
---@field short? string[] { old, new } file names, for `[[name]]` links
---@field abs string[] { old, new } absolute (a folder ends with "/")

--- Where `path` (absolute) ends up when the notes and folders of `pairs` move: itself if it stays.
---@param path string
---@param pairs logpose.LinkPair[]
---@return string
function M.moved_path(path, pairs)
  for _, pair in ipairs(pairs) do
    local old, new = pair.abs[1], pair.abs[2]
    if old:sub(-1) == "/" then
      if vim.startswith(path, old) then
        return new .. path:sub(#old + 1)
      elseif path == old:sub(1, -2) then
        return new:sub(1, -2)
      end
    elseif path == old then
      return new
    end
  end
  return path
end

--- `rel` (a relative path, `..` and all) from the folder `dir`, as an absolute path.
---@param dir string
---@param rel string
---@return string
local function resolve(dir, rel)
  local out = vim.split(dir, "/", { trimempty = true })
  for part in rel:gmatch("[^/]+") do
    if part == ".." then
      table.remove(out)
    elseif part ~= "." then
      table.insert(out, part)
    end
  end
  return "/" .. table.concat(out, "/")
end

--- The markdown links of `line`, written in `file`, pointed again after the moves: each one's
--- target, found from where `file` is, at its new place, written from where `file` will be. So
--- links to a moved note, links in a moved note and links between notes moving together all
--- keep working. The label, `#anchor`, title and `<…>` are kept; URLs and absolute paths left alone.
---@param line string
---@param pairs logpose.LinkPair[]
---@param file string
---@return string line, integer changed links rewritten
local function rewrite_markdown(line, pairs, file)
  local from_dir = vim.fs.dirname(file)
  local to_dir = vim.fs.dirname(M.moved_path(file, pairs))
  local n = 0
  line = line:gsub("(%]%()(.-)(%))", function(open, dest, close)
    local angled, path, rest = false, nil, nil
    if dest:sub(1, 1) == "<" then
      local e = dest:find(">", 2, true)
      if not e then
        return nil
      end
      angled, path, rest = true, dest:sub(2, e - 1), dest:sub(e + 1)
    else
      path, rest = dest:match("^(%S*)(.*)$")
    end
    local anchor = path:match("#.*$") or ""
    path = path:sub(1, #path - #anchor)
    if path == "" or path:match("^%a[%w+.-]*:") or path:match("^[/~]") then
      return nil -- a heading of this note, a URL or an absolute path: a move doesn't change it
    end
    local encoded = path:find("%%%x%x") ~= nil
    local plain = path:gsub("%%(%x%x)", function(h)
      return string.char(tonumber(h, 16))
    end)
    local target = resolve(from_dir, plain)
    local moved = M.moved_path(target, pairs)
    if moved == target and to_dir == from_dir then
      return nil
    end
    local new = require("logpose.link").relpath(to_dir, moved)
    if new == plain then
      return nil
    end
    n = n + 1
    if encoded then
      new = new:gsub(" ", "%%20")
    elseif angled or new:find("[%s()<>]") then
      new = "<" .. new .. ">"
    end
    return open .. new .. anchor .. rest .. close
  end)
  return line, n
end

--- Point links at moved notes and folders (pairs from `link_pair`). A note's path must end
--- there, so projects/acme doesn't match projects/acme-api. Wiki links are rewritten by their
--- paths; markdown links, which are relative to the note they're in, need `file`: the note
--- `line` is in, where it is now (it may be moving too).
---@param line string
---@param pairs logpose.LinkPair[]
---@param file string
---@return string line, integer changed wiki pairs matched and markdown links rewritten
function M.rewrite_links(line, pairs, file)
  local n = 0
  for _, pair in ipairs(pairs) do
    local tail = pair[1]:sub(-1) == "/" and "()" or "([|%]%.#)>])"
    local function wiki(from, to)
      return function(s)
        return s:gsub("%[%[" .. vim.pesc(from) .. tail, function(t)
          return "[[" .. to .. (type(t) == "string" and t or "")
        end)
      end
    end
    local before = line
    line = wiki((pair.wiki or pair)[1], (pair.wiki or pair)[2])(line)
    if pair.short then
      line = wiki(pair.short[1], pair.short[2])(line)
    end
    if line ~= before then
      n = n + 1
    end
  end
  local m
  line, m = rewrite_markdown(line, pairs, file)
  return line, n + m
end

--- Plan a project rename: frontmatter `project:`, #tags, the meeting folder, the project page
--- and its folder of docs, and links pointing into them.
---@param root string
---@param old string
---@param new string
---@return logpose.Change[]
---@param opts? { merge?: boolean } merge into an existing project instead of renaming
function M.plan_project(root, old, new, opts)
  local merge = opts and opts.merge
  local project = require("logpose.project")
  old, new = project.normalize(old) or old, project.normalize(new)
  if not new then
    error("logpose: invalid new project name", 0)
  end
  if old == new then
    error("logpose: that's the same project", 0)
  end
  local link = require("logpose.link")
  local moves = {}
  local meetings_old = fs.join(config.path("meetings", root), old)
  local meetings_new = fs.join(config.path("meetings", root), new)
  local page_old = project.page_path(root, old)
  local page_new = project.pages(root)[new] and project.page_path(root, new)
    or fs.join(vim.fs.dirname(page_old), new .. ".md") -- an archived one stays in the archive
  local rel_prefixes = {}
  local merged_dirs = {} -- folders emptied by a merge, removed after the moves
  -- When merging into a project that has a page, the old page stays (archived, pointing at
  -- the new one) so links to it keep working.
  local keep_page = merge and fs.exists(page_old) and fs.exists(page_new) and page_old or nil
  -- A project's folder (its meetings, its docs) moves; merged into one that has one, what's in
  -- it moves into that.
  local function plan_folder(from_dir, to_dir, files_only)
    if not fs.is_dir(from_dir) then
      return
    end
    if fs.exists(to_dir) and not merge then
      error(("logpose: %s already exists (merge-project combines two projects)"):format(link.relpath(root, to_dir)), 0)
    end
    if fs.exists(to_dir) then
      table.insert(merged_dirs, from_dir)
      for entry, kind in vim.fs.dir(from_dir) do
        if kind == "file" or not files_only then
          local to = fs.join(to_dir, entry)
          if fs.exists(to) then
            error(("logpose: both projects have %s"):format(link.relpath(root, to)), 0)
          end
          moves[fs.join(from_dir, entry)] = to
        end
      end
    else
      moves[from_dir] = to_dir
    end
    table.insert(rel_prefixes, M.link_pair(root, from_dir .. "/", to_dir .. "/"))
  end
  if config.get().meeting_subdir:find("{project}", 1, true) then
    plan_folder(meetings_old, meetings_new, true)
  end
  local docs = require("logpose.notes.doc")
  local docs_old = docs.dir(root, old)
  local docs_new = project.pages(root)[new] and docs.dir(root, new) or fs.join(vim.fs.dirname(docs_old), new)
  plan_folder(docs_old, docs_new, false)
  if fs.exists(page_old) and not keep_page then
    if fs.exists(page_new) then
      error(
        ("logpose: %s already exists (merge-project combines two projects)"):format(link.relpath(root, page_new)),
        0
      )
    end
    moves[page_old] = page_new
    table.insert(rel_prefixes, M.link_pair(root, page_old, page_new))
  end

  local changes = {}
  for _, path in ipairs(index.files(root)) do
    local lines = fs.read_lines(path) or {}
    local total, in_fm = 0, lines[1] == "---"
    local code = require("logpose.markdown").code_rows(lines) -- `#tags` in code are code
    local kept = path == keep_page
    if kept and in_fm then
      -- the old page: archived and pointing at the project it was merged into
      local close
      for j = 2, #lines do
        if lines[j] == "---" then
          close = j
          break
        end
      end
      for j = (close or 1) - 1, 2, -1 do
        if lines[j]:match("^archived:") or lines[j]:match("^merged_into:") then
          table.remove(lines, j)
          close = close - 1
        end
      end
      if close then
        table.insert(lines, close, "merged_into: " .. new)
        table.insert(lines, close, "archived: true")
        total = 2
      end
    end
    for i, line in ipairs(lines) do
      local n = 0
      if in_fm and i > 1 and line == "---" then
        in_fm = false
      elseif in_fm and kept and (line:match("^project:") or line:match("^tags:")) then
        n = 0 -- the old page keeps its name
      elseif in_fm and line:match("^project:%s*") then
        if vim.trim(line:gsub("^project:%s*", "")):lower() == old then
          lines[i], n = "project: " .. new, 1
        end
      elseif in_fm and line:match("^tags:") then
        lines[i], n = replace_fm_tags(line, old, new)
      elseif in_fm and line:match("^series:%s*" .. vim.pesc(old) .. "/") then
        lines[i], n = line:gsub("^(series:%s*)" .. vim.pesc(old) .. "/", "%1" .. new .. "/"), 1
      elseif in_fm and i > 1 then
        lines[i], n = M.rewrite_links(line, rel_prefixes, path) -- previous:/next: and other links
      elseif not in_fm and not code[i] then
        lines[i], n = M.replace_tag(line, old, new)
        -- Links into the moved folder / page, and the moved notes' own links.
        local moved
        lines[i], moved = M.rewrite_links(lines[i], rel_prefixes, path)
        n = n + moved
      end
      total = total + n
    end
    if total > 0 then
      table.insert(changes, { path = path, content = table.concat(lines, "\n"), count = total })
    end
  end
  for from, to in pairs(moves) do
    table.insert(changes, { path = from, move_to = to, count = 0 })
  end
  for _, dir in ipairs(merged_dirs) do
    table.insert(changes, { path = dir, rmdir = true, count = 0 })
  end
  table.sort(changes, function(a, b)
    return a.path < b.path
  end)
  return changes
end

--- Apply a plan: content changes first (atomic writes), then moves. It's one change for
--- `:Logpose undo`, called `label` (unless it's part of a bigger one, `undo.batch`).
---@param changes logpose.Change[]
---@param label? string
function M.apply(changes, label)
  return require("logpose.undo").batch(label or "Change", function()
    M._apply(changes)
  end)
end

--- `apply`'s work: each write and move recorded for `:Logpose undo`.
---@param changes table[]
function M._apply(changes)
  local undo = require("logpose.undo")
  local paths, followers = {}, {}
  for _, c in ipairs(changes) do
    if c.content then
      table.insert(paths, c.path)
    end
    if c.move_to then
      for _, b in ipairs(fs.bufs_under(c.path)) do
        table.insert(paths, vim.api.nvim_buf_get_name(b.buf))
        table.insert(followers, { buf = b.buf, to = c.move_to .. b.rest })
      end
    end
  end
  local ok, err = fs.check_writable(paths)
  if not ok then
    error(err, 0)
  end
  for _, c in ipairs(changes) do
    if c.content then
      local wrote, werr = undo.write(c.path, c.content, { raw = c.raw })
      if not wrote then
        error(werr, 0)
      end
    end
  end
  for _, c in ipairs(changes) do
    if c.move_to then
      local moved, merr = undo.move(c.path, c.move_to)
      if not moved then
        error(("logpose: cannot move %s: %s"):format(c.path, merr), 0)
      end
    end
  end
  -- Buffers showing moved files follow them, so a later `:w` doesn't bring the old file back.
  local errmsg = vim.v.errmsg
  for _, f in ipairs(followers) do
    vim.api.nvim_buf_call(f.buf, function()
      vim.cmd("silent! file " .. vim.fn.fnameescape(f.to))
      vim.cmd("silent! edit!")
    end)
  end
  vim.v.errmsg = errmsg -- what a filetype plugin's silenced unmapping left there isn't ours
  for _, c in ipairs(changes) do
    if c.rmdir then
      (vim.uv or vim.loop).fs_rmdir(c.path) -- only succeeds when it's empty
    end
  end
  index.clear_cache()
end

--- Show the plan and apply it once confirmed (`bang`: right away).
---@param root string
---@param changes logpose.Change[]
---@param title string
---@param bang boolean
---@param after? fun()
function M.confirm_and_apply(root, changes, title, bang, after)
  if #changes == 0 then
    require("logpose.util.ui").notify("logpose: nothing to change", vim.log.levels.INFO)
    return
  end
  local rel = require("logpose.link").relpath
  local function done()
    require("logpose.undo").batch(title, function()
      M.apply(changes)
      if after then
        after()
      end
    end)
    require("logpose.util.ui").notify(
      ("logpose: %s: updated %d file%s · :Logpose undo reverts it"):format(
        title,
        #changes,
        #changes == 1 and "" or "s"
      ),
      vim.log.levels.INFO
    )
  end
  if bang then
    return done()
  end
  local lines = { title, "" }
  for _, c in ipairs(changes) do
    if c.rmdir then
      table.insert(lines, ("  remove the empty folder %s/"):format(rel(root, c.path)))
    elseif c.move_to then
      table.insert(lines, ("  move %s → %s"):format(rel(root, c.path), rel(root, c.move_to)))
    else
      table.insert(lines, ("  %s (%d change%s)"):format(rel(root, c.path), c.count, c.count == 1 and "" or "s"))
    end
  end
  local win = ui.scratch(lines, { height = math.min(#lines, 20) })
  vim.ui.select(
    { "Apply", "Cancel" },
    { prompt = title .. "?" },
    ui.safely(function(choice)
      if vim.api.nvim_win_is_valid(win) then
        vim.api.nvim_win_close(win, true)
      end
      if choice == "Apply" then
        done()
      else
        require("logpose.util.ui").notify("logpose: cancelled", vim.log.levels.INFO)
      end
    end)
  )
end

---@param opts logpose.CommandOpts
---@return string old, string new
local function two_args(opts, usage)
  if #opts.args ~= 2 then
    error("logpose: usage :Logpose " .. usage, 0)
  end
  return opts.args[1], opts.args[2]
end

---@param opts logpose.CommandOpts
function M.rename_tag_command(opts)
  local old, new = two_args(opts, "rename-tag[!] old new")
  if not new:gsub("^#", ""):match("^" .. require("logpose.util.text").TAG .. "$") then
    error(("logpose: invalid tag %q"):format(new), 0)
  end
  config.with_root(ui.safely(function(root)
    M.confirm_and_apply(
      root,
      M.plan_tag(root, old, new),
      ("Rename #%s → #%s"):format(norm(old), norm(new)),
      opts.bang
    )
  end))
end

--- Rename `old` to `new`, or with `merge` fold `old` into the existing project `new`.
---@param old string
---@param new string
---@param opts { bang?: boolean, merge?: boolean, after?: fun() }
function M.move_project(old, new, opts)
  config.with_root(ui.safely(function(root)
    local project = require("logpose.project")
    local o, n = project.normalize(old) or old, project.normalize(new) or new
    M.confirm_and_apply(
      root,
      M.plan_project(root, old, new, { merge = opts.merge }),
      (opts.merge and "Merge project %s into %s" or "Rename project %s → %s"):format(o, n),
      opts.bang,
      function()
        if require("logpose.state").get("project") == o then
          require("logpose.state").set("project", n)
        end
        for dir, name in pairs(config.get().projects.paths) do
          if project.normalize(name) == o then
            require("logpose.util.ui").notify(
              ("logpose: update projects.paths[%q] = %q in your config"):format(dir, n),
              vim.log.levels.WARN
            )
          end
        end
        project.changed()
        if opts.after then
          opts.after()
        end
      end
    )
  end))
end

---@param opts logpose.CommandOpts
function M.rename_project_command(opts)
  local old, new = two_args(opts, "rename-project[!] old new")
  M.move_project(old, new, { bang = opts.bang })
end

---@param opts logpose.CommandOpts
function M.merge_project_command(opts)
  local old, new = two_args(opts, "merge-project[!] from into")
  M.move_project(old, new, { bang = opts.bang, merge = true })
end

function M.complete_tags(_, args)
  if #args > 0 then
    return {}
  end
  local root = config.resolve_root()
  if not root then
    return {}
  end
  return vim.tbl_map(function(c)
    return c.tag
  end, index.tag_counts(index.build(root)))
end

function M.complete_projects(_, args)
  if #args > 1 then
    return {}
  end
  local root = config.resolve_root()
  return root and require("logpose.search").projects(root, index.build(root)) or {}
end

return M
