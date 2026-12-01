-- Keep the cursor on the same text across `:Tir toggle` (grid view <-> plain Markdown).
-- tirenvi keeps the raw row/byte, which points elsewhere once rows wrap. Here a position is
-- (table #k, row #r, cell #f, visible chars before the cursor) inside a table, or (non-table
-- line #n, byte) outside one. Visible chars are compared because link URLs differ between
-- views (`‡3` placeholder vs real URL) while the link text does not.
local M = {}

local api = vim.api
local grid = require("tirenvi-tweaks.grid-layout-and-cursor")
local visible = require("tirenvi-tweaks.markdown-visible-width")

local function is_flat_table(line)
  return line ~= nil and line:match("^%s*|") ~= nil
end

local function table_test(is_grid)
  return is_grid and grid.is_grid or is_flat_table
end

-- Cell separator: grid border chars, or an unescaped `|` in Markdown.
local function is_sep(ch, prev, is_grid)
  local mk = grid.marks()
  if is_grid then
    return ch == mk.pipe or ch == mk.pipec
  end
  return ch == "|" and prev ~= "\\"
end

-- Rows of the table starting at `tstart`: { first line, last line }. A grid row continues on
-- lines starting with `pipec`.
local function rows_of(lines, tstart, is_grid)
  local is_table, pipec = table_test(is_grid), grid.marks().pipec
  local rows, i = {}, tstart
  while is_table(lines[i]) do
    local first = i
    while is_grid and vim.startswith(vim.trim(lines[i]), pipec) and is_table(lines[i + 1]) do
      i = i + 1
    end
    rows[#rows + 1] = { first, i }
    i = i + 1
  end
  return rows
end

-- Content chars of cell `field` in a row: list of { line, byte, char }.
local function cell_chars(lines, row, field, is_grid)
  local mk, out = grid.marks(), {}
  for l = row[1], row[2] do
    local f, byte, prev = 0, 0, nil
    for _, ch in ipairs(vim.fn.split(lines[l], [[\zs]])) do
      if is_sep(ch, prev, is_grid) then
        f = f + 1
      elseif f == field and ch ~= mk.padding then
        out[#out + 1] = { l, byte, ch }
      end
      byte, prev = byte + #ch, ch
    end
  end
  if not is_grid then -- `| text |`: drop the spaces around the text
    while out[1] and out[1][3] == " " do
      table.remove(out, 1)
    end
    while out[#out] and out[#out][3] == " " do
      table.remove(out)
    end
  end
  return out
end

local function widths(chars)
  local text = {}
  for i, c in ipairs(chars) do
    text[i] = c[3]
  end
  return visible.chars(table.concat(text))
end

function M.locate(lines, row, col, is_grid)
  local is_table = table_test(is_grid)
  local k, n, tstart = 0, 0, nil
  for i = 1, row do
    if is_table(lines[i]) then
      if not is_table(lines[i - 1]) then
        k, tstart = k + 1, i
      end
    elseif i < row then
      n = n + 1
    end
  end
  if not is_table(lines[row]) then
    return { n = n, col = col }
  end
  for r, span in ipairs(rows_of(lines, tstart, is_grid)) do
    if row >= span[1] and row <= span[2] then
      local field, prev = 0, nil
      for _, ch in ipairs(vim.fn.split(lines[row]:sub(1, col), [[\zs]])) do
        field = field + (is_sep(ch, prev, is_grid) and 1 or 0)
        prev = ch
      end
      local chars, v = cell_chars(lines, span, field, is_grid), 0
      local w = widths(chars)
      for i, c in ipairs(chars) do
        if c[1] > row or (c[1] == row and c[2] >= col) then
          break
        end
        v = v + (w[i][2] > 0 and 1 or 0)
      end
      return { k = k, r = r, field = field, v = v }
    end
  end
end

function M.place(lines, pos, is_grid)
  local is_table, k, n = table_test(is_grid), 0, 0
  for i, line in ipairs(lines) do
    if is_table(line) then
      if not is_table(lines[i - 1]) then
        k = k + 1
        local span = pos.k == k and rows_of(lines, i, is_grid)[pos.r]
        if span then
          local chars = cell_chars(lines, span, pos.field, is_grid)
          local w, v = widths(chars), 0
          for j, c in ipairs(chars) do
            if w[j][2] > 0 then
              if v == pos.v then
                return pcall(api.nvim_win_set_cursor, 0, { c[1], c[2] })
              end
              v = v + 1
            end
          end
          local last = chars[#chars]
          return pcall(api.nvim_win_set_cursor, 0, last and { last[1], last[2] } or { span[1], 0 })
        end
      end
    elseif not pos.k then
      if n == pos.n then
        return pcall(api.nvim_win_set_cursor, 0, { i, pos.col })
      end
      n = n + 1
    end
  end
end

function M.setup()
  local parse = require("tirenvi.app.parse")
  local toggle = parse.toggle
  parse.toggle = function(ctx, ...)
    local buf = ctx.bufnr
    local current = api.nvim_get_current_buf() == buf
    local from_grid = grid.is_tirbuf(buf)
    local cursor = api.nvim_win_get_cursor(0)
    local pos = current and M.locate(api.nvim_buf_get_lines(buf, 0, -1, false), cursor[1], cursor[2], from_grid)
    local result = toggle(ctx, ...)
    local to_grid = grid.is_tirbuf(buf)
    if pos and to_grid ~= from_grid then
      M.place(api.nvim_buf_get_lines(buf, 0, -1, false), pos, to_grid)
    end
    return result
  end
end

return M
