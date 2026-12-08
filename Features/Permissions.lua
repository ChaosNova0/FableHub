-- Permissions: who counts as an officer, and which ranks may use each officer
-- feature. Only the Guild Master changes these; everyone else keeps a copy.
--
-- Saved data (per guild, ns.GuildDB()):
--   g.officerRank   guild ranks 0 .. officerRank are officers (0 = Guild Master;
--                   1 when never set, so Guild Master + the next rank)
--   g.officerRankTs, g.officerRankBy   when and by whom it was last set
--   g.perms[feature] = { [rankIndex] = true }   only for features the Guild
--                   Master changed; a feature not listed follows the officer
--                   ranks (member features: every rank). g.perms = nil when
--                   nothing was changed.
--   g.permsTs, g.permsBy   when and by whom the permissions were last changed
-- The Guild Master (rank 0) can always use everything. Receivers check the
-- author's rank against the feature, so this isn't just hiding buttons.
--
-- Messages (guild channel):
--   C  officer ranks       "1^<by>^<rank>^<ts36>"
--   c  feature permissions "1^<by>^<ts36>^<feature>=<rank>.<rank>;<feature>=;..."
--                          (only features the Guild Master changed; an empty
--                          list means only the Guild Master)
--   Q  catch-up request    "!cfg=<officerRankTs36>,!perm=<permsTs36>"
--                          an officer chosen to answer sends C and/or c back
--                          when ours is newer.
-- Who may change what: C and c are only taken when their <by> is the Guild
-- Master by guild rank, and they came from the Guild Master or were passed on
-- by an officer (ns.OfficerSent), with a time no more than 5 minutes ahead.
-- The newer time wins. Feature ids we don't know (from an older or newer
-- FableHub) are dropped.
--
-- Up to 0.32 this file also held raid plans (message P, and plan ids in Q next
-- to !cfg and !perm). Those are gone: P is no longer handled, and plan ids in
-- a Q from an older FableHub are ignored.

local _, ns = ...
local Enc = ns.Encode
local P = {}
ns.Perms = P

------------------------------------------------------------------------
-- Officers: guild ranks up to officerRank (0 = Guild Master) are officers.
-- The Guild Master sets the threshold and it syncs to everyone.
------------------------------------------------------------------------
function P.OfficerRank()
  local g = ns.GuildDB()
  return (g and g.officerRank) or 1
end

function P.RankIndex(key)
  local r = ns.roster[key]
  return r and r.rankIndex
end

-- test officer mode: only on a developer account (ns.IsDeveloper), this computer only
function P.TestMode()
  return FableHubDB and FableHubDB.settings and FableHubDB.settings.testOfficer and ns.IsDeveloper() and true or false
end

------------------------------------------------------------------------
-- Feature permissions: the Guild Master ticks which ranks may use each
-- feature (g.perms[feature] = { [rankIndex] = true }). A feature the Guild
-- Master hasn't changed follows the officer ranks setting (member features:
-- every rank). The Guild Master can always use everything.
------------------------------------------------------------------------
P.FEATURES = {
  { id = "announce", name = "Announcements", desc = "Post, pin and delete announcements on Home." },
  { id = "raids", name = "Raid nights", desc = "Create, edit and cancel raid nights, change anyone's sign-up, correct attendance, import from Raid-Helper. Attendance is recorded by these ranks." },
  { id = "loot", name = "Loot", desc = "Import That's My BIS, edit prio lists, the award window, loot history. Loot history is recorded by these ranks." },
  { id = "alts", name = "Alts", desc = "Link, unlink and set the main of anyone's characters." },
  { id = "bankreq", name = "Bank requests", desc = "Hand over or decline guild bank requests, and get a chat alert for new ones." },
  { id = "crafts", name = "Craft requests", desc = "Cancel anyone's craft request." },
  { id = "bankask", name = "Ask the bank", desc = "Ask for guild bank items (Guild Bank > Requests).", member = true },
}
P.FEATURE_BY_ID = {}
for _, f in ipairs(P.FEATURES) do P.FEATURE_BY_ID[f.id] = f end

