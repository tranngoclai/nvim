-- Patches on tirenvi / render-markdown internals. Re-check them after updating either plugin.
local M = {}

local api = vim.api
local grid = require("tirenvi-tweaks.grid-layout-and-cursor")
local visible = require("tirenvi-tweaks.markdown-visible-width")

local function join(chars, from, to)
  local parts = {}
  for i = from, to do
    parts[#parts + 1] = chars[i][1]
  end
  return table.concat(parts)
end

-- tirenvi splits a long cell at the exact column by raw width, cutting words and links in half.
-- Wrap by *visible* width (concealed markup is 0 wide), after the last space that is not inside
-- a link/code/emphasis. Pieces are concatenated back on save, so the file text is unchanged.
function M.word_wrap(self, width, has_continuation)
  if not self or self == "" or width <= 0 then
    return { self }
  end
  local lf = grid.marks().lf
  local cells, cur, cur_w, last_space = {}, {}, 0, nil
  local function emit(n)
    cells[#cells + 1] = join(cur, 1, n)
    cur = { unpack(cur, n + 1) }
    cur_w = 0
    for _, c in ipairs(cur) do
      cur_w = cur_w + c[2]
    end
    last_space = nil
  end
  for _, c in ipairs(visible.chars(self)) do
    while #cur > 0 and c[2] > 0 and cur_w + c[2] > width do
      emit(last_space and last_space < #cur and last_space or #cur)
    end
    cur[#cur + 1] = c
    cur_w = cur_w + c[2]
    if c[1] == " " and c[3] then
      last_space = #cur
    end
    if c[1] == lf then
      emit(#cur)
    end
  end
  if not (#cur == 0 and has_continuation) then
    cells[#cells + 1] = join(cur, 1, #cur)
  end
  return M.refit_pieces(cells, width)
end

-- Widths above come from the whole cell; a construct cut in two shows its delimiters (e.g. a
-- lone backtick) once on its own. Move trailing chars of a piece that is now too wide down.
function M.refit_pieces(cells, width)
  local i = 1
  while cells[i] do
    local chars = vim.fn.split(cells[i], [[\zs]])
    local keep = #chars
    while keep > 1 and visible.width(table.concat(chars, "", 1, keep)) > width do
      keep = keep - 1
    end
    if keep < #chars then
      cells[i] = table.concat(chars, "", 1, keep)
      table.insert(cells, i + 1, table.concat(chars, "", keep + 1) .. (cells[i + 1] or ""))
      if cells[i + 2] then
        table.remove(cells, i + 2)
      end
    end
    i = i + 1
  end
  return cells
end

-- Column widths and padding by visible width too (same reason as word_wrap).
function M.measure_cells_by_visible_width()
  local Cell = require("tirenvi.core.cell")
  local config = require("tirenvi.config")
  local padding, lf = config.marks.padding, config.marks.lf
  local lf_len = vim.api.nvim_strwidth(lf)
  Cell.get_max_width = function(self, no_wrap)
    if not self then
      return 0
    end
    local cells = { self }
    if not no_wrap and not vim.endswith(self, padding) then
      cells = vim.split(self, lf, { plain = true })
    end
    local max_width = 0
    for i, cell in ipairs(cells) do
      max_width = math.max(max_width, visible.width(cell) + (i ~= #cells and lf_len or 0))
    end
    return max_width
  end
  Cell.fill_padding = function(self, target_width)
    if target_width == nil then
      return self
    end
    local diff = target_width - visible.width(self)
    return diff <= 0 and self or self .. string.rep(padding, diff)
  end
end

-- auto-session opens the explorer sidebar right after startup, after tirenvi has already laid
-- the table out at full width; the table then visibly re-flows. Until the sidebar first appears,
-- lay full-width windows out as if it were already there.
function M.reserve_explorer_width()
  local buf_state = require("tirenvi.io.buf_state")
  local get_win_span = buf_state.get_win_span
  local pending = true
  local ok, layouts = pcall(require, "snacks.picker.config.layouts")
  local sidebar = ok and layouts.sidebar and layouts.sidebar.layout or {}
  local reserve = (sidebar.width or 40) + 1 -- + window separator
  buf_state.get_win_span = function(winid)
    local span = get_win_span(winid)
    if pending and api.nvim_win_get_width(winid) == vim.o.columns then
      return span - reserve
    end
    return span
  end
  local function done()
    pending = false
  end
  api.nvim_create_autocmd("FileType", { pattern = "snacks_picker_list", once = true, callback = done })
  api.nvim_create_autocmd("VimEnter", {
    once = true,
    callback = function()
      vim.defer_fn(done, 3000) -- no sidebar opened (e.g. outside a project): stop reserving
    end,
  })
end

-- Neovim wraps a line by its raw width: concealed markup (link URLs, `**`) still takes room.
-- Cells are aligned by visible width, so each window lays tables out `vim.b.tirenvi_slack`
-- columns narrower, leaving room for the hidden chars (see fit() in init.lua).
function M.reserve_conceal_slack()
  local buf_state = require("tirenvi.io.buf_state")
  local get_win_span = buf_state.get_win_span
  buf_state.get_win_span = function(winid)
    return get_win_span(winid) - (vim.b[api.nvim_win_get_buf(winid)].tirenvi_slack or 0)
  end
end

-- Re-laying out the grid (on open, resize, after save) rewrites buffer lines without changing
-- the file text, yet marks the buffer modified. Keep an unmodified buffer unmodified; real edits
-- have already set the flag before tirenvi repairs the layout.
function M.keep_unmodified_on_relayout()
  local common = require("tirenvi.app.common")
  local doc_to_buflines = common.doc_to_buflines
  common.doc_to_buflines = function(ctx, ...)
    local was_modified = vim.bo[ctx.bufnr].modified
    doc_to_buflines(ctx, ...)
    if not was_modified and vim.bo[ctx.bufnr].modified then
      vim.bo[ctx.bufnr].modified = false
    end
  end
end

-- render-markdown: skip every mark on a grid line (its link icons/padding would shift the
-- columns) and keep conceallevel=2 in grid windows: cells are measured with exactly the
-- treesitter conceal that level 2 applies (see markdown-visible-width.lua).
function M.patch_render_markdown()
  local ui = require("render-markdown.core.ui")
  local Updater = ui.updater
  local hide, display = Updater.hide, Updater.display
  Updater.hide = function(self, extmark, range)
    if grid.is_tirbuf(self.buf) then
      local row = extmark:get().start_row
      local line = api.nvim_buf_get_lines(self.buf, row, row + 1, false)[1]
      if grid.is_grid(line) then
        return true
      end
    end
    return hide(self, extmark, range)
  end
  Updater.display = function(self, ...)
    display(self, ...)
    if grid.is_tirbuf(self.buf) then
      for _, win in ipairs(vim.fn.win_findbuf(self.buf)) do
        vim.wo[win].conceallevel = 2
      end
    end
  end
end

return M
