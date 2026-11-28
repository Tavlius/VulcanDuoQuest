package.path = "./?.lua;" .. package.path
local H = require("harness")
local check = H.check
local F = require("dq_fixture")

-- DuoQuest's DQ1 provider (slice 3 of the R-37 build): the
-- live snapshot projection, DuoQuest's first export surface.

local function deepEq(a, b)
  if type(a) ~= type(b) then return false end
  if type(a) ~= "table" then return a == b end
  for k, v in pairs(a) do if not deepEq(v, b[k]) then return false, k end end
  for k in pairs(b) do if a[k] == nil then return false, k end end
  return true
end

local function decode(ns, line)
  local len, adler, payload = line:match("^DQ1:(%d+):([0-9a-f]+):(.+)$")
  check("envelope shape", len ~= nil, line and line:sub(1, 60))
  check("envelope len + adler over the payload",
    tonumber(len) == #payload and ns.Codec.Adler32(payload) == tonumber(adler, 16))
  local packed = ns.Codec.Base64Decode(payload)
  local raw = ns.LibDeflate:DecompressDeflate(packed)
  return ns.Codec.Deserialize(raw)
end

do
  local c = H.boot({ name = "Tavlius", myRealm = "Emberfall" })
  local ns = c.ns
  check("provider registered", ns.DQUnified ~= nil)
  check("codec loaded", ns.Codec ~= nil and ns.Codec.Serialize ~= nil and ns.LibDeflate ~= nil)
  F.inject(ns)
  F.stubLog()

  local ids = ns.DQUnified.Identities()
  local idSet = {}
  for _, id in ipairs(ids) do idSet[id] = true end
  check("identities: recorder key + partner keys as recorded",
    idSet["Tavlius-Emberfall"] and idSet["Mirel-Emberfall"] and #ids == 2)

  local line = ns.DQUnified.Section(F.context(ns))
  local rec = decode(ns, line)
  local eq, key = deepEq(rec, F.expected())
  check("names-on record equals the hand-built wire record", eq, key)
  local ff = io.open("fixtures/dq-section.txt", "r")
  check("cross-side fixture present", ff ~= nil)
  if ff then
    local fixtureLine = ff:read("*l"); ff:close()
    check("section line matches the committed cross-side fixture", line == fixtureLine)
  end

  -- The shared quest inherits your zone; the partner-only
  -- quest carries none.
  check("shared quest inherits your zone; partner-only carries none",
    rec.partners[1].quests[1].zone == "Duskwood" and rec.partners[1].quests[2].zone == nil)

  -- Names off: no name anywhere; partner is a token.
  local ctxOff = F.context(ns, { names = false })
  local recOff = decode(ns, ns.DQUnified.Section(ctxOff))
  local blob = ns.Codec.Serialize(recOff)
  check("names-off: no name survives in the record",
    blob:find("Tavlius", 1, true) == nil and blob:find("Mirel", 1, true) == nil
    and blob:find("Emberfall", 1, true) == nil, blob:sub(1, 160))
  check("names-off: you.char is P0, partner is P1",
    recOff.you.char == "P0" and recOff.partners[1].who == "P1")

  -- Codec conformance against the suite grammar: a value of
  -- every shape round-trips through Codec AND through
  -- RunBook's independent copy of the serializer grammar
  -- (asserted on the wire string itself).
  local wire = ns.Codec.Serialize({ s = "x", n = 1.5, b = true, t = { 1, 2 } })
  check("codec wire form is the suite grammar",
    wire == "{S1:bTS1:nN1.5;S1:sS1:xS1:t{N1;N1;N2;N2;}}", wire)

  -- An undeclared partner fails the section, named.
  ns.partners["Ghost-Elsewhere"] = { key = "Ghost-Elsewhere", synced = true, list = {}, quests = {} }
  local badCtx = F.context(ns)
  badCtx.tokens["Ghost-Elsewhere"] = nil
  local badLine, err = ns.DQUnified.Section(badCtx)
  check("undeclared partner fails the section, named",
    badLine == nil and err ~= nil and err:find("Ghost", 1, true) ~= nil, err)
  ns.partners["Ghost-Elsewhere"] = nil

  -- No header walk available: quests carry no zone.
  _G.GetNumQuestLogEntries, _G.GetQuestLogTitle = nil, nil
  local rec2 = decode(ns, ns.DQUnified.Section(F.context(ns)))
  check("no header walk: zones absent, quests intact",
    rec2.you.quests[1].zone == nil and #rec2.you.quests == 3)
end

-- Enhancement Cycle 1 (2026-11-28): the export's honesty
-- boundaries, from the Astra + Neon cross-audits. Each check
-- names the defect it guards; mutate.py pins the guards.
do
  local c = H.boot({ name = "Tavlius", myRealm = "Emberfall" })
  local ns = c.ns
  F.inject(ns)
  F.stubLog()

  -- The provider is reachable through the REAL shared
  -- registry, not only through the test helper.
  local reg = _G.VulcanSuiteSections
  check("provider registered in the shared registry",
    reg and reg.providers and reg.providers.DQ and reg.providers.DQ[1] ~= nil)
  check("registry refuses a fractional provider version (SimBench's contract)",
    reg.Register(1, { tag = "ZZ", version = 1.5, section = function() end }) == false)
  check("registry refuses infinite spec and version",
    reg.Register(math.huge, { tag = "ZZ", version = 2, section = function() end }) == false
    and reg.Register(1, { tag = "ZZ", version = math.huge, section = function() end }) == false)
  check("registry accepts an integer provider version",
    reg.Register(1, { tag = "ZZ", version = 2, section = function() end }) == true)
  reg.providers.ZZ = nil

  -- Stale and unknown-age partner pickups are not exported:
  -- 999 is not in the partner's current list (a leftover
  -- from an earlier session), 201's time is 0 (age unknown).
  ns.DB.partnerSeen["Mirel-Emberfall"].seenAt[999] = 1790059700
  ns.DB.partnerSeen["Mirel-Emberfall"].seenAt[201] = 0
  local rec = decode(ns, ns.DQUnified.Section(F.context(ns)))
  local pk = rec.partners[1].pickups
  check("pickups filtered to the current list, unknown ages omitted",
    pk ~= nil and #pk == 1 and pk[1].id == 103 and pk[1].at == 1790059500,
    pk and #pk)
  ns.DB.partnerSeen["Mirel-Emberfall"].seenAt[999] = nil
  ns.DB.partnerSeen["Mirel-Emberfall"].seenAt[201] = 1790059600

  -- No pickups at all: the field is absent, not an empty table.
  ns.DB.partnerSeen["Mirel-Emberfall"].seenAt = {}
  local rec2 = decode(ns, ns.DQUnified.Section(F.context(ns)))
  check("empty pickups: field omitted", rec2.partners[1].pickups == nil)
  ns.DB.partnerSeen["Mirel-Emberfall"].seenAt = { [103] = 1790059500, [201] = 1790059600 }

  -- A partner who has not listed this session is absent,
  -- however much last-session state we hold for them.
  ns.partners["Late-Emberfall"] = { key = "Late-Emberfall", synced = false,
    list = { [301] = 0 }, quests = { [301] = { title = "Stale Quest", level = 10 } } }
  local rec3 = decode(ns, ns.DQUnified.Section(F.context(ns)))
  check("unsynced partner omitted", #rec3.partners == 1 and rec3.partners[1].who == "Mirel-Emberfall")
  ns.partners["Late-Emberfall"] = nil

  -- Your own unknown-age pickup (seenAt 0) carries no time.
  ns.DB.seenAt[102] = 0
  local rec4 = decode(ns, ns.DQUnified.Section(F.context(ns)))
  check("own unknown-age pickup: no pickedUpAt", rec4.you.quests[2].pickedUpAt == nil)
  ns.DB.seenAt[102] = nil

  -- A same-realm partner's bare recorded key is declared
  -- and exported in the suite's qualified form.
  local p = ns.partners["Mirel-Emberfall"]
  ns.partners["Mirel-Emberfall"] = nil
  p.key = "Mirel"
  ns.partners["Mirel"] = p
  ns.DB.partnerSeen["Mirel"] = ns.DB.partnerSeen["Mirel-Emberfall"]
  ns.DB.partnerSeen["Mirel-Emberfall"] = nil
  local ids = ns.DQUnified.Identities()
  local found = false
  for _, id in ipairs(ids) do if id == "Mirel-Emberfall" then found = true end end
  check("bare partner key canonicalized in identities", found)
  local rec5 = decode(ns, ns.DQUnified.Section(F.context(ns)))
  check("bare partner key canonicalized in the record",
    rec5.partners[1].who == "Mirel-Emberfall" and rec5.partners[1].pickups ~= nil)

  -- Names-off scrubs identities embedded in TEXT (titles,
  -- objective labels), not just the identity fields.
  ns.mine[101].title = "Report to Mirel"
  ns.mine[101].objs[1].label = "Tavlius-Emberfall's seal recovered"
  local recOff = decode(ns, ns.DQUnified.Section(F.context(ns, { names = false })))
  local blob = ns.Codec.Serialize(recOff)
  check("names-off: no identity survives in text fields",
    blob:find("Tavlius", 1, true) == nil and blob:find("Mirel", 1, true) == nil
    and blob:find("Emberfall", 1, true) == nil, blob:sub(1, 200))
  ns.mine[101].title = "A Call to Arms"
  ns.mine[101].objs[1].label = "Defias Bandit slain"

  -- Scrubbing is whole-word for names and realms: a word
  -- that merely CONTAINS one survives; the standalone word
  -- is tokenized.
  ns.mine[101].title = "The Emberfallian Relic"
  ns.mine[103].title = "Emberfall"
  local recW = decode(ns, ns.DQUnified.Section(F.context(ns, { names = false })))
  check("names-off: substring lookalikes survive scrubbing",
    recW.you.quests[1].title == "The Emberfallian Relic", recW.you.quests[1].title)
  check("names-off: a standalone realm word is tokenized",
    recW.you.quests[3].title == "P0" or recW.you.quests[3].title == "P1",
    recW.you.quests[3].title)
  ns.mine[101].title = "A Call to Arms"
  ns.mine[103].title = "Shared Errand"

  -- Accented and pattern-magic identities scrub whole
  -- (closing round 2: a %w frontier misjudges both).
  local ctxX = F.context(ns, { names = false })
  ctxX.tokens["\195\137lodie-Emberfall"] = "P8"
  ctxX.tokens["A(b)-Emberfall"] = "P9"
  ns.mine[101].title = "Report to \195\137lodie, then A(b)"
  local recX = decode(ns, ns.DQUnified.Section(ctxX))
  check("names-off: accented and pattern-magic names scrubbed",
    recX.you.quests[1].title == "Report to P8, then P9", recX.you.quests[1].title)
  ns.mine[101].title = "A Call to Arms"

  -- A name the 48-byte title cut would slice in half is
  -- scrubbed whole first (closing round 2).
  ns.mine[101].title = string.rep("x", 38) .. "Tavlius-Emberfall"
  local recT = decode(ns, ns.DQUnified.Section(F.context(ns, { names = false })))
  check("names-off: a name crossing the title cut leaves no fragment",
    recT.you.quests[1].title:find("Tavlius", 1, true) == nil
    and recT.you.quests[1].title:find("Emberfall", 1, true) == nil,
    recT.you.quests[1].title)
  ns.mine[101].title = "A Call to Arms"

  -- The section uses the form the identities prepass
  -- declared, even if canonicalization would now produce a
  -- different one (the realm became known mid-export).
  local ctxBare = F.context(ns)
  ctxBare.tokens = { ["Tavlius-Emberfall"] = "P0", Mirel = "P1" }
  ctxBare.TokenFor = function(id) return ctxBare.tokens[id] end
  local recB = decode(ns, ns.DQUnified.Section(ctxBare))
  check("section follows the declared identity form",
    recB.partners[1].who == "Mirel", recB.partners[1].who)

  -- One-pass scrubbing: an inserted token is never
  -- rescanned (closing round 3). A partner literally named
  -- "P0" must not rewrite the exporter's token, or its own.
  local ctxC = F.context(ns, { names = false })
  ctxC.tokens["P0-Emberfall"] = "P7"
  ns.mine[101].title = "Tavlius met P0"
  local recC = decode(ns, ns.DQUnified.Section(ctxC))
  check("names-off: tokens are never rescanned",
    recC.you.quests[1].title == "P0 met P7", recC.you.quests[1].title)
  ns.mine[101].title = "A Call to Arms"

  -- A hyphenated realm is still a whole-word entry
  -- (closing round 3): "Azjol-Nerubian" is not the realm.
  ns.partners = {}
  local ctxH = F.context(ns, { names = false })
  ctxH.tokens = { ["Tavlius-Emberfall"] = "P0", ["Tavlius-Azjol-Nerub"] = "P3" }
  ctxH.TokenFor = function(id) return ctxH.tokens[id] end
  ns.mine[101].title = "The Azjol-Nerubian Relic of Azjol-Nerub"
  local recH = decode(ns, ns.DQUnified.Section(ctxH))
  check("names-off: hyphenated realm scrubbed whole-word only",
    recH.you.quests[1].title == "The Azjol-Nerubian Relic of P3", recH.you.quests[1].title)
  ns.mine[101].title = "A Call to Arms"

  -- An unread quest log fails the section, named -- it is
  -- not exported as an empty log.
  ns.mineReady = false
  local noLine, noErr = ns.DQUnified.Section(F.context(ns))
  check("unread log fails the section, named",
    noLine == nil and noErr ~= nil and noErr:find("not read", 1, true) ~= nil, noErr)
  ns.mineReady = true

  -- No join key (realm unknown): fails the section, named,
  -- instead of exporting an unjoinable record.
  local ctxNoKey = F.context(ns)   -- built while the key still reads
  local realCharKey = ns.Persist.CharKey
  ns.Persist.CharKey = function() return nil end
  local nkLine, nkErr = ns.DQUnified.Section(ctxNoKey)
  check("missing join key fails the section, named",
    nkLine == nil and nkErr ~= nil and nkErr:find("cannot name", 1, true) ~= nil, nkErr)
  ns.Persist.CharKey = realCharKey
end

-- Wire-cut partner text (closing round 4): a name crossing
-- the SENDER's truncation reaches us as a fragment. Round
-- trip a quest through the real encoder/decoder so the cut
-- is the protocol's own, then export names-off.
do
  local c = H.boot({ name = "Tavlius", myRealm = "Emberfall" })
  local ns = c.ns
  F.inject(ns)
  F.stubLog()
  local rec = { id = 777, flags = 4, level = 10,
    title = string.rep("x", 43) .. " Mirel",
    objs = { { label = string.rep("y", 55) .. " Mirel", have = 0, need = 1, done = false } } }
  local body = ns.EncodeQuest(rec)
  local fields = {}
  for f in (body:sub(3) .. "|"):gmatch("([^|]*)|") do fields[#fields + 1] = f end
  local back = ns.DecodeQuest(fields)
  check("wire fixture: the sender's cut really fragments the name",
    back ~= nil and back.title:sub(-4) == "Mire" and back.objs[1].label:sub(-4) == "Mire",
    back and back.title)
  local p = ns.partners["Mirel-Emberfall"]
  p.quests[777] = back
  p.list[777] = 4
  local function quest777(r)
    for _, q in ipairs(r.partners[1].quests) do if q.id == 777 then return q end end
  end
  local out = decode(ns, ns.DQUnified.Section(F.context(ns, { names = false })))
  local q = quest777(out)
  check("names-off: a wire-cut name fragment is tokenized (title)",
    q ~= nil and q.title == string.rep("x", 43) .. " P1", q and q.title)
  check("names-off: a wire-cut name fragment is tokenized (objective)",
    q ~= nil and q.objectives[1].text == string.rep("y", 55) .. " P1", q and q.objectives[1].text)
  local outOn = decode(ns, ns.DQUnified.Section(F.context(ns, { names = true })))
  local qOn = quest777(outOn)
  check("names-on: the fragment passes through untouched",
    qOn ~= nil and qOn.title:sub(-4) == "Mire", qOn and qOn.title)

  -- Round 5a: an earlier full name in the same field must
  -- not shrink the field past the budget check -- the raw
  -- wire length decides.
  p.quests[888] = { id = 888, flags = 4, level = 10, objs = {},
    title = "Mirel " .. string.rep("x", 38) .. " Mir" }
  p.list[888] = 4
  local out5 = decode(ns, ns.DQUnified.Section(F.context(ns, { names = false })))
  local q888
  for _, qq in ipairs(out5.partners[1].quests) do if qq.id == 888 then q888 = qq end end
  check("names-off: fragment tokenized despite an earlier scrubbed name",
    q888 ~= nil and q888.title == "P1 " .. string.rep("x", 38) .. " P1", q888 and q888.title)

  -- Round 5b: the sender's UTF-8-safe cut can land up to 3
  -- bytes under the budget and still carry a fragment.
  local rec8 = { id = 889, flags = 4, level = 10, title = "T",
    objs = { { label = string.rep("y", 55) .. " Mir\195\137lodie", have = 0, need = 1, done = false } } }
  local body8 = ns.EncodeQuest(rec8)
  local fields8 = {}
  for f in (body8:sub(3) .. "|"):gmatch("([^|]*)|") do fields8[#fields8 + 1] = f end
  local back8 = ns.DecodeQuest(fields8)
  check("wire fixture: the UTF-8-safe cut lands under budget",
    back8 ~= nil and #back8.objs[1].label == 59 and back8.objs[1].label:sub(-3) == "Mir",
    back8 and #back8.objs[1].label)
  p.quests[889] = back8
  p.list[889] = 4
  local out8 = decode(ns, ns.DQUnified.Section(F.context(ns, { names = false })))
  local q889
  for _, qq in ipairs(out8.partners[1].quests) do if qq.id == 889 then q889 = qq end end
  check("names-off: fragment tokenized under a UTF-8-shortened cut",
    q889 ~= nil and q889.objectives[1].text == string.rep("y", 55) .. " P1",
    q889 and q889.objectives[1].text)

  -- Round 6: a fragment can itself contain a whole-word
  -- part of another identity ("Alice-Azjol-Ner", cut from
  -- the full key Alice-Azjol-Nerub, with Azjol also the
  -- bare name of Azjol-Elsewhere). The fragment must be
  -- recognized on the raw text, whole -- scrubbing first
  -- would leave "P2-P3-Ner" and leak the realm fragment.
  local rec9 = { id = 790, flags = 4, level = 10, objs = {},
    title = string.rep("x", 32) .. " Alice-Azjol-Nerub" }
  local body9 = ns.EncodeQuest(rec9)
  local fields9 = {}
  for f in (body9:sub(3) .. "|"):gmatch("([^|]*)|") do fields9[#fields9 + 1] = f end
  local back9 = ns.DecodeQuest(fields9)
  ns.partners["Alice-Azjol-Nerub"] = { key = "Alice-Azjol-Nerub", synced = true,
    list = { [790] = 4 }, quests = { [790] = back9 } }
  ns.partners["Azjol-Elsewhere"] = { key = "Azjol-Elsewhere", synced = true, list = {}, quests = {} }
  local ctx9 = F.context(ns, { names = false })
  ctx9.tokens["Alice-Azjol-Nerub"] = "P2"
  ctx9.tokens["Azjol-Elsewhere"] = "P3"
  local out9 = decode(ns, ns.DQUnified.Section(ctx9))
  local q790
  for _, pp in ipairs(out9.partners) do
    for _, qq in ipairs(pp.quests) do if qq.id == 790 then q790 = qq end end
  end
  check("names-off: a composite fragment is tokenized whole",
    q790 ~= nil and q790.title == string.rep("x", 32) .. " P2", q790 and q790.title)
end

os.exit(H.summary("DuoQuest unified") and 0 or 1)