-- may guild rank `idx` use `feature`?
function P.RankAllowed(feature, idx)
  if idx == 0 then return true end
  local g = ns.GuildDB()
  local set = g and g.perms and g.perms[feature]
  if set then return idx ~= nil and set[idx] == true end
  local f = P.FEATURE_BY_ID[feature]
  if f and f.member then return true end
  return idx ~= nil and idx <= P.OfficerRank()
end

function P.Customised(feature)
  local g = ns.GuildDB()
  return g and g.perms and g.perms[feature] ~= nil or false
end

-- without a feature: an officer (officer ranks setting). With one: allowed to
-- use that feature.
function P.IsOfficer(key, feature)
  -- local test mode: only your own addon treats you as an officer
  if key == ns.MyKey() and P.TestMode() then return true end
  local idx = P.RankIndex(key)
  if feature then
    if idx == nil then -- not in the roster (yet): only open member features
      local f = P.FEATURE_BY_ID[feature]
      return f and f.member and not P.Customised(feature) or false
    end
    return P.RankAllowed(feature, idx)
  end
  return idx ~= nil and idx <= P.OfficerRank()
end

function P.CanEdit(feature)
  return P.IsOfficer(ns.MyKey(), feature)
end

-- Guild Master: tick or untick a rank for a feature
function P.SetPerm(feature, idx, on)
  local g = ns.GuildDB()
  if not g or not P.IsGuildMaster() or not P.FEATURE_BY_ID[feature] or idx == 0 then return false end
  g.perms = g.perms or {}
  if not g.perms[feature] then -- start from what applies now
    local set = {}
    local _, n = P.RankNames()
    for i = 1, math.max(n, 10) - 1 do if P.RankAllowed(feature, i) then set[i] = true end end
    g.perms[feature] = set
  end
  g.perms[feature][idx] = on and true or nil
  g.permsTs, g.permsBy = math.max(ns.Now(), (g.permsTs or 0) + 1), ns.MyKey() -- two changes in one second still count
  P.SendPerms()
  ns.Fire("PERMS_CHANGED")
  return true
end

-- Guild Master: back to following the officer ranks setting
function P.ResetPerm(feature)
  local g = ns.GuildDB()
  if not g or not P.IsGuildMaster() then return false end
  if feature then
    if g.perms then g.perms[feature] = nil end
  else
    g.perms = nil
  end
  g.permsTs, g.permsBy = math.max(ns.Now(), (g.permsTs or 0) + 1), ns.MyKey() -- two changes in one second still count
  P.SendPerms()
  ns.Fire("PERMS_CHANGED")
  return true
end

