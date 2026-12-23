--- Filesystem helpers. Every write in logpose goes through `write_file`:
--- it refuses to touch files with unsaved buffer changes, writes atomically
--- (temp file + rename) and reloads clean buffers showing the file.
local M = {}

local uv = vim.uv or vim.loop

---@param ... string
---@return string
function M.join(...)
  return vim.fs.joinpath(...)
end

---@param path string
---@return string
function M.normalize(path)
  return vim.fs.normalize(vim.fn.fnamemodify(vim.fn.expand(path), ":p"))
end

---@param path string
---@return boolean
function M.exists(path)
  return uv.fs_stat(path) ~= nil
end

---@param path string
---@return boolean
function M.is_dir(path)
  local st = uv.fs_stat(path)
  return st ~= nil and st.type == "directory"
end

---@param dir string
function M.mkdir_p(dir)
  if not M.is_dir(dir) then
    vim.fn.mkdir(dir, "p")
  end
end

--- Read a whole file, with CRLF line endings turned into "\n". Returns nil, err if it can't
--- be read.
---@param path string
---@return string? content, string? err
function M.read_file(path)
  local f, err = io.open(path, "rb")
  if not f then
    return nil, err
  end
  local content = f:read("*a")
  f:close()
  return (content:gsub("\r\n", "\n"))
end

--- Read a file as lines (split on "\n"; a trailing newline yields a final "").
---@param path string
---@return string[]? lines, string? err
function M.read_lines(path)
  local content, err = M.read_file(path)
  if not content then
    return nil, err
  end
  return vim.split(content, "\n", { plain = true })
end

--- The first of `name()`, `name(2)`, `name(3)`… that is free or already holds the note titled
--- `title` (or one without a title), so two titles with the same slug get two files.
---@param title string
---@param name fun(n?: integer): string
---@return string
function M.titled_path(title, name)
  local path, n = name(), 2
  while M.exists(path) do
    local fm = require("logpose.index").frontmatter(M.read_lines(path) or {})
    if type(fm.title) ~= "string" or vim.trim(fm.title):lower() == vim.trim(title):lower() then
      return path
    end
    path, n = name(n), n + 1
  end
  return path
end

--- Absolute path with symlinks resolved, for comparing paths.
---@param path string
---@return string
function M.canonical(path)
  local abs = M.normalize(path)
  local real = uv.fs_realpath(abs)
  if real then
    return real
  end
  -- not there (yet): its folder's real path, so a new note compares like the notes beside it
  local dir = uv.fs_realpath(vim.fs.dirname(abs))
  return dir and M.join(dir, vim.fs.basename(abs)) or abs
end
local canonical = M.canonical

--- Is `path` inside the folder `dir` (symlinks resolved on both)?
---@param path string
---@param dir string
---@return boolean
function M.inside(path, dir)
  return vim.startswith(canonical(path), canonical(dir) .. "/")
end

