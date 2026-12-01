-- The tweaks wrap internal functions of tirenvi and render-markdown. Check they still exist
-- before patching: after a plugin update renames or drops one, warn once and leave the plugin
-- unpatched instead of failing half-way. Both plugins are pinned in lua/plugins/markdown.lua.
local M = {}

-- { module, field, ... }: module.field (and nested fields) must be a function.
local TIRENVI = {
  { "tirenvi.core.cell", "wrap" },
  { "tirenvi.core.cell", "get_max_width" },
  { "tirenvi.core.cell", "fill_padding" },
  { "tirenvi.core.attr", "get_wrap_mode" },
  { "tirenvi.width.layout", "compute" },
  { "tirenvi.io.buf_state", "get_win_span" },
  { "tirenvi.io.buf_state", "is_tirbuf" },
  { "tirenvi.io.context", "from_buf" },
  { "tirenvi.app.common", "to_flat" },
  { "tirenvi.app.common", "doc_to_buflines" },
  { "tirenvi.app.redraw", "cmd_redraw" },
  { "tirenvi.app.parse", "toggle" },
  { "tirenvi.parser.flat_parser", "unparse" },
}

local RENDER_MARKDOWN = {
  { "render-markdown.core.ui", "updater", "hide" },
  { "render-markdown.core.ui", "updater", "display" },
}

local function missing(list)
  local out = {}
  for _, spec in ipairs(list) do
    local ok, value = pcall(require, spec[1])
    for i = 2, #spec do
      value = ok and type(value) == "table" and value[spec[i]] or nil
    end
    if type(value) ~= "function" then
      out[#out + 1] = table.concat(spec, ".")
    end
  end
  return out
end

-- true when every internal is there; otherwise warns and returns false.
local function check(name, list)
  local gone = missing(list)
  local marks_ok = name ~= "tirenvi"
    or (pcall(require, "tirenvi.config") and type(require("tirenvi.config").marks) == "table")
  if not marks_ok then
    gone[#gone + 1] = "tirenvi.config.marks"
  end
  if #gone == 0 then
    return true
  end
  vim.notify(
    ("tirenvi-tweaks: %s internals changed, its patches are off. Missing: %s"):format(name, table.concat(gone, ", ")),
    vim.log.levels.WARN
  )
  return false
end

function M.tirenvi()
  return check("tirenvi", TIRENVI)
end

function M.render_markdown()
  return check("render-markdown", RENDER_MARKDOWN)
end

return M
