--- Text helpers.
local M = {}

-- What #tags and @mentions are made of: letters, digits, `_` and any non-ASCII byte, so
-- accented words (`#reunión`, `@José`) count whole. Patterns for `gmatch`/`gsub`.
local W = "%w_\128-\255"
M.TAG = "[" .. W .. "][" .. W .. "%-/]*"
M.HANDLE = "[" .. W .. "][" .. W .. "%.%-]*"
M.TAG_CHARS = "[" .. W .. "%-/]"
M.HANDLE_CHARS = "[" .. W .. "%.%-]"

-- Latin accented letters -> ASCII. Keys are UTF-8 byte sequences.
local TRANSLIT = {}
do
  local groups = {
    a = "áàäâãå",
    e = "éèëê",
    i = "íìïî",
    o = "óòöôõø",
    u = "úùüû",
    n = "ñ",
    c = "ç",
    y = "ýÿ",
    A = "ÁÀÄÂÃÅ",
    E = "ÉÈËÊ",
    I = "ÍÌÏÎ",
    O = "ÓÒÖÔÕØ",
    U = "ÚÙÜÛ",
    N = "Ñ",
    C = "Ç",
    Y = "Ý",
  }
  for ascii, chars in pairs(groups) do
    for ch in chars:gmatch("[\192-\244][\128-\191]*") do
      TRANSLIT[ch] = ascii
    end
  end
end

--- Lowercase, without accents: what matching compares. Other non-ASCII stays as it is.
---@param s string
---@return string
function M.plain(s)
  return (s:gsub("[\192-\244][\128-\191]*", TRANSLIT):lower())
end

---@param s string
---@return string
function M.trim(s)
  return (s:match("^%s*(.-)%s*$"))
end

--- Replace accented Latin letters with ASCII; other non-ASCII characters become spaces.
---@param s string
---@return string
function M.transliterate(s)
  return (s:gsub("[\192-\244][\128-\191]*", function(ch)
    return TRANSLIT[ch] or " "
  end))
end

--- `s` when it's a non-empty string, else nil (form and frontmatter values).
---@param s any
---@return string?
function M.nonempty(s)
  return type(s) == "string" and s ~= "" and s or nil
end

--- Filename-safe slug: `"Reunión de planeación"` -> `"reunion-de-planeacion"`.
--- May return `""`; callers supply a fallback.
---@param s string
---@return string
function M.slugify(s)
  local slug = M.transliterate(s):lower():gsub("[^a-z0-9]+", "-"):gsub("^%-+", ""):gsub("%-+$", "")
  return slug
end

--- Edits between two words (a swap of two letters counts as one).
---@param a string
---@param b string
---@return integer
function M.distance(a, b)
  local d = {}
  for i = 0, #a do
    d[i] = { [0] = i }
  end
  for j = 0, #b do
    d[0][j] = j
  end
  for i = 1, #a do
    for j = 1, #b do
      local cost = a:sub(i, i) == b:sub(j, j) and 0 or 1
      d[i][j] = math.min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
      if i > 1 and j > 1 and a:sub(i, i) == b:sub(j - 1, j - 1) and a:sub(i - 1, i - 1) == b:sub(j, j) then
        d[i][j] = math.min(d[i][j], d[i - 2][j - 2] + 1)
      end
    end
  end
  return d[#a][#b]
end

--- The candidate closest to `word` (a typo of it: one edit away for short words, two for
--- longer ones; case and accents ignored), or nil. `candidates` may be strings, or
--- { key = compared, value = returned } pairs.
---@param word string
---@param candidates (string|{ key: string, value: string })[]
---@return string?
function M.closest(word, candidates)
  local w = M.transliterate(word):lower()
  local best, best_d = nil, #w <= 4 and 1 or 2
  for _, c in ipairs(candidates) do
    local key, value = c, c
    if type(c) == "table" then
      key, value = c.key, c.value
    end
    local d = M.distance(w, M.transliterate(key):lower())
    if d <= best_d and (not best or d < best_d) then
      best, best_d = value, d
      if d == 0 then
        break
      end
    end
  end
  return best
end

--- ": did you mean x?" when a candidate is close to `word`, else "".
---@param word string
---@param candidates (string|{ key: string, value: string })[]
---@return string
function M.did_you_mean(word, candidates)
  local c = M.closest(word, candidates)
  return c and (": did you mean %s?"):format(c) or ""
end

--- Substitute `{name}` variables. Unknown variables are left as they are.
--- Uses a function replacement, so `%` in values is safe.
---@param s string
---@param vars table<string, any>
---@return string
function M.substitute(s, vars)
  return (
    s:gsub("{([%w_]+)}", function(key)
      local v = vars[key]
      if v == nil then
        return nil -- keep the original text
      end
      return tostring(v)
    end)
  )
end

return M
