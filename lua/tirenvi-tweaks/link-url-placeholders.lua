-- Link URLs in table cells are swapped for short ids (`[docs](‡3)`) in the grid view: a hidden URL
-- still takes room on the line (Neovim wraps by raw width), so a long one would break the table.
-- The real URLs (with any title) go back whenever tirenvi converts the buffer to Markdown.
-- The cursor keeps its place; in Insert mode its row is left alone (a URL may be half typed).
-- Wiring into tirenvi: markdown-conversion-hooks.lua.
local M = {}

local api = vim.api
local grid = require("tirenvi-tweaks.grid-layout-and-cursor")
local store = require("tirenvi-tweaks.link-url-store")

local MARK = "‡" -- placeholder prefix: not something people type
M.MARK = MARK

-- `](‡N)` placeholders this buffer knows about (an unknown one is plain text, kept as a URL).
local function known_id(buf, inner)
  local id = inner:match("^" .. MARK .. "(%d+)$")
  return id and store.url(buf, tonumber(id)) and tonumber(id) or nil
end

-- Byte ranges (0-based, end exclusive) of what is between `(` and `)` of every inline link and
-- image on a grid line: destination plus title. Each cell is parsed on its own, so links inside
-- code spans or escaped are not touched.
function M.find_links(line)
  local found = {}
  if not line:find("](", 1, true) then
    return found
  end
  local mk = grid.marks()
  local seg_start, byte = 0, 0
  local function parse(seg_end)
    local text = line:sub(seg_start + 1, seg_end)
    if text:find("](", 1, true) then
      local ok, parser = pcall(vim.treesitter.get_string_parser, text, "markdown_inline")
      local root = ok and parser:parse()[1]:root()
      local function walk(node)
        for child in node:iter_children() do
          local kind = child:type()
          if kind == "inline_link" or kind == "image" then
            local open, close
            for c in child:iter_children() do
              open = open or (c:type() == "(" and c) or nil
              close = c:type() == ")" and c or close
            end
            if open and close then
              local _, _, _, from = open:range()
              local _, to = close:range()
              found[#found + 1] = { seg_start + from, seg_start + to }
            end
          else
            walk(child)
          end
        end
      end
      if root then
        walk(root)
      end
    end
  end
  for _, ch in ipairs(vim.fn.split(line, [[\zs]])) do
    if ch == mk.pipe or ch == mk.pipec then
      parse(byte)
      seg_start = byte + #ch
    end
    byte = byte + #ch
  end
  parse(byte)
  return found
end

-- A grid line still holding a full link URL (worth shortening).
function M.has_long_link(line, buf)
  for _, r in ipairs(M.find_links(line)) do
    local inner = line:sub(r[1] + 1, r[2])
    if #inner > #MARK + 2 and not known_id(buf or 0, inner) then
      return true
    end
  end
  return false
end

-- Cursor column after the edits on its row: shifted left by every shortened URL before it,
-- or moved to the start of a URL it was inside.
local function shifted_col(edits, row0, col)
  local new = col
  for _, e in ipairs(edits) do
    if e[1] == row0 and e[2] < col then
      new = new - (math.min(e[3], col) - e[2]) + (e[3] <= col and #e[4] or 0)
    end
  end
  return new
end

-- Change the buffer without an undo step of its own, and keep an unmodified buffer unmodified.
local function apply(buf, edits)
  local win = api.nvim_get_current_win()
  local cursor = api.nvim_win_get_buf(win) == buf and api.nvim_win_get_cursor(win) or nil
  local modified, undolevels = vim.bo[buf].modified, vim.bo[buf].undolevels
  if vim.fn.undotree(buf).seq_last == 0 then
    vim.bo[buf].undolevels = -1
  else
    api.nvim_buf_call(buf, function()
      pcall(vim.cmd, "undojoin")
    end)
  end
  for i = #edits, 1, -1 do -- right to left: earlier columns stay valid
    local e = edits[i]
    api.nvim_buf_set_text(buf, e[1], e[2], e[1], e[3], { e[4] })
  end
  vim.bo[buf].undolevels = undolevels
  if cursor then
    pcall(api.nvim_win_set_cursor, win, { cursor[1], shifted_col(edits, cursor[1] - 1, cursor[2]) })
  end
  if not modified then
    vim.bo[buf].modified = false
  end
end

-- After undo/redo a shortening can't join the restored state's undo step, so it would add a new
-- one: redo is lost and the next `u` only undoes the shortening. Leave URLs full while the user
-- walks the undo tree; the next real change (seq_last grows) shortens them again.
local function walking_undo(buf)
  local ut, prev = vim.fn.undotree(buf), vim.b[buf].tirenvi_links_undo
  local walking = prev ~= nil and ut.seq_last == prev[2] and (prev[3] or ut.seq_cur ~= prev[1])
  vim.b[buf].tirenvi_links_undo = { ut.seq_cur, ut.seq_last, walking }
  return walking
end

local function remember_undo(buf)
  local ut = vim.fn.undotree(buf)
  vim.b[buf].tirenvi_links_undo = { ut.seq_cur, ut.seq_last, false }
end

-- Replace every full URL on grid lines (not on the cursor row while in Insert mode).
function M.shorten(buf)
  if not api.nvim_buf_is_valid(buf) or not grid.is_tirbuf(buf) or walking_undo(buf) then
    return
  end
  local insert = vim.fn.mode() == "i" and api.nvim_get_current_buf() == buf
  local skip_row = insert and api.nvim_win_get_cursor(0)[1] or nil
  local edits = {}
  for row, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
    if row ~= skip_row and grid.is_grid(line) then
      for _, r in ipairs(M.find_links(line)) do
        local inner = line:sub(r[1] + 1, r[2])
        if #inner > #MARK + 2 and not known_id(buf, inner) then
          local id = store.add(buf, inner)
          edits[#edits + 1] = { row - 1, r[1], r[2], MARK .. id }
        end
      end
    end
  end
  if #edits > 0 then
    apply(buf, edits)
    remember_undo(buf)
  end
end

-- Put the real URLs back into lines converted to Markdown (or yanked). Returns the lines and
-- how many `](‡N)` had no known URL (left as typed).
function M.restore(buf, lines)
  local unknown = 0
  for i, line in ipairs(lines) do
    lines[i] = line:gsub("%]%(" .. MARK .. "(%d+)%)", function(id)
      local inner = store.url(buf, tonumber(id))
      unknown = unknown + (inner and 0 or 1)
      return inner and "](" .. inner .. ")" or nil
    end)
  end
  return lines, unknown
end

-- The real destination for a URL `gx` found (`‡N`), without the title or `<>`.
function M.resolve(buf, url)
  local id = known_id(buf, url)
  if not id then
    return url
  end
  local inner = vim.trim(store.url(buf, id))
  return inner:match("^<([^>]*)>") or inner:match("^%S+")
end

M.forget = store.forget

return M
