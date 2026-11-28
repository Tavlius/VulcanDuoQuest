-- DuoQuest: the DQ section of the suite's unified export
-- (VSU1) -- DuoQuest's first export surface. DuoQuest
-- registers one provider with the shared registry
-- (VulcanSuiteSections, installed by whichever suite addon
-- touches it first -- the install below is the same contract
-- SimBench installs, so load order never matters). The
-- payload is a PROJECTION of the live snapshot at export
-- time: your quest log (zones from the log's headers, walked
-- at export time) and each partner's current list. The one
-- persisted thing it carries is pickup times (when your
-- client first saw each quest picked up -- your own from
-- DB.seenAt, a partner's from DB.partnerSeen), and only for
-- quests in the current lists; a time of 0 means "age
-- unknown" in the recorder and is never exported. A partner
-- whose list has not arrived this session is not exported
-- at all: a stale list must not wear a fresh timestamp.
-- Serialized with the suite codec (Codec.lua), compressed
-- with the suite LibDeflate copy, base64'd.
local _, ns = ...
local C = ns.Codec
local P = ns.Persist

---------------------------------------------------------------------------
-- The shared registry contract (the same install SimBench
-- performs; whoever loads first stands it up).
---------------------------------------------------------------------------
local REG_KEY = "VulcanSuiteSections"

local function Registry()
  local r = _G[REG_KEY]
  if type(r) ~= "table" then r = {}; _G[REG_KEY] = r end
  if type(r.providers) ~= "table" then r.providers = {} end
  if type(r.Register) ~= "function" then
    r.Register = function(spec, provider)
      -- (A positive finite integer: math.huge passes a
      -- floor check, and NaN fails every comparison.)
      local function IsPosInt(v)
        return type(v) == "number" and v >= 1 and v == math.floor(v) and v < math.huge
      end
      if not IsPosInt(spec) then return false end
      if type(provider) ~= "table" then return false end
      local tag = provider.tag
      if type(tag) ~= "string" or not tag:match("^[A-Z][A-Z]$") then return false end
      if tag == "SB" then return false end   -- SB is SimBench's own section
      if not IsPosInt(provider.version) then return false end
      if type(provider.section) ~= "function" then return false end
      local bySpec = r.providers[tag]
      if type(bySpec) ~= "table" then bySpec = {}; r.providers[tag] = bySpec end
      bySpec[spec] = provider
      return true
    end
  end
  return r
end

---------------------------------------------------------------------------
-- Identities: the recorder's qualified key, and every
-- partner key CANONICALIZED to the suite form. DuoQuest's
-- own key form is "Name" on your realm, "Name-Realm" on
-- another; the suite's identity form (SimBench's CharKey,
-- the VSU1 header) is always "Name-Realm". A bare partner
-- key is on your realm by construction, so it is qualified
-- with your realm at this boundary -- the recorded key
-- itself (and the DB.partnerSeen lookup) stays as recorded.
---------------------------------------------------------------------------
local function Canonical(key)
  if type(key) ~= "string" or key:find("-") then return key end
  local me = P and P.CharKey and P.CharKey()
  local realm = me and me:match("-(.+)$")
  if realm then return key .. "-" .. realm end
  return key
end

