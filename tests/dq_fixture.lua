-- The shared fixture for DuoQuest's unified-export tests:
-- a live snapshot injected into the booted addon (your quest
-- log in ns.mine, one partner in ns.partners), the classic
-- log-header walk stub, the export context builder, and the
-- hand-built expected wire record. The cross-side fixture
-- files are generated from this fixture by gen_dq_fixture.lua.
local F = {}

local LONG_TITLE = "The Legend of Stalvan and the Ring of the Archbishop Benedictus"

function F.inject(ns)
  ns.mineReady = true   -- the fixture's log has been read
  ns.mine = {
    [101] = { id = 101, title = "A Call to Arms", level = 20, flags = 0,
      objs = { { label = "Defias Bandit slain", have = 3, need = 10, done = false } } },
    [102] = { id = 102, title = LONG_TITLE, level = 25, flags = 1, objs = {} },
    [103] = { id = 103, title = "Shared Errand", level = 18, flags = 0, objs = {} },
  }
  ns.partners = {
    ["Mirel-Emberfall"] = {
      key = "Mirel-Emberfall", synced = true,
      list = { [103] = 0, [201] = 1 },
      quests = {
        [103] = { title = "Shared Errand", level = 18 },
        [201] = { title = "Partner Only Quest", level = 30 },
      },
    },
  }
  ns.DB = ns.DB or {}
  ns.DB.seenAt = { [101] = 1790059000 }
  ns.DB.partnerSeen = {
    ["Mirel-Emberfall"] = { seenAt = { [103] = 1790059500, [201] = 1790059600 } },
  }
end

-- The classic log walk: two headers, your quests under them.
function F.stubLog()
  local entries = {
    { title = "Westfall", header = true },
    { title = "A Call to Arms", id = 101 },
    { title = LONG_TITLE, id = 102 },
    { title = "Duskwood", header = true },
    { title = "Shared Errand", id = 103 },
  }
  _G.GetNumQuestLogEntries = function() return #entries end
  _G.GetQuestLogTitle = function(i)
    local e = entries[i]
    if not e then return nil end
    return e.title, 0, nil, e.header and 1 or nil, nil, nil, nil, e.id
  end
end

function F.context(ns, opts)
  opts = opts or {}
  local ids = ns.DQUnified.Identities()
  local exporter = ns.Persist.CharKey()
  local rest = {}
  for _, id in ipairs(ids) do if id ~= exporter then rest[#rest + 1] = id end end
  table.sort(rest)
  local tokens = { [exporter] = "P0" }
  for i, id in ipairs(rest) do tokens[id] = "P" .. i end
  return {
    names = opts.names ~= false, notes = opts.labels ~= false,
    tokens = tokens, made = 1790060000,
    exporter = exporter, namespace = "dq", spec = "DQ1",
    TokenFor = function(id) return tokens[id] end,
  }
end

function F.expected()
  return {
    addon = "VulcanDuoQuest", format = 1, made = 1790060000, version = "dev",
    policy = { names = true, labels = true },
    you = {
      char = "Tavlius-Emberfall",
      quests = {
        { id = 101, title = "A Call to Arms", level = 20, zone = "Westfall", pickedUpAt = 1790059000,
          objectives = { { text = "Defias Bandit slain", have = 3, need = 10 } } },
        { id = 102, title = "The Legend of Stalvan and the Ring of the Archbi",
          level = 25, complete = true, zone = "Westfall" },
        { id = 103, title = "Shared Errand", level = 18, zone = "Duskwood" },
      },
    },
    partners = {
      { who = "Mirel-Emberfall", pickups = {
        { id = 103, at = 1790059500 },
        { id = 201, at = 1790059600 },
      }, quests = {
        { id = 103, title = "Shared Errand", level = 18, zone = "Duskwood" },
        { id = 201, title = "Partner Only Quest", level = 30, complete = true },
      } },
    },
  }
end

return F
