-- Draw tirenvi grids as boxed tables: a top and bottom border, a rule under every row, the
-- `|---|` delimiter row shown as a rule, and one space of padding on each side of every cell.
-- All virtual text (extmarks): buffer text, file and cursor are unchanged. Layout reserves the
-- padding (2 * PAD per column); fit() in init.lua counts it through M.extra_width().
local M = {}

local api = vim.api
local grid = require("tirenvi-tweaks.grid-layout-and-cursor")
local visible = require("tirenvi-tweaks.markdown-visible-width")

local ns = api.nvim_create_namespace("tirenvi_grid_borders")
local PAD = 1
local HL = "TirenviPipe"

-- Pipes of a grid line: { byte (0-based), byte length } each.
local function pipes_of(line)
  local mk, out, byte = grid.marks(), {}, 0
  for _, ch in ipairs(vim.fn.split(line, [[\zs]])) do
    if ch == mk.pipe or ch == mk.pipec then
      out[#out + 1] = { byte, #ch }
    end
    byte = byte + #ch
  end
  return out
end

-- Text of each cell on a grid line.
local function cells_of(line, pipes)
  local out = {}
  for k = 1, #pipes - 1 do
    out[k] = line:sub(pipes[k][1] + pipes[k][2] + 1, pipes[k + 1][1])
  end
  return out
end

-- Screen columns the virtual padding adds to a grid line.
function M.extra_width(line)
  return 2 * PAD * math.max(#pipes_of(line) - 1, 0)
end

local function is_delimiter(cells)
  local padding = vim.pesc(grid.marks().padding)
  for _, cell in ipairs(cells) do
    if not cell:gsub(padding, ""):match("^%s*:?%-+:?%s*$") then
      return false
    end
  end
  return #cells > 0
end

local function mark(buf, row, col, opts)
  pcall(api.nvim_buf_set_extmark, buf, ns, row, col, opts)
end

local function draw_table(buf, lines, first, last)
  local head = lines[first]
  local pipes = pipes_of(head)
  if #pipes < 2 then
    return
  end
  local indent = string.rep(" ", api.nvim_strwidth(head:sub(1, pipes[1][1])))
  local widths = {}
  for k, cell in ipairs(cells_of(head, pipes)) do
    widths[k] = visible.width(cell) + 2 * PAD
  end
  local function rule(l, m, r)
    local parts = {}
    for k, w in ipairs(widths) do
      parts[k] = string.rep("─", w)
    end
    return { { indent .. l .. table.concat(parts, m) .. r, HL } }
  end
  local pipe = grid.marks().pipe
  mark(buf, first - 1, 0, { virt_lines = { rule("┌", "┬", "┐") }, virt_lines_above = true })
  for i = first, last do
    local line, row = lines[i], i - 1
    local ps = pipes_of(line)
    local delim = is_delimiter(cells_of(line, ps))
    for k, p in ipairs(ps) do
      local cell_start = p[1] + p[2]
      if delim then
        -- Both pads go after the pipe: an overlay anchored where inline text sits is drawn
        -- from the start of that inline text, so the rule overlay covers pads and cell alike.
        local joint = k == 1 and "├" or k == #ps and "┤" or "┼"
        mark(buf, row, p[1], { virt_text = { { joint, HL } }, virt_text_pos = "overlay", priority = 200 })
        if k < #ps then
          mark(buf, row, cell_start, { virt_text = { { string.rep(" ", 2 * PAD) } }, virt_text_pos = "inline" })
          mark(buf, row, cell_start, {
            virt_text = { { string.rep("─", widths[k] or 2 * PAD), HL } },
            virt_text_pos = "overlay",
            priority = 200,
          })
        end
      else
        local pad = { { string.rep(" ", PAD) } }
        if k < #ps then
          mark(buf, row, cell_start, { virt_text = pad, virt_text_pos = "inline" })
        end
        if k > 1 then
          mark(buf, row, p[1], { virt_text = pad, virt_text_pos = "inline" })
        end
      end
    end
    local row_end = vim.startswith(vim.trim(line), pipe)
    if i == last then
      mark(buf, row, 0, { virt_lines = { rule("└", "┴", "┘") } })
    elseif row_end and not delim then
      local next_ps = pipes_of(lines[i + 1])
      if not is_delimiter(cells_of(lines[i + 1], next_ps)) then
        mark(buf, row, 0, { virt_lines = { rule("├", "┼", "┤") } })
      end
    end
  end
end

function M.refresh(buf)
  if not api.nvim_buf_is_valid(buf) then
    return
  end
  api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  if not grid.is_tirbuf(buf) then
    return
  end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local i = 1
  while i <= #lines do
    if grid.is_grid(lines[i]) then
      local first = i
      while grid.is_grid(lines[i + 1]) do
        i = i + 1
      end
      draw_table(buf, lines, first, i)
    end
    i = i + 1
  end
end

-- Rows are separated by the drawn rules now: drop tirenvi's underline on row ends.
local function no_underline()
  api.nvim_set_hl(0, "TirenviTextUnder", { link = "TirenviTextNounder" })
  api.nvim_set_hl(0, "TirenviTextUnderEmbedded", { link = "TirenviTextNounderEmbedded" })
  api.nvim_set_hl(0, "TirenviInnerPipe", { link = "TirenviPipe" })
end

-- Size columns as if each window were 2 * PAD * ncol narrower, one grid block at a time.
local function reserve_padding()
  local layout = require("tirenvi.width.layout")
  local buf_state = require("tirenvi.io.buf_state")
  local compute, get_win_span = layout.compute, buf_state.get_win_span
  local reserve = 0
  buf_state.get_win_span = function(winid)
    return get_win_span(winid) - reserve
  end
  layout.compute = function(winid, tirdoc, ...)
    for _, block in ipairs(tirdoc.blocks or {}) do
      if block.kind == "grid" then
        local ncol = 0
        for _, record in ipairs(block.records or {}) do
          ncol = math.max(ncol, #(record.row or {}))
        end
        reserve = 2 * PAD * ncol
        local ok, err = pcall(compute, winid, { blocks = { block } }, ...)
        reserve = 0
        assert(ok, err)
      end
    end
  end
end

function M.setup(group)
  reserve_padding()
  no_underline()
  api.nvim_create_autocmd("ColorScheme", { group = group, callback = no_underline })
  local pending = {}
  local function schedule(buf)
    pending[buf] = pending[buf]
      or vim.schedule(function()
        pending[buf] = nil
        M.refresh(buf)
      end)
      or true
  end
  -- tirenvi rewrites the grid (open, relayout) without always firing TextChanged.
  local common = require("tirenvi.app.common")
  local doc_to_buflines = common.doc_to_buflines
  common.doc_to_buflines = function(ctx, ...)
    doc_to_buflines(ctx, ...)
    schedule(ctx.bufnr)
  end
  local events = { "BufWinEnter", "TextChanged", "TextChangedI", "TextChangedP", "InsertLeave", "BufWritePost" }
  api.nvim_create_autocmd(events, {
    group = group,
    callback = function(args)
      schedule(args.buf)
    end,
  })
end

return M
