-- In the grid view markup stays concealed on the cursor line (concealcursor=nvic), so `l`/`h`/`w`
-- would stop on hidden chars (`[`, `](‡2)`, `**`) with no visible move. In Normal and Visual
-- mode the cursor steps over them in the direction it was going. Insert mode is left alone, so
-- the markup can still be reached there (or edited in plain view with :Tir toggle).
local M = {}

local api = vim.api
local grid = require("tirenvi-tweaks.grid-layout-and-cursor")
local visible = require("tirenvi-tweaks.markdown-visible-width")

-- Start byte of every char on a grid line, and which of them are hidden.
function M.scan(line)
  local mk = grid.marks()
  local starts, hidden = {}, {}
  local seg, seg_start, byte = {}, 0, 0
  local function flush()
    local text = table.concat(seg)
    if text:find(visible.MARKUP) then
      local b = seg_start
      for _, c in ipairs(visible.chars(text)) do
        if c[2] == 0 then
          hidden[b] = true
        end
        b = b + #c[1]
      end
    end
    seg = {}
  end
  for _, ch in ipairs(vim.fn.split(line, [[\zs]])) do
    starts[#starts + 1] = byte
    if ch == mk.pipe or ch == mk.pipec then
      flush()
      seg_start = byte + #ch
    else
      seg[#seg + 1] = ch
    end
    byte = byte + #ch
  end
  flush()
  return starts, hidden
end

-- Nearest visible char from `col` going `dir` (then the other way). nil: none on the line.
function M.target(line, col, dir)
  local starts, hidden = M.scan(line)
  if not hidden[col] then
    return nil
  end
  local at
  for i, b in ipairs(starts) do
    if b == col then
      at = i
    end
  end
  for _, d in ipairs({ dir, -dir }) do
    local i = at + d
    while starts[i] do
      if not hidden[starts[i]] then
        return starts[i]
      end
      i = i + d
    end
  end
end

function M.setup(group)
  api.nvim_create_autocmd("CursorMoved", {
    group = group,
    callback = function(args)
      if not grid.is_tirbuf(args.buf) then
        return
      end
      local win = api.nvim_get_current_win()
      local row, col = unpack(api.nvim_win_get_cursor(win))
      local last = vim.w[win].tirenvi_last_cursor
      vim.w[win].tirenvi_last_cursor = { row, col }
      local line = api.nvim_get_current_line()
      if not grid.is_grid(line) or not vim.fn.mode():match("^[nvV\22]") then
        return
      end
      local dir = (last and last[1] == row and col < last[2]) and -1 or 1
      local to = M.target(line, col, dir)
      if to then
        vim.w[win].tirenvi_last_cursor = { row, to }
        api.nvim_win_set_cursor(win, { row, to })
      end
    end,
  })
end

return M
