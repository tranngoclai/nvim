-- Display width of Markdown inline text as the grid shows it with conceallevel=2: each cell is
-- parsed on its own with the markdown_inline highlights query, and grid-inline-highlight.lua
-- conceals exactly what this module finds. Lets tirenvi pad/wrap cells by what is visible, so
-- `**`, `code`, ~~strike~~ and [links](url) stay concealed without breaking the column borders.
local M = {}

local MARKUP = "[%*_`~%[%]\\&<]"
M.MARKUP = MARKUP
-- Inline constructs that must not be split across grid lines (conceal needs the whole node).
local ATOMIC = {
  inline_link = true,
  full_reference_link = true,
  collapsed_reference_link = true,
  shortcut_link = true,
  image = true,
  code_span = true,
  emphasis = true,
  strong_emphasis = true,
  strikethrough = true,
  uri_autolink = true,
}

local cache, cache_size = {}, 0

local function query()
  return vim.treesitter.query.get("markdown_inline", "highlights")
end

-- Byte range a capture conceals: the node, narrowed by a `#offset!` directive (newer Neovim
-- leaves it as metadata[id].offset, older ones resolve it into metadata[id].range).
local function capture_range(node, md)
  local _, sc, _, ec = node:range()
  if md and md.range then
    return md.range[2], md.range[4]
  end
  if md and md.offset then
    return sc + tonumber(md.offset[2]), ec + tonumber(md.offset[4])
  end
  return sc, ec
end

-- Cell content without the padding around it: padding next to `_` changes emphasis flanking
-- (`_a_⠀` is not emphasis), so a cell is always parsed without it.
local function content_range(text)
  local pad = require("tirenvi.config").marks.padding
  local from, to = 0, #text
  while text:sub(from + 1, from + #pad) == pad do
    from = from + #pad
  end
  while to > from and text:sub(to - #pad + 1, to) == pad do
    to = to - #pad
  end
  return from, to
end

-- Each cell parsed on its own (grid-inline-highlight.lua draws exactly this on screen):
-- conceals { start_byte, end_byte (exclusive), replacement }, atomic node ranges, and
-- highlights { start_byte, end_byte, hl_group, priority }.
local function analyse(text)
  local conceals, atomics, hls = {}, {}, {}
  local from, to = content_range(text)
  local src = text:sub(from + 1, to)
  local ok, parser = pcall(vim.treesitter.get_string_parser, src, "markdown_inline")
  local q = ok and query()
  if not q then
    return conceals, atomics, hls
  end
  local root = parser:parse()[1]:root()
  for id, node, metadata in q:iter_captures(root, src, 0, -1) do
    local md = metadata[id]
    local sc, ec = capture_range(node, md)
    local conceal = metadata.conceal or (md and md.conceal)
    if conceal ~= nil and sc < ec then
      conceals[#conceals + 1] = { from + sc, from + ec, conceal }
    end
    local name = q.captures[id]
    if name ~= "conceal" and name ~= "spell" and name ~= "nospell" and not name:find("^_") and sc < ec then
      local priority = tonumber(metadata.priority or (md and md.priority)) or 100
      hls[#hls + 1] = { from + sc, from + ec, "@" .. name .. ".markdown_inline", priority }
    end
  end
  local function walk(node)
    for child in node:iter_children() do
      if ATOMIC[child:type()] then
        local _, sc, _, ec = child:range()
        atomics[#atomics + 1] = { from + sc, from + ec }
      end
      walk(child)
    end
  end
  walk(root)
  return conceals, atomics, hls
end

local analysis_cache = {}

-- Conceals and highlights of a cell, as analyse() finds them (cached with chars()).
function M.analysis(text)
  if not text:find(MARKUP) then
    return { conceals = {}, hls = {} }
  end
  M.chars(text)
  return analysis_cache[text]
end

-- Per char of `text`: { char, width, breakable }. Concealed chars are 0 wide (a non-empty
-- replacement counts once, on the first char); chars inside an atomic construct are not
-- breakable points.
function M.chars(text)
  local hit = cache[text]
  if hit then
    return hit
  end
  local conceals, atomics, hls = {}, {}, {}
  if text:find(MARKUP) then
    conceals, atomics, hls = analyse(text)
  end
  local out, byte = {}, 0
  for _, ch in ipairs(vim.fn.split(text, [[\zs]])) do
    local width = vim.api.nvim_strwidth(ch)
    for _, c in ipairs(conceals) do
      if byte >= c[1] and byte < c[2] then
        width = (byte == c[1] and c[3] ~= "") and vim.api.nvim_strwidth(c[3]) or 0
        break
      end
    end
    local breakable = true
    for _, a in ipairs(atomics) do
      if byte > a[1] and byte < a[2] then
        breakable = false
        break
      end
    end
    out[#out + 1] = { ch, width, breakable }
    byte = byte + #ch
  end
  if cache_size > 2000 then
    cache, analysis_cache, cache_size = {}, {}, 0
  end
  cache[text], cache_size = out, cache_size + 1
  analysis_cache[text] = { conceals = conceals, hls = hls }
  return out
end

function M.width(text)
  if not text or text == "" then
    return 0
  end
  if not text:find(MARKUP) then
    return vim.api.nvim_strwidth(text)
  end
  local total = 0
  for _, c in ipairs(M.chars(text)) do
    total = total + c[2]
  end
  return total
end

return M
