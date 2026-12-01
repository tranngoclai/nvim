-- Inline Markdown (emphasis, code, links, escapes...) on grid lines, drawn cell by cell.
-- The markdown parser sees a whole grid as one paragraph, so the buffer's markdown_inline tree
-- pairs delimiters across rows and cells (`__a__` at the end of one row with `_` on the next),
-- and what it conceals cannot match how cells are measured. Grid paragraphs are therefore left
-- out of the markdown_inline injection, and each cell gets the conceal and highlights that
-- markdown-visible-width.lua computed for it: the screen and the column widths always agree.
-- A text line sharing the paragraph (no blank line before the table) is drawn the same way.
local M = {}

local api = vim.api
local grid = require("tirenvi-tweaks.grid-layout-and-cursor")
local visible = require("tirenvi-tweaks.markdown-visible-width")

local ns = api.nvim_create_namespace("tirenvi_grid_inline")
local PREDICATE = "tirenvi-grid?"

-- Is any line of the captured node a grid line of a tirenvi buffer?
local function on_grid(match, _, source, pred)
  local nodes = match[pred[2]]
  local node = type(nodes) == "table" and nodes[1] or nodes
  if type(source) ~= "number" or not node or not grid.is_tirbuf(source) then
    return false
  end
  local sr, _, er = node:range()
  for _, line in ipairs(api.nvim_buf_get_lines(source, sr, er + 1, false)) do
    if grid.is_grid(line) then
      return true
    end
  end
  return false
end

-- Markdown injections with grid paragraphs left out of markdown_inline. false: query changed.
local function exclude_grid_from_injections()
  vim.treesitter.query.add_predicate(PREDICATE, on_grid, { force = true })
  local parts = {}
  for _, file in ipairs(vim.treesitter.query.get_files("markdown", "injections")) do
    parts[#parts + 1] = table.concat(vim.fn.readfile(file), "\n")
  end
  local text, n = table.concat(parts, "\n"):gsub(
    "(%(inline%)%s*%(pipe_table_cell%)%s*%]%s*@injection%.content)",
    "%1 (#not-" .. PREDICATE .. " @injection.content)"
  )
  if n == 0 then
    return false
  end
  vim.treesitter.query.set("markdown", "injections", text)
  return true
end

-- Ephemeral marks for one grid line: conceal and highlights of each cell.
local function draw_line(buf, row, line)
  local mk = grid.marks()
  local seg_start, byte = 0, 0
  local function draw(seg_end)
    local text = line:sub(seg_start + 1, seg_end)
    local a = visible.analysis(text)
    for _, c in ipairs(a.conceals) do
      api.nvim_buf_set_extmark(buf, ns, row, seg_start + c[1], {
        end_col = seg_start + c[2],
        conceal = c[3],
        ephemeral = true,
        priority = 100,
      })
    end
    for _, h in ipairs(a.hls) do
      api.nvim_buf_set_extmark(buf, ns, row, seg_start + h[1], {
        end_col = seg_start + h[2],
        hl_group = h[3],
        ephemeral = true,
        priority = h[4],
      })
    end
  end
  for _, ch in ipairs(vim.fn.split(line, [[\zs]])) do
    if ch == mk.pipe or ch == mk.pipec then
      draw(byte)
      seg_start = byte + #ch
    end
    byte = byte + #ch
  end
  draw(byte)
end

-- A text line in the same paragraph as a grid (no blank line between): it lost its
-- markdown_inline tree with the grid, so it is drawn here too, as one cell.
local function beside_grid(buf, row)
  local count = api.nvim_buf_line_count(buf)
  for _, dir in ipairs({ -1, 1 }) do
    local r = row + dir
    while r >= 0 and r < count do
      local l = api.nvim_buf_get_lines(buf, r, r + 1, false)[1]
      if grid.is_grid(l) then
        return true
      elseif vim.trim(l) == "" then
        break
      end
      r = r + dir
    end
  end
  return false
end

function M.setup()
  if not exclude_grid_from_injections() then
    vim.notify("tirenvi-tweaks: markdown injections query changed, grid inline highlight off", vim.log.levels.WARN)
    return
  end
  -- Buffers parsed before the query changed keep the old one: restart their highlighter.
  for _, buf in ipairs(api.nvim_list_bufs()) do
    if
      api.nvim_buf_is_loaded(buf)
      and vim.treesitter.highlighter.active[buf]
      and vim.bo[buf].filetype == "markdown"
    then
      pcall(vim.treesitter.stop, buf)
      pcall(vim.treesitter.start, buf)
    end
  end
  api.nvim_set_decoration_provider(ns, {
    on_win = function(_, _, buf)
      return grid.is_tirbuf(buf)
    end,
    on_line = function(_, _, buf, row)
      local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
      if not line or not line:find(visible.MARKUP) then
        return
      end
      if grid.is_grid(line) or (vim.trim(line) ~= "" and beside_grid(buf, row)) then
        pcall(draw_line, buf, row, line)
      end
    end,
  })
end

return M
