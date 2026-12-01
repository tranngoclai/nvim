-- Tweaks on top of tirenvi.nvim (Markdown tables edited as real buffer lines).
local M = {}

local api = vim.api
local grid = require("tirenvi-tweaks.grid-layout-and-cursor")
local patches = require("tirenvi-tweaks.plugin-internals-patches")
local links = require("tirenvi-tweaks.link-url-placeholders")
local compat = require("tirenvi-tweaks.internals-compat-check")
local is_grid, is_tirbuf, redraw = grid.is_grid, grid.is_tirbuf, grid.redraw

function M.setup()
  if not compat.tirenvi() then
    return
  end
  require("tirenvi.core.cell").wrap = patches.word_wrap
  patches.measure_cells_by_visible_width()
  require("tirenvi-tweaks.unbreakable-column-widths").setup()
  patches.reserve_explorer_width()
  patches.keep_unmodified_on_relayout()
  patches.reserve_conceal_slack()
  local group = api.nvim_create_augroup("tirenvi_tweaks", { clear = true })
  require("tirenvi-tweaks.markdown-conversion-hooks").setup(group)
  require("tirenvi-tweaks.toggle-cursor-mapping").setup()
  require("tirenvi-tweaks.concealed-cursor-skip").setup(group)
  require("tirenvi-tweaks.grid-inline-highlight").setup()
  local borders = require("tirenvi-tweaks.grid-borders")
  borders.setup(group)

  -- Lay tables out to fit the window. Cells are aligned by visible width, but Neovim wraps by
  -- raw width, so a row holding concealed markup can still overflow: grow the buffer's slack
  -- (see reserve_conceal_slack) by the overflow and lay out again until every grid line fits.
  -- Rows still holding a full link URL are skipped: it is about to be shortened.
  local function overflow(buf, span)
    local over = 0
    for _, line in ipairs(api.nvim_buf_get_lines(buf, 0, -1, false)) do
      if is_grid(line) and not links.has_long_link(line, buf) then
        over = math.max(over, api.nvim_strwidth(line) + borders.extra_width(line) - span)
      end
    end
    return over
  end
  local function fit(win, force)
    if not api.nvim_win_is_valid(win) then
      return
    end
    local buf = api.nvim_win_get_buf(win)
    if not is_tirbuf(buf) then
      return
    end
    local info = vim.fn.getwininfo(win)[1]
    local span, width = info.width - info.textoff, api.nvim_win_get_width(win)
    if not force and vim.w[win].tirenvi_width == width and overflow(buf, span) <= 0 then
      return
    end
    vim.w[win].tirenvi_width = width
    if not force then -- start over: links or long words may be gone; keep it while typing
      vim.b[buf].tirenvi_slack = 0
    end
    api.nvim_win_call(win, function()
      redraw(buf)
      for _ = 1, 4 do
        local over = overflow(buf, span)
        local slack = (vim.b[buf].tirenvi_slack or 0) + over
        if over <= 0 or slack > span / 2 then -- too much hidden markup: let that row wrap
          break
        end
        vim.b[buf].tirenvi_slack = slack
        redraw(buf)
      end
    end)
  end
  local function fit_all()
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
      fit(win)
    end
  end

  -- Realign while typing (tirenvi only does it on InsertLeave). Trade-off: each pause in
  -- typing becomes its own undo step.
  local timer = assert(vim.uv.new_timer())
  api.nvim_create_autocmd("TextChangedI", {
    group = group,
    callback = function(args)
      if not is_tirbuf(args.buf) then
        return
      end
      timer:stop()
      timer:start(
        150,
        0,
        vim.schedule_wrap(function()
          if vim.fn.mode() == "i" and api.nvim_get_current_buf() == args.buf then
            fit(api.nvim_get_current_win(), true)
          end
        end)
      )
    end,
  })

  -- Refit on window width changes (explorer opened, terminal resized) and after tirenvi lays a
  -- table out on its own (open, save, InsertLeave).
  local refit_events = { "WinResized", "VimResized", "BufWinEnter", "CursorHold", "InsertLeave", "BufWritePost" }
  api.nvim_create_autocmd(refit_events, {
    group = group,
    callback = function(args)
      if args.event == "WinResized" or args.event == "VimResized" then
        -- Synchronous: these fire before the screen is redrawn, so the overflowing
        -- (wrapped) layout never gets painted.
        local ok, err = pcall(fit_all)
        if not ok then
          vim.schedule(fit_all)
          vim.notify("tirenvi refit: " .. tostring(err), vim.log.levels.DEBUG)
        end
        return
      end
      vim.schedule(fit_all)
      if args.event == "BufWinEnter" then
        vim.defer_fn(fit_all, 300)
      end
    end,
  })

  -- No completion on grid lines: <CR> would accept a menu item/snippet and paste raw `|`
  -- syntax into the grid. blink.cmp honours vim.b.completion = false.
  api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "BufEnter" }, {
    group = group,
    pattern = "*.md",
    callback = function(args)
      local on_grid = is_tirbuf(args.buf) and is_grid(api.nvim_get_current_line())
      vim.b[args.buf].completion = (not on_grid) and nil or false
    end,
  })

  -- Spell flags every Vietnamese word and padding char in the grid.
  api.nvim_create_autocmd({ "BufWinEnter", "CursorHold", "CmdlineLeave" }, {
    group = group,
    pattern = "*.md",
    callback = function(args)
      vim.schedule(function()
        if api.nvim_get_current_buf() == args.buf then
          vim.wo.spell = not is_tirbuf(args.buf)
        end
      end)
    end,
  })

  -- render-markdown stays on for the rest of the document but must not touch grid lines.
  api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "markdown",
    once = true,
    callback = function()
      if compat.render_markdown() then
        patches.patch_render_markdown()
      end
    end,
  })
end

return M