--- `path` written from `root`, when it's inside that folder: a note opened by its real path in a
--- journal set up through a symlink (or the other way round) then reads like the journal's own
--- files, as the index, links and file types spell them. Nil when it's outside the journal.
---@param path string
---@param root string
---@return string?
function M.in_root(path, root)
  local p = M.normalize(path)
  local r = (M.normalize(root):gsub("/+$", ""))
  if vim.startswith(p, r .. "/") then
    return p
  end
  local real_p, real_r = canonical(p), canonical(r)
  if vim.startswith(real_p, real_r .. "/") then
    return r .. real_p:sub(#real_r + 1)
  end
  return nil
end

--- Loaded buffer showing `path`, if any.
---@param path string
---@return integer?
function M.find_buf(path)
  local target = canonical(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      local name = vim.api.nvim_buf_get_name(buf)
      if name ~= "" and canonical(name) == target then
        return buf
      end
    end
  end
  return nil
end

--- Buffers with unsaved changes, by canonical path (look one up with `M.canonical(path)`). One
--- scan for many lookups: `find_buf` scans every buffer each time.
---@return table<string, integer>
function M.modified_bufs()
  local out = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if name ~= "" and vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].modified then
      out[canonical(name)] = buf
    end
  end
  return out
end

--- Loaded buffers showing `path` or a file under it: list of { buf, rest }, where `rest` is
--- the name past `path` ("" for `path` itself, "/x.md" under a folder).
---@param path string
---@return { buf: integer, rest: string }[]
function M.bufs_under(path)
  local target = canonical(path)
  local out = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    if vim.api.nvim_buf_is_loaded(buf) and name ~= "" then
      name = canonical(name)
      if name == target or vim.startswith(name, target .. "/") then
        table.insert(out, { buf = buf, rest = name:sub(#target + 1) })
      end
    end
  end
  return out
end

--- Check that none of `paths` has unsaved changes in a buffer.
---@param paths string[]
---@return boolean ok, string? err
function M.check_writable(paths)
  for _, path in ipairs(paths) do
    local buf = M.find_buf(path)
    if buf and vim.bo[buf].modified then
      return false,
        require("logpose.util.ui").unsaved(
          { path },
          ("logpose: %s has unsaved changes; save or discard them first"):format(vim.fn.fnamemodify(path, ":~"))
        )
    end
  end
  return true
end

--- Reload a clean buffer showing `path` so it reflects what's on disk.
---@param path string
function M.reload(path)
  local buf = M.find_buf(path)
  if buf and not vim.bo[buf].modified then
    local errmsg = vim.v.errmsg
    vim.api.nvim_buf_call(buf, function()
      vim.cmd("silent! edit")
    end)
    vim.v.errmsg = errmsg -- a filetype plugin's silenced unmapping on reload isn't an error
  end
end

--- Atomically write `content` to `path`, creating parent directories.
--- Refuses (returns false, err) if a buffer showing `path` has unsaved changes.
---@param path string
---@param content string
---@param opts? { tidy?: boolean, raw?: boolean }  tidy: normalize blank lines for markdownlint;
---  raw: write exactly `content` (no `modified:` bump), e.g. to restore a file
---@return boolean ok, string? err
function M.write_file(path, content, opts)
  if opts and opts.tidy then
    local lines = vim.split(content, "\n", { plain = true })
    content = table.concat(require("logpose.markdown").tidy(lines), "\n") .. "\n"
  end
  if path:sub(-3) == ".md" and not (opts and opts.raw) then
    content = require("logpose.timestamps").touch_text(content) -- bump `modified:`
  end
  local ok, err = M.check_writable({ path })
  if not ok then
    return false, err
  end
  path = uv.fs_realpath(path) or path -- through a symlink: replace its target, not the link
  M.mkdir_p(vim.fs.dirname(path))

  local tmp = ("%s.logpose-%d-%d.tmp"):format(path, uv.os_getpid(), uv.hrtime())
  local f, open_err = io.open(tmp, "wb")
  if not f then
    return false, ("logpose: cannot write %s: %s"):format(path, open_err)
  end
  local wrote, write_err = f:write(content)
  local closed, close_err = f:close() -- a full disk often only fails here, when the buffer flushes
  wrote, write_err = wrote and closed, write_err or close_err
  if not wrote then
    os.remove(tmp)
    return false, ("logpose: cannot write %s: %s"):format(path, write_err)
  end

  -- Keep the original file's permissions.
  local st = uv.fs_stat(path)
  if st then
    uv.fs_chmod(tmp, st.mode % 4096)
  end

  local renamed, rename_err = uv.fs_rename(tmp, path)
  if not renamed then
    os.remove(tmp)
    return false, ("logpose: cannot replace %s: %s"):format(path, rename_err)
  end

  M.reload(path)
  -- Every write logpose makes goes through here: let the index know (only if it's loaded).
  local index = package.loaded["logpose.index"]
  if type(index) == "table" then
    index.clear_cache()
  end
  return true
end

--- The lines `update_lines` edits: an unsaved buffer's, else the file's (without the final "").
--- Read rows from here before editing them, so they point at the same lines.
---@param path string
---@return string[]? lines, string? err
function M.current_lines(path)
  local buf = M.find_buf(path)
  if buf and vim.bo[buf].modified then
    return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  end
  local lines, err = M.read_lines(path)
  if lines and lines[#lines] == "" then
    table.remove(lines)
  end
  return lines, err
end

--- Apply `transform(lines) -> new_lines|nil` to a file (lines without trailing newline).
--- If a buffer showing the file has unsaved changes, the buffer is edited instead and left
--- unsaved, so nothing the user typed is lost.
---@param path string
---@param transform fun(lines: string[]): string[]?
---@param opts? { tidy?: boolean, raw?: boolean }  tidy: normalize blank lines for markdownlint
---  (markdown.tidy); raw: leave `modified:` as it is
---@return boolean ok, string? err, "file"|"buffer"|nil changed
function M.update_lines(path, transform, opts)
  local tidy = opts and opts.tidy
  local buf = M.find_buf(path)
  if buf and vim.bo[buf].modified then
    local new = transform(vim.api.nvim_buf_get_lines(buf, 0, -1, false))
    if not new then
      return true, nil, nil
    end
    if tidy then
      new = require("logpose.markdown").tidy(new)
    end
    if not (opts and opts.raw) then
      new = require("logpose.timestamps").touch(new)
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, new)
    return true, nil, "buffer"
  end
  local lines, read_err = M.current_lines(path)
  if not lines then
    return false, ("logpose: cannot read %s: %s"):format(path, read_err)
  end
  local new = transform(lines)
  if not new then
    return true, nil, nil
  end
  local ok, err = M.write_file(path, table.concat(new, "\n") .. "\n", { tidy = tidy, raw = opts and opts.raw })
  if not ok then
    return false, err
  end
  return true, nil, "file"
end

return M