local function Identities()
  local seen, out = {}, {}
  local function add(id)
    if type(id) == "string" and id ~= "" and not seen[id] then
      seen[id] = true
      out[#out + 1] = id
    end
  end
  add(P and P.CharKey and P.CharKey())
  for key in pairs(ns.partners or {}) do add(Canonical(key)) end
  return out
end

-- Quest zones from the log's headers, walked at export time
-- (the classic log API; when the client offers no header
-- walk, quests carry no zone -- a named limit, never a guess).
local function ZoneWalk()
  if type(GetNumQuestLogEntries) ~= "function" or type(GetQuestLogTitle) ~= "function" then
    return {}
  end
  local zones, current = {}, nil
  local n = GetNumQuestLogEntries()
  if type(n) ~= "number" then return {} end
  for i = 1, n do
    local title, _, _, isHeader, _, _, _, id = GetQuestLogTitle(i)
    if isHeader then
      current = title
    elseif type(id) == "number" and current then
      zones[id] = current
    end
  end
  return zones
end

local function HasFlag(flags, flag)
  return type(flags) == "number" and flag and flags % (flag * 2) >= flag or false
end

local TITLE_BYTES = 48
local function WireTitle(title)
  if type(title) ~= "string" then return nil end
  if ns.Truncate then return (ns.Truncate(title, TITLE_BYTES):gsub("%s+$", "")) end
  return title:sub(1, TITLE_BYTES)
end

---------------------------------------------------------------------------
-- The projection. Every identity it touches must be one the
-- identities phase declared; an undeclared partner fails the
-- section, named.
---------------------------------------------------------------------------
local function AddonVersion()
  if type(GetAddOnMetadata) == "function" then
    local ok, v = pcall(GetAddOnMetadata, "VulcanDuoQuest", "Version")
    if ok and type(v) == "string" and v ~= "" and v ~= "@project-version@" then return v end
  end
  return "dev"
end

local function Section(ctx)
  if not C or not C.Serialize or not ns.LibDeflate then
    return nil, "DuoQuest's suite codec is not loaded"
  end
  local names = ctx.names ~= false
  local declared = ctx.tokens or {}
  local function ident(id)
    if id == nil then return nil end
    if not declared[id] then return nil, "undeclared identity: " .. tostring(id) end
    if names then return id end
    return ctx.TokenFor(id)
  end

  -- Names-off must hold for TEXT too, not just identity
  -- fields: a quest title, objective label or zone can carry
  -- a character's name ("Report to Mirel"). Every declared
  -- identity -- full key, bare name, realm -- is replaced by
  -- its token in every exported string. Longest first, so a
  -- full key is replaced before its parts.
  local scrub, subs
  local function IsWordByte(b)
    return b ~= nil and (b >= 128 or (b >= 48 and b <= 57) or (b >= 65 and b <= 90)
      or (b >= 97 and b <= 122) or b == 95)
  end
  if not names then
    subs = {}
    for id, token in pairs(declared) do
      if type(token) == "string" then
        -- (whole is recorded per entry, never guessed from
        -- the text: a realm can itself contain "-", e.g.
        -- Azjol-Nerub, and is still a whole-word entry.)
        subs[#subs + 1] = { what = id, with = token, whole = false }
        local bare, realm = id:match("^([^-]+)-(.+)$")
        if bare then
          subs[#subs + 1] = { what = bare, with = token, whole = true }
          subs[#subs + 1] = { what = realm, with = token, whole = true }
        end
      end
    end
    table.sort(subs, function(a, b) return #a.what > #b.what end)
    -- Replacement is a plain-text scan, not a pattern: names
    -- can hold pattern-magic characters and accents, and a
    -- pattern's %w frontier misjudges both (an accented name
    -- starts with a non-%w byte, so %f[%w] never fires). A
    -- bare name or a realm is replaced only as a whole word:
    -- the bytes around it must not be word bytes, where a
    -- byte >= 128 counts as one (part of a UTF-8 character) --
    -- "Emberfallian" is not the realm, "Mirella" is not
    -- Mirel, but "Élodie" is a whole word. A full key is
    -- replaced anywhere (its "-" bounds it in practice). A
    -- whole-word realm collision in text ("Blackrock Depths"
    -- on the Blackrock realm) is still tokenized: the
    -- names-off contract is that the realm string not survive.
    -- ONE pass over the text, longest match first at each
    -- position: an inserted token is never rescanned, so a
    -- token that happens to read like a name (a partner
    -- literally named "P0") cannot be rewritten by a later
    -- substitution -- sequential passes corrupted exactly
    -- that case. Boundaries are judged on the original text.
    -- (protectTail: that many final bytes -- a token the
    -- fragment pass just appended -- are emitted verbatim
    -- and never matched against.)
    scrub = function(text, protectTail)
      if type(text) ~= "string" then return text end
      local out, i, n = {}, 1, #text
      local limit = n - (protectTail or 0)
      while i <= n do
        if i > limit then out[#out + 1] = text:sub(i) break end
        local emitted = false
        for _, s in ipairs(subs) do
          if i + #s.what - 1 <= limit and text:sub(i, i + #s.what - 1) == s.what then
            local ok = true
            if s.whole then
              if IsWordByte(i > 1 and text:byte(i - 1) or nil)
                or IsWordByte(text:byte(i + #s.what)) then ok = false end
            end
            if ok then
              out[#out + 1] = s.with
              i = i + #s.what
              emitted = true
              break
            end
          end
        end
        if not emitted then
          out[#out + 1] = text:sub(i, i)
          i = i + 1
        end
      end
      return table.concat(out)
    end
  else
    scrub = function(text) return text end
  end

  local zones = ZoneWalk()
  -- Partner text arrives ALREADY cut by the sender's wire
  -- encoder (titles at 48 bytes, objective labels at one of
  -- 60/40/28/18/10), so a name crossing that cut reaches us
  -- as a fragment no substitution can match ("... Mire").
  -- When a partner field's length equals a possible wire
  -- budget and it ends with such a fragment (>= 3 bytes, a
  -- proper prefix of an identity, starting at a word
  -- boundary), the fragment is tokenized too. A complete
  -- field that merely ends in such a word at exactly a
  -- budget length is tokenized as well -- the conservative
  -- side of the names-off contract, noted in the README.
  local TITLE_BUDGETS = { 48 }
  local LABEL_BUDGETS = { 60, 40, 28, 18, 10 }
  -- Eligibility is judged on the RAW wire length, not the
  -- scrubbed length (a token is shorter than the name it
  -- replaced), and a budget counts as met up to 3 bytes
  -- short: the sender's Truncate stops early rather than
  -- split a UTF-8 character, so a cut field can land at
  -- budget-1..budget-3.
  local function atBudget(rawLen, budgets)
    for _, b in ipairs(budgets) do
      if rawLen <= b and rawLen >= b - 3 then return true end
    end
    return false
  end
  -- Runs on the RAW wire text, BEFORE scrub: a fragment can
  -- itself contain a whole-word part of another identity
  -- ("Alice-Azjol-Ner", cut from Alice-Azjol-Nerub), and
  -- scrubbing first would replace the parts and leave the
  -- rest unrecognizable. Returns the text and the byte
  -- count of the token it appended (0 when none), so the
  -- scrub pass can leave that token untouched.
  local function scrubFragment(text, budgets, rawLen)
    if not subs or type(text) ~= "string" or not atBudget(rawLen, budgets) then return text, 0 end
    local best
    for _, s in ipairs(subs) do
      local maxK = math.min(#s.what - 1, #text)
      for k = maxK, 3, -1 do
        if text:sub(-k) == s.what:sub(1, k) then
          local start = #text - k + 1
          if start == 1 or not IsWordByte(text:byte(start - 1)) then
            if not best or k > best.k then best = { k = k, with = s.with } end
          end
          break
        end
      end
    end
    if best then return text:sub(1, #text - best.k) .. best.with, #best.with end
    return text, 0
  end

  local function projectQuest(q, zone, wire)
    local title = q.title
    if wire then
      local frag, ins = scrubFragment(title, TITLE_BUDGETS, #(title or ""))
      title = scrub(frag, ins)
    else
      title = scrub(title)
    end
    local out = {
      -- (Scrub BEFORE truncating: a name the 48-byte cut
      -- would slice in half must be replaced whole, first --
      -- truncating first would leave a name fragment no
      -- substitution can match.)
      id = q.id, title = WireTitle(title), level = q.level,
      complete = HasFlag(q.flags, ns.F_COMPLETE) or nil,
      failed = HasFlag(q.flags, ns.F_FAILED) or nil,
      zone = scrub(zone),
    }
    if type(q.objs) == "table" and #q.objs > 0 then
      local objs = {}
      for i, o in ipairs(q.objs) do
        local label = o.label
        if wire then
          local frag, ins = scrubFragment(label, LABEL_BUDGETS, #(label or ""))
          label = scrub(frag, ins)
        else
          label = scrub(label)
        end
        objs[i] = { text = label, have = o.have, need = o.need, done = o.done or nil }
      end
      out.objectives = objs
    end
    return out
  end

  -- An unread log is not an empty log, and a section without
  -- its join key (this character's qualified name, the key
  -- the container header and the SB section join on) is a
  -- record that cannot be joined: both fail the section,
  -- named, instead of exporting a confident-looking guess.
  if not ns.mineReady then
    return nil, "DuoQuest has not read your quest log yet; there is nothing honest to export"
  end
  local rawChar = P and P.CharKey and P.CharKey()
  if not rawChar then
    return nil, "DuoQuest cannot name this character yet (its realm is unknown); try the export again in a moment"
  end
  local char, err = ident(rawChar)
  if err then return nil, err end
  local mine = {}
  for id, q in pairs(ns.mine or {}) do
    if type(q) == "table" then mine[#mine + 1] = projectQuest(q, zones[id]) end
  end
  table.sort(mine, function(a, b) return (a.id or 0) < (b.id or 0) end)
  -- Your own pickup times ride with your quests (the same
  -- metadata class as partnerSeen, named in the brief's DQ1).
  local mySeen = ns.DB and ns.DB.seenAt
  if type(mySeen) == "table" then
    for _, q in ipairs(mine) do
      -- (0 = "age unknown" in the recorder: never exported
      -- as if it were a pickup time.)
      if type(mySeen[q.id]) == "number" and mySeen[q.id] > 0 then q.pickedUpAt = mySeen[q.id] end
    end
  end

  local partners = {}
  for key, p in pairs(ns.partners or {}) do
    -- Only a partner whose list has arrived THIS session is
    -- current. One who has not listed yet (or is resyncing
    -- after a reload) still holds last session's list in our
    -- tables; exporting it under today's timestamp would
    -- present stale data as current, so they are absent --
    -- the same absence the section uses for "not installed".
    if type(p) == "table" and p.synced then
      -- The identities prepass declared one form of this
      -- key; use THAT form, whichever it is. (If the realm
      -- became known between the prepass and here, Canonical
      -- would now qualify a key the prepass declared bare --
      -- the declared form is the one the tokens were frozen
      -- for, and consistency with it outranks form.)
      local declaredForm = Canonical(key)
      if not declared[declaredForm] then declaredForm = key end
      local who, werr = ident(declaredForm)
      if werr then return nil, werr end
      local ids = {}
      for id in pairs(p.list or {}) do ids[id] = true end
      for id in pairs(p.quests or {}) do ids[id] = true end
      local quests = {}
      for id in pairs(ids) do
        local detail = (p.quests or {})[id] or {}
        local flags = (p.list or {})[id]
        local q = projectQuest({
          id = id, title = detail.title, level = detail.level,
          flags = type(flags) == "number" and flags or detail.flags,
          objs = detail.objs,
        }, (ns.mine and ns.mine[id]) and zones[id] or nil, true)   -- shared quests inherit your zone; partner text is wire-cut
        quests[#quests + 1] = q
      end
      table.sort(quests, function(a, b) return (a.id or 0) < (b.id or 0) end)
      local prec = { who = who, quests = quests }
      -- partnerSeen is part of the DQ1 record set (the brief's
      -- section 2): when your client first saw this partner
      -- pick up each quest. Only quests in the partner's
      -- current list, and only real times (0 = age unknown):
      -- the saved table outlives the list it describes (it is
      -- kept across sessions), so an unfiltered copy would
      -- export pickups for quests they no longer have --
      -- including quests from sessions this export never saw.
      local seen = ns.DB and ns.DB.partnerSeen and ns.DB.partnerSeen[key]
      if type(seen) == "table" and type(seen.seenAt) == "table" then
        local pickups = {}
        for id, at in pairs(seen.seenAt) do
          if ids[id] and type(at) == "number" and at > 0 then
            pickups[#pickups + 1] = { id = id, at = at }
          end
        end
        table.sort(pickups, function(a, b) return (a.id or 0) < (b.id or 0) end)
        if #pickups > 0 then prec.pickups = pickups end
      end
      partners[#partners + 1] = prec
    end
  end
  table.sort(partners, function(a, b) return tostring(a.who) < tostring(b.who) end)

  local record = {
    addon = "VulcanDuoQuest", format = 1,
    made = ctx.made or time(),
    version = AddonVersion(),
    policy = { names = names, labels = ctx.notes and true or false },
    you = { char = char, quests = mine },
    partners = partners,
  }
  local raw = C.Serialize(record)
  local packed = ns.LibDeflate:CompressDeflate(raw, { level = 5 })
  local payload = C.Base64Encode(packed)
  return string.format("DQ1:%d:%08x:%s", #payload, C.Adler32(payload), payload)
end

Registry().Register(1, {
  tag = "DQ", version = 1,
  identities = function() return Identities() end,
  section = function(ctx) return Section(ctx) end,
})

-- The provider's own pieces, for this addon's tests.
ns.DQUnified = { Identities = Identities, Section = Section, ZoneWalk = ZoneWalk, Canonical = Canonical }