-- "1^by^ts^feature=1.2.3;feature2=;..." (only features the Guild Master changed
-- and this FableHub knows; an empty list = only the Guild Master)
function P.EncodePerms(g)
  local parts = {}
  for _, f in ipairs(P.FEATURES) do
    local set = g.perms and g.perms[f.id]
    if set then
      local ranks = {}
      for i in pairs(set) do ranks[#ranks + 1] = i end
      table.sort(ranks)
      parts[#parts + 1] = f.id .. "=" .. table.concat(ranks, ".")
    end
  end
  return table.concat({ "1", g.permsBy or "", Enc.ToB36(g.permsTs or 0), table.concat(parts, ";") }, "^")
end

-- (features we don't know, e.g. "plans" from a 0.32 Guild Master, are dropped)
function P.DecodePerms(text)
  local f = Enc.Split(text, "^")
  if f[1] ~= "1" or not f[2] or f[2] == "" then return nil end
  local perms
  for _, item in ipairs(Enc.Split(f[4] or "", ";")) do
    local id, list = item:match("^(%a+)=([%d%.]*)$")
    if id and P.FEATURE_BY_ID[id] then
      perms = perms or {}
      local set = {}
      for i in list:gmatch("%d+") do
        local n = tonumber(i)
        if n and n >= 1 and n <= 20 then set[n] = true end
      end
      perms[id] = set
    end
  end
  return { by = f[2], ts = Enc.FromB36(f[3]), perms = perms }
end

function P.SendPerms()
  local g = ns.GuildDB()
  if not g or not g.permsTs then return end
  ns.Send("c", P.EncodePerms(g))
end

function P.IsGuildMaster()
  return P.RankIndex(ns.MyKey()) == 0
end

function P.RankNames()
  local out = {}
  local n = (GuildControlGetNumRanks and GuildControlGetNumRanks()) or 0
  for i = 1, n do out[i - 1] = GuildControlGetRankName and GuildControlGetRankName(i) or ("Rank " .. i) end
  return out, n
end

function P.SetOfficerRank(idx)
  local g = ns.GuildDB()
  if not g or not P.IsGuildMaster() then return false end
  g.officerRank = idx
  g.officerRankTs = ns.Now()
  g.officerRankBy = ns.MyKey()
  P.SendConfig()
  ns.Fire("PERMS_CHANGED")
  return true
end

function P.SendConfig()
  local g = ns.GuildDB()
  if not g or not g.officerRankTs then return end
  ns.Send("C", table.concat({ "1", g.officerRankBy or ns.MyKey() or "", tostring(g.officerRank or 1), Enc.ToB36(g.officerRankTs) }, "^"))
end

------------------------------------------------------------------------
-- Network handlers
------------------------------------------------------------------------
ns.CommHandlers.C = function(sender, payload)
  local f = Enc.Split(payload, "^")
  if f[1] ~= "1" then return end
  local from, rank, ts = f[2], tonumber(f[3]), Enc.FromB36(f[4])
  if P.RankIndex(from) ~= 0 or not rank or rank ~= math.floor(rank) or rank < 0 or rank > 19 then return end -- only the Guild Master; a real rank
  if not ns.OfficerSent(sender, from) or not ns.TimeOK(ts) then return end
  local g = ns.GuildDB()
  if not g or (g.officerRankTs or 0) >= ts then return end
  g.officerRank, g.officerRankTs, g.officerRankBy = rank, ts, from
  ns.Fire("PERMS_CHANGED")
end

-- feature permissions: only from the Guild Master (first-hand or passed on by an officer)
ns.CommHandlers.c = function(sender, payload)
  local d = P.DecodePerms(payload)
  if not d or P.RankIndex(d.by) ~= 0 then return end
  if not ns.OfficerSent(sender, d.by) or not ns.TimeOK(d.ts) then return end
  local g = ns.GuildDB()
  if not g or (g.permsTs or 0) >= d.ts then return end
  g.perms, g.permsTs, g.permsBy = d.perms, d.ts, d.by
  ns.Fire("PERMS_CHANGED")
end

-- catch-up: the officer chosen to answer sends the Guild Master's settings
-- when ours are newer. (Other items, such as plan ids from a 0.32 FableHub,
-- are ignored.)
ns.CommHandlers.Q = function(sender, payload)
  if not ns.AmOfficerRelayFor(sender) then return end
  local theirs = {}
  for _, item in ipairs(Enc.Split(payload, ",")) do
    local id, ts = item:match("^(!%a+)=(%w+)$")
    if id then theirs[id] = Enc.FromB36(ts) end
  end
  local g = ns.GuildDB()
  if not g then return end
  if (g.officerRankTs or 0) > (theirs["!cfg"] or 0) then P.SendConfig() end
  if (g.permsTs or 0) > (theirs["!perm"] or 0) then P.SendPerms() end
end

ns.RegisterDigest(function()
  local g = ns.GuildDB()
  if not g then return end
  ns.Send("Q", "!cfg=" .. Enc.ToB36(g.officerRankTs or 0) .. ",!perm=" .. Enc.ToB36(g.permsTs or 0))
end)
