-- Link URL ids per buffer: `‡N` -> what was between the link's `(` and `)`. The map of a file
-- buffer is also saved under stdpath("state"), so a buffer recovered from a swap file after a
-- crash still resolves its ids. A URL keeps its id across sessions, so the saved map only grows
-- by the distinct URLs the file has held.
local M = {}

local api = vim.api
local dir = vim.fn.stdpath("state") .. "/tirenvi-links"
local stores = {} -- buf -> { urls = { [id] = inner }, ids = { [inner] = id } }

local function file_of(path)
  return dir .. "/" .. vim.fn.sha256(path):sub(1, 32) .. ".json"
end

local function load(path)
  local f = path ~= "" and io.open(file_of(path), "r")
  if not f then
    return {}
  end
  local ok, data = pcall(vim.json.decode, f:read("*a"))
  f:close()
  if not ok or type(data) ~= "table" or type(data.urls) ~= "table" then
    return {}
  end
  local urls = {}
  for _, inner in ipairs(data.urls) do
    if type(inner) ~= "string" then
      break
    end
    urls[#urls + 1] = inner
  end
  return urls
end

local function save(buf, s)
  local path = api.nvim_buf_get_name(buf)
  if path == "" then
    return
  end
  vim.fn.mkdir(dir, "p")
  local file = file_of(path)
  local tmp = file .. ".tmp"
  local data = vim.json.encode({ path = path, urls = s.urls })
  if vim.fn.writefile({ data }, tmp) == 0 then
    vim.uv.fs_rename(tmp, file)
  end
end

local function norm(buf)
  return (buf == nil or buf == 0) and api.nvim_get_current_buf() or buf
end

function M.get(buf)
  buf = norm(buf)
  local s = stores[buf]
  if not s then
    s = { urls = load(api.nvim_buf_get_name(buf)), ids = {} }
    for id, inner in ipairs(s.urls) do
      s.ids[inner] = s.ids[inner] or id
    end
    stores[buf] = s
  end
  return s
end

-- Id for `inner`, created (and saved) on first use.
function M.add(buf, inner)
  buf = norm(buf)
  local s = M.get(buf)
  local id = s.ids[inner]
  if not id then
    id = #s.urls + 1
    s.urls[id], s.ids[inner] = inner, id
    save(buf, s)
  end
  return id
end

function M.url(buf, id)
  return M.get(buf).urls[id]
end

function M.forget(buf)
  stores[buf] = nil
end

return M
