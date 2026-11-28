package.path = "./?.lua;" .. package.path
-- Generates the committed cross-side fixtures from the shared
-- fixture: fixtures/dq-section.txt (the names-on/labels-on
-- DQ1 line) and fixtures/dq-wire.json (the expected record as
-- canonical JSON). Run by hand when the fixture changes; the
-- determinism check in tests_unified.lua guards drift.
local H = require("harness")
local F = require("dq_fixture")

local c = H.boot({ name = "Tavlius", myRealm = "Emberfall" })
local ns = c.ns
F.inject(ns)
F.stubLog()
local line = assert(ns.DQUnified.Section(F.context(ns)))

local function esc(s) return (s:gsub('[%z\1-\31\\"]', function(ch)
  if ch == '"' then return '\\"' end
  if ch == '\\' then return '\\\\' end
  return string.format('\\u%04x', ch:byte())
end)) end
local function json(v)
  local t = type(v)
  if t == "string" then return '"' .. esc(v) .. '"'
  elseif t == "number" then return string.format("%.17g", v)
  elseif t == "boolean" then return v and "true" or "false"
  elseif t == "table" then
    local n = #v
    local isArr = n > 0
    if isArr then for k in pairs(v) do if type(k) ~= "number" then isArr = false break end end end
    if isArr then
      local parts = {}
      for i = 1, n do parts[i] = json(v[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    local parts = {}
    for i, k in ipairs(keys) do parts[i] = '"' .. esc(k) .. '":' .. json(v[k]) end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  error("json: " .. t)
end

local f1 = assert(io.open("fixtures/dq-section.txt", "w"))
f1:write(line .. "\n"); f1:close()
local f2 = assert(io.open("fixtures/dq-wire.json", "w"))
f2:write(json(F.expected()) .. "\n"); f2:close()
print("dq fixtures written")
