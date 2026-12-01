-- Hooks on tirenvi's two conversions:
--   grid -> Markdown (save, :Tir toggle): put real link URLs back; keep the buffer's trailing
--     blank lines (tir-gfm-lite always ends its output with "\n", which tirenvi splits into an
--     extra empty line, so every save added a blank line after a table at the end of the file).
--   Markdown -> grid (open, relayout): shorten link URLs (link-url-placeholders.lua).
local M = {}

local api = vim.api
local links = require("tirenvi-tweaks.link-url-placeholders")

local function trailing_blanks(lines)
  local n = 0
  while lines[#lines - n] == "" do
    n = n + 1
  end
  return n
end

local LINKS = { inline_link = "link_destination", image = "link_destination", uri_autolink = "uri_autolink" }

-- Destination of the link under the cursor on a grid line (real URL for `‡N`), or nil.
local function url_at_cursor(buf)
  local grid = require("tirenvi-tweaks.grid-layout-and-cursor")
  local line, col = api.nvim_get_current_line(), api.nvim_win_get_cursor(0)[2]
  if not grid.is_tirbuf(buf) or not grid.is_grid(line) then
    return nil
  end
  local mk = grid.marks()
  local from, to, byte = 0, #line, 0
  for _, ch in ipairs(vim.fn.split(line, [[\zs]])) do
    if ch == mk.pipe or ch == mk.pipec then
      if byte >= col then
        to = byte
        break
      end
      from = byte + #ch
    end
    byte = byte + #ch
  end
  local text = line:sub(from + 1, to)
  local ok, parser = pcall(vim.treesitter.get_string_parser, text, "markdown_inline")
  local node = ok and parser:parse()[1]:root():named_descendant_for_range(0, col - from, 0, col - from)
  while node and not LINKS[node:type()] do
    node = node:parent()
  end
  if not node then
    return nil
  end
  for child in node:iter_children() do
    if child:type() == LINKS[node:type()] then
      return links.resolve(buf, vim.treesitter.get_node_text(child, text))
    end
  end
  local raw = vim.treesitter.get_node_text(node, text)
  return raw:match("^<(.*)>$") or raw
end

function M.setup(group)
  local common = require("tirenvi.app.common")
  local flat_parser = require("tirenvi.parser.flat_parser")
  local to_flat, unparse, doc_to_buflines = common.to_flat, flat_parser.unparse, common.doc_to_buflines
  local active -- { buf, blanks } while common.to_flat runs

  common.to_flat = function(ctx, ...)
    local lines = api.nvim_buf_get_lines(ctx.bufnr, 0, -1, false)
    active = { buf = ctx.bufnr, blanks = trailing_blanks(lines) }
    local ok, result = pcall(to_flat, ctx, ...)
    active = nil
    if not ok then
      error(result, 0)
    end
    return result
  end
  flat_parser.unparse = function(...)
    local lines = unparse(...)
    if not active then
      return lines
    end
    while #lines > 1 and lines[#lines] == "" do
      table.remove(lines)
    end
    for _ = 1, active.blanks do
      lines[#lines + 1] = ""
    end
    local unknown
    lines, unknown = links.restore(active.buf, lines)
    if unknown > 0 then
      vim.notify(
        ("tirenvi: %d link(s) `](%sN)` have no known URL and stay as typed"):format(unknown, links.MARK),
        vim.log.levels.WARN
      )
    end
    return lines
  end

  common.doc_to_buflines = function(ctx, ...)
    doc_to_buflines(ctx, ...)
    vim.schedule(function()
      links.shorten(ctx.bufnr)
    end)
  end
  api.nvim_create_autocmd({ "InsertLeave", "TextChanged" }, {
    group = group,
    callback = function(args)
      links.shorten(args.buf)
    end,
  })
  api.nvim_create_autocmd("BufWipeout", {
    group = group,
    callback = function(args)
      links.forget(args.buf)
    end,
  })

  -- Yanking/deleting grid text puts the real URLs in the register, not `‡N`.
  api.nvim_create_autocmd("TextYankPost", {
    group = group,
    callback = function(args)
      local ev = vim.v.event
      if not require("tirenvi.io.buf_state").is_tirbuf(args.buf) then
        return
      end
      local lines = vim.deepcopy(ev.regcontents)
      if not table.concat(lines, "\n"):find(links.MARK, 1, true) then
        return
      end
      lines = links.restore(args.buf, lines)
      vim.fn.setreg(ev.regname == "" and '"' or ev.regname, lines, ev.regtype)
    end,
  })

  -- gx on a shortened link opens the real URL. Grid lines have no markdown_inline tree in the
  -- buffer (grid-inline-highlight.lua), so the link under the cursor is found in its cell.
  local ui = require("vim.ui")
  local get_urls = ui._get_urls
  if get_urls then
    ui._get_urls = function(...)
      local buf = api.nvim_get_current_buf()
      local url = url_at_cursor(buf)
      if url then
        return { url }
      end
      local urls = get_urls(...)
      for i, u in ipairs(urls) do
        urls[i] = links.resolve(buf, u)
      end
      return urls
    end
  end
end

return M
