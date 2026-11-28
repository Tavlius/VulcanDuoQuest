-- DuoQuest: the suite wire codec (Vulcan Suite).
--
-- The suite's shared serializer + checksum + base64, copied
-- into this addon per the suite codec rule (one spec-versioned
-- module, copied into each addon, conformance fixtures pinning
-- the copies together). DuoQuest had no serializer of its own;
-- this copy is RunBook's, verbatim in the codec functions,
-- exposed as ns.Codec. The grammar: string S<len>:<bytes>,
-- number N<%.17g>;, boolean T/F, table { sorted key/value
-- pairs } (number keys before string keys).
local _, ns = ...
local P = {}
ns.Codec = P

local MAX_DEPTH = 20

-- Serializer: plain data only (tables, strings, finite numbers, booleans).
-- Reading never runs pasted text as code.
---------------------------------------------------------------------------
local function KeyOrder(a, b)
  local ta, tb = type(a), type(b)
  if ta ~= tb then return ta == "number" end
  return a < b
end

local function Write(v, out, depth)
  local t = type(v)
  if t == "string" then
    out[#out + 1] = "S" .. #v .. ":" .. v
  elseif t == "number" then
    if v ~= v or v == math.huge or v == -math.huge then error("a number isn't finite", 0) end
    out[#out + 1] = "N" .. string.format("%.17g", v) .. ";"
  elseif t == "boolean" then
    out[#out + 1] = v and "T" or "F"
  elseif t == "table" then
    if depth > MAX_DEPTH then error("data nested too deeply", 0) end
    out[#out + 1] = "{"
    local keys = {}
    for k in pairs(v) do
      local kt = type(k)
      if kt ~= "string" and kt ~= "number" then error("a " .. kt .. " key can't be saved", 0) end
      keys[#keys + 1] = k
    end
    table.sort(keys, KeyOrder)
    for _, k in ipairs(keys) do
      Write(k, out, depth + 1)
      Write(v[k], out, depth + 1)
    end
    out[#out + 1] = "}"
  else
    error("a " .. t .. " can't be saved", 0)
  end
end

function P.Serialize(v)
  local out = {}
  Write(v, out, 0)
  return table.concat(out)
end

-- Returns value, next position; or nil when the text is malformed.
local function Read(s, i, depth)
  local c = s:sub(i, i)
  if c == "S" then
    local len, j = s:match("^(%d+):()", i + 1)
    if not len or #len > 9 then return nil end
    local last = j + tonumber(len) - 1
    if last > #s then return nil end
    return s:sub(j, last), last + 1
  elseif c == "N" then
    local num, j = s:match("^([%d%.eE%+%-]+);()", i + 1)
    local n = num and #num <= 32 and tonumber(num)
    if not n or n ~= n or n == math.huge or n == -math.huge then return nil end
    return n, j
  elseif c == "T" then
    return true, i + 1
  elseif c == "F" then
    return false, i + 1
  elseif c == "{" then
    if depth > MAX_DEPTH then return nil end
    local t = {}
    i = i + 1
    while true do
      if s:sub(i, i) == "}" then return t, i + 1 end
      local k, v
      k, i = Read(s, i, depth + 1)
      if k == nil or (type(k) ~= "string" and type(k) ~= "number") then return nil end
      v, i = Read(s, i, depth + 1)
      if v == nil then return nil end
      t[k] = v
    end
  end
  return nil
end

function P.Deserialize(s)
  local v, nextPos = Read(s, 1, 0)
  if v == nil or nextPos ~= #s + 1 then return nil end
  return v
end

---------------------------------------------------------------------------
-- Checksum and text encoding (Lua 5.1 has no bit operators: plain arithmetic)
---------------------------------------------------------------------------
function P.Adler32(s)
  local a, b = 1, 0
  for i = 1, #s do
    a = (a + s:byte(i)) % 65521
    b = (b + a) % 65521
  end
  return b * 65536 + a
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64_INDEX = {}
for i = 1, 64 do B64_INDEX[B64:byte(i)] = i - 1 end

function P.Base64Encode(s)
  local out = {}
  for i = 1, #s, 3 do
    local a, b, c = s:byte(i, i + 2)
    local n = a * 65536 + (b or 0) * 256 + (c or 0)
    local d1, d2 = math.floor(n / 262144) % 64, math.floor(n / 4096) % 64
    local d3, d4 = math.floor(n / 64) % 64, n % 64
    out[#out + 1] = B64:sub(d1 + 1, d1 + 1) .. B64:sub(d2 + 1, d2 + 1)
      .. (b and B64:sub(d3 + 1, d3 + 1) or "=") .. (c and B64:sub(d4 + 1, d4 + 1) or "=")
  end
  return table.concat(out)
end

function P.Base64Decode(s)
  if #s % 4 ~= 0 then return nil end
  local pad = s:match("(=*)$")
  if #pad > 2 then return nil end
  local body = s:sub(1, #s - #pad)
  if body:find("[^%w%+/]") then return nil end
  body = body .. string.rep("A", #pad)
  local out = {}
  for i = 1, #body, 4 do
    local n = 0
    for j = 0, 3 do n = n * 64 + B64_INDEX[body:byte(i + j)] end
    out[#out + 1] = string.char(math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
  end
  local raw = table.concat(out)
  return raw:sub(1, #raw - #pad)
end

---------------------------------------------------------------------------
