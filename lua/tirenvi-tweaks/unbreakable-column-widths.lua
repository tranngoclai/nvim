-- tirenvi sizes columns by weight only, so a column can end up narrower than a code span or link
-- in it. word_wrap then has to cut that construct across grid lines, where treesitter no longer
-- sees it whole and shows it raw (backticks and all). After tirenvi computes the widths, widen
-- such a column to its longest unbreakable run, taking the room from columns that have some to
-- spare, within the same total width.
local M = {}

local visible = require("tirenvi-tweaks.markdown-visible-width")

local MIN_WIDTH = 2
local KEEP = 8 -- a donor column keeps at least this much (or its full width if narrower)

-- Longest run of a cell that word_wrap may not break (a word, or an atomic construct).
local function longest_run(cell, lf)
  local best = 0
  for _, part in ipairs(vim.split(cell or "", lf, { plain = true })) do
    local run = 0
    for _, c in ipairs(visible.chars(part)) do
      if c[1] == " " and c[3] then
        run = 0
      else
        run = run + c[2]
        best = math.max(best, run)
      end
    end
  end
  return best
end

-- Per column: longest unbreakable run, and the least width it gives up as a donor.
local function needs(block, lf)
  local run, floor = {}, {}
  for _, record in ipairs(block.records) do
    for icol, cell in ipairs(record.row or {}) do
      run[icol] = math.max(run[icol] or 0, longest_run(cell, lf))
      floor[icol] = math.max(floor[icol] or MIN_WIDTH, math.min(visible.width(cell or ""), KEEP))
    end
  end
  for icol, r in pairs(run) do
    floor[icol] = math.max(floor[icol], r)
  end
  return run, floor
end

function M.adjust(block, lf)
  local columns = block.attr and block.attr.columns
  if not columns or #columns < 2 then
    return
  end
  local run, floor = needs(block, lf)
  for icol, col in ipairs(columns) do
    local deficit = (run[icol] or 0) - (col.width or 0)
    while deficit > 0 do
      -- Donor: the column with the most room above its floor.
      local donor, spare = nil, 0
      for j, other in ipairs(columns) do
        if j ~= icol then
          local room = other.width - (floor[j] or MIN_WIDTH)
          if room > spare then
            donor, spare = j, room
          end
        end
      end
      if not donor then
        break
      end
      local take = math.min(deficit, math.max(1, math.floor(spare / 2)))
      columns[donor].width = columns[donor].width - take
      col.width = col.width + take
      deficit = deficit - take
    end
  end
end

function M.setup()
  local layout = require("tirenvi.width.layout")
  local lf = require("tirenvi.config").marks.lf
  local compute = layout.compute
  layout.compute = function(winid, tirdoc, ...)
    compute(winid, tirdoc, ...)
    for _, block in ipairs(tirdoc.blocks or {}) do
      if block.kind == "grid" then
        local mode = require("tirenvi.core.attr").get_wrap_mode(block.attr)
        if mode == "wrap_auto" or mode == "wrap_fit" then
          M.adjust(block, lf)
        end
      end
    end
  end
end

return M
