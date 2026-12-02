-- Grid helpers for tirenvi tables: detect grid lines, and re-layout while keeping the cursor
-- at the same logical place (row, column, char offset inside the cell).
local M = {}

local api = vim.api

local function marks()
  return require("tirenvi.config").marks
end
M.marks = marks

-- Grid lines start with `pipe` (last line of a table row) or `pipec` (row continues below).
local function starts_with(line, mark)
  return line ~= nil and vim.startswith(line:gsub("^%s+", ""), mark)
end

function M.is_grid(line)
  return starts_with(line, marks().pipe) or starts_with(line, marks().pipec)
end

-- Walk a grid line. Stops before byte `upto` (0-based), or, when `target`/`offset` are given,
-- at the byte where field `target` holds `offset` content chars. Returns field, content count, byte.
local function scan(line, upto, target, offset)
  local mk = marks()
  local field, count, byte = 0, 0, 0
  for _, ch in ipairs(vim.fn.split(line, [[\zs]])) do
    if upto and byte >= upto then
      break
    end
    if target and field == target and count == offset then
      return field, count, byte
    end
    if ch == mk.pipe or ch == mk.pipec then
      if target and field == target then
        return field, count, byte
      end
      field, count = field + 1, 0
    elseif ch ~= mk.padding and field > 0 then
      count = count + 1
    end
    byte = byte + #ch
  end
  return field, count, byte
end

-- Content chars of field `target` on a grid line: count and the last one.
local function field_content(line, target)
  local count, field, last = 0, 0, nil
  for _, ch in ipairs(vim.fn.split(line, [[\zs]])) do
    if ch == marks().pipe or ch == marks().pipec then
      field = field + 1
    elseif ch ~= marks().padding and field == target then
      count, last = count + 1, ch
    end
  end
  return count, last
end

-- Cursor as (table start line, row ordinal, field, content offset): survives a re-layout.
function M.save_cursor(lines, row, col)
  if not M.is_grid(lines[row]) then
    return nil
  end
  local tstart, rstart = row, row
  while tstart > 1 and M.is_grid(lines[tstart - 1]) do
    tstart = tstart - 1
  end
  while rstart > tstart and starts_with(lines[rstart - 1], marks().pipec) do
    rstart = rstart - 1
  end
  local ordinal = 0
  for i = tstart, rstart - 1 do
    if starts_with(lines[i], marks().pipe) then
      ordinal = ordinal + 1
    end
  end
  local field, offset = scan(lines[row], col)
  for i = rstart, row - 1 do
    offset = offset + field_content(lines[i], field)
  end
  return { tstart = tstart, ordinal = ordinal, field = field, offset = offset }
end

function M.restore_cursor(lines, pos)
  local i, seen = pos.tstart, 0
  while seen < pos.ordinal and lines[i] do
    if starts_with(lines[i], marks().pipe) then
      seen = seen + 1
    end
    i = i + 1
  end
  local offset = pos.offset
  while lines[i] and M.is_grid(lines[i]) do
    local count, last_char = field_content(lines[i], pos.field)
    local last = starts_with(lines[i], marks().pipe)
    -- At the end of a line's content: stay, unless it ends with a line break (go below).
    if offset < count or (offset == count and (last or last_char ~= marks().lf)) then
      local _, _, byte = scan(lines[i], nil, pos.field, offset)
      return api.nvim_win_set_cursor(0, { i, byte })
    end
    offset = offset - count
    if last then
      break
    end
    i = i + 1
  end
end

-- Re-layout the current buffer's tables, keeping the cursor at the same logical place.
function M.redraw(buf)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local cursor = api.nvim_win_get_cursor(0)
  local pos = M.save_cursor(lines, cursor[1], cursor[2])
  local ctx = require("tirenvi.io.context").from_buf(buf)
  require("tirenvi.app.redraw").cmd_redraw(ctx, { no_undo = true })
  if pos then
    pcall(M.restore_cursor, api.nvim_buf_get_lines(buf, 0, -1, false), pos)
  end
end

-- Width of a grid line as displayed with conceallevel=2 (cell contents measured by what is
-- visible; separators and padding as-is).
function M.visible_line_width(line)
  local mk = marks()
  local visible = require("tirenvi-tweaks.markdown-visible-width")
  local total, content = 0, {}
  local function flush()
    total = total + visible.width(table.concat(content))
    content = {}
  end
  for _, ch in ipairs(vim.fn.split(line, [[\zs]])) do
    if ch == mk.pipe or ch == mk.pipec or ch == mk.padding then
      flush()
      total = total + vim.api.nvim_strwidth(ch)
    else
      content[#content + 1] = ch
    end
  end
  flush()
  return total
end

function M.is_tirbuf(buf)
  return require("tirenvi.io.buf_state").is_tirbuf(buf)
end

return M
