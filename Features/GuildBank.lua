-- Guild bank: what's in the guild bank, its gold, its logs, and item requests.
--
-- Addons can only read the bank while someone has it open at a guild banker,
-- so every member's FableHub saves a copy of the tabs they can see when they
-- open it, and shares it. The game's own tab permissions decide who gets what:
--   * the Guild Master's FableHub reads which ranks may view each tab and
--     shares the map. Addons can't pick a rank to read (GuildControlSetRank is
--     Blizzard-only, so the game refuses it from an addon and every rank
--     reads the same), so it's read alongside the game's own Guild Control window: each
--     time the Guild Master looks at a rank under Bank Tab Permissions, that
--     rank's answers are noted (g.bank.permDraft, see ReadShownRank). Once
--     every rank below the Guild Master has been looked at, the map is built
--     and shared. Only the Guild Master's client can read other ranks;
--   * tabs and their logs (1-8) are only ever sent privately (addon whisper),
--     one copy to each online FableHub user whose rank may view the tab, so
--     nobody else's addon ever receives them. Only the gold log (tab 0) and the
--     gold go to the whole guild. A newer copy of a tab waiting to go to a
--     member replaces the older one, so at most one copy of each tab and log
--     per member waits in the send queue (the queue's throttle paces them).
-- Until the Guild Master has looked at every rank that way, restricted-ness
-- is unknown, so tabs only go to members of the same rank or higher than the
-- person who read them. A map that looks like a failed read counts as unknown
-- too (see MapLooksBroken).
--
-- Who may view a tab, for a given rank, is decided from things nobody else can
-- fake, in this order (RankMayView):
--   1. the Guild Master (rank 0) views everything; tab 0 (gold log) is everyone's.
--   2. what the game showed one of our own characters of that rank at the
--      banker (GetGuildBankTabInfo), remembered in g.bank.seen (this computer
--      only, never sent). Yes and no both count only while they're newer than
--      the Guild Master's map (a map change after our visit, a tab opened up
--      or closed off, wins until that rank visits again) and no older than
--      B.SEEN_MAX_AGE (a week: the Guild Master may have changed the tab
--      since, and with no working map we'd never hear of it).
--      Only recorded when the roster and the game agree on our rank (a
--      promotion the roster hasn't caught up with yet records nothing).
--   3. the Guild Master's map, while the guild has as many ranks as when it
--      was made (ranks added or removed shift the rank numbers).
--   4. no map: unknown, so each copy decides for itself (below).
-- Every copy (each tab and each log separately) keeps `rank`: the guild rank
-- of whoever read it at the banker, worked out by us when it reached us (or
-- ours, for our own read; a read of ours that finds the same contents makes
-- the copy we hold ours). It's never sent and never taken from a message.
-- A read of ours made before the roster loaded has no rank yet: it's kept
-- but not sent, and once the roster says our rank (and the game agrees) a
-- read from the last B.OWN_READ_CLAIM seconds gets it and goes out. Older
-- ones are left to be dropped.
-- One copy never decides anything for another copy (a log never unlocks its
-- tab, or the other way round).
--   * we keep and show a copy (MayHold) if our rank may view the tab, or, when
--     1-3 don't say, if it was read by our rank or a lower one.
--   * we send a copy (ShouldSend) only if we may hold it and the receiver's
--     rank may view the tab, or, when 1-3 don't say, if the receiver is the
--     same rank or higher than the copy's reader.
--   * we take a received copy only if its reader is a guild member whose rank
--     may view the tab (with no map: anyone), and we may hold it. A copy
--     read by a lower rank replaces one read by a higher rank only if that
--     lower rank is known to view the tab, or the copy we hold is older than
--     B.LOWER_REPLACE_AGE (so made-up contents can't keep pushing out fresh
--     real reads, but with no map tabs still update from any rank's visit).
--     A copy we hold dated in the future counts as dated now.
--   * a copy's reader rank only ever moves to a higher rank: when the
--     roster says its reader is now a higher rank than we noted (a
--     promotion our roster hadn't caught up with), it's raised to match.
--   * copies this character may not hold (say an officer alt's, on a
--     low-rank character of the same account) are dropped once our rank is
--     known, and whenever the map or our rank changes.
--   * the Guild Master's map is only taken straight from the Guild Master
--     (sender and author the same, never passed on by anyone else, never a
--     first-name-only match), and the Guild Master's own client never takes
--     a received map in its own name. Catch-up for the map is answered only
--     by the Guild Master's own client.
--   * tab permissions are per rank, and a lower rank number is treated as
--     the higher rank (rank 0 is the Guild Master).
--
-- g.bank = {
--   tabs  = { [tab] = { name, icon, ts, by, rank, items = { [slot] = { id, n, s } } } },
--   logs  = { [tab] = { ts, by, rank, entries = { { k, who, id, n, at } } } }   tab 0 = gold log
--     (rank: the reader's guild rank, see above; local only, never sent)
--   money = { v, ts, by },
--   perm  = { ts, by, ranks, tabs, view = { [tab] = { [rankIndex] = true } }, src, fmt },
--     (src "own" / "gm" and fmt = 2 are local only, see G)
--   permDraft = { [rankIndex] = { name, tabs, ts, view = { [tab] = true } } }
--     Guild Master only, local only: each rank's answers as last shown in
--     Guild Control (see ReadShownRank)
--   seen  = { [tab] = { [rankIndex] = { ok = true/false, ts } } }   local only, see above
--   requests = { [id] = { id, by, item, qty, note, status, ts, actor, created } },
--   requestsGone = { [id] = ts of the change that handled or cancelled it },
-- }
-- A handled or cancelled request is cleared a week later, but its id is
-- remembered until an open copy of it would have expired anyway
-- (B.GONE_KEEP): a copy that turns up later, from someone who was away
-- and still holds it as open, is refused, so it can't come back. Only a
-- finish we saw first-hand is remembered (r.relayed marks a passed-on copy;
-- kept locally, never sent), so a made-up one can't keep a live request away.
-- Messages: t tab contents, l log, g gold, p permissions, q request, d digest.

local _, ns = ...
local Enc, P = ns.Encode, ns.Perms
local B = {}
ns.GuildBank = B

B.SLOTS = 98
B.MAX_TABS = 8
B.STATUS = { open = "Requested", given = "Handed over", declined = "Declined", cancelled = "Cancelled" }
B.KEEP_DONE = 7 * 86400
B.EXPIRE_OPEN = 30 * 86400 -- open requests nobody answered are dropped after this
B.GONE_KEEP = B.EXPIRE_OPEN + 86400 -- cleared ids are remembered this long after they finished
B.SEEN_MAX_AGE = 7 * 86400 -- what the game showed us at the banker counts this long
B.LOWER_REPLACE_AGE = 3600 -- a lower rank's read replaces a higher rank's once that's this old (see Store)
B.MAP_SETTLE = 3 -- seconds after the Guild Master's last rank click in Guild Control before the map is built
B.OWN_READ_CLAIM = 600 -- a read of ours from before the roster loaded gets our rank this long after

-- A permission map isn't trusted if its rank or tab counts are ones the game
-- can't have, or if no rank but the Guild Master may view any tab (that's
-- what a failed read looks like, and no guild sets its bank up that way).
-- Every rank seeing every tab is fine: it's how many guilds have it. Such a
-- map is never saved, sent or taken, and one saved earlier is dropped.
local function MapLooksBroken(p)
  if type(p) ~= "table" or type(p.view) ~= "table" then return true end
  local ranks, tabs = tonumber(p.ranks) or 0, tonumber(p.tabs) or 0
  if ranks < 2 or ranks > 10 or tabs < 1 or tabs > B.MAX_TABS then return true end
  for tab = 1, tabs do
    local row = p.view[tab]
    for r = 1, ranks - 1 do
      if type(row) == "table" and row[r] then return false end
    end
  end
  return true
end
B.MapLooksBroken = MapLooksBroken

local function G()
  local g = ns.GuildDB()
  if not g then return nil end
  g.bank = g.bank or {}
  local b = g.bank
  -- (src: where the map came from, kept locally and never sent: "own" = the
  -- Guild Master's own read, "gm" = received straight from the Guild Master.
  -- fmt = 2: read alongside Guild Control (0.34.0 on). A map saved by 0.33.1
  -- or earlier came from the old read that gave every rank the same answer,
  -- so it's dropped once and refills from the Guild Master)
  if b.perm and (MapLooksBroken(b.perm) or (b.perm.src ~= "own" and b.perm.src ~= "gm") or b.perm.fmt ~= 2) then
    b.perm = nil
  end
  b.tabs = b.tabs or {}
  b.logs = b.logs or {}
  b.requests = b.requests or {}
  b.requestsGone = b.requestsGone or {}
  return b
end
B.G = G

-- a request that was handled or cancelled and then cleared: refused if it
-- turns up again
local function Gone(id)
  local b = G()
  return b ~= nil and type(id) == "string" and b.requestsGone[id] ~= nil
end
B.Gone = Gone

local function Safe(s) return (tostring(s or ""):gsub("[%^/;,|]", " ")) end

-- a received whole number: digits only (no "nan", "inf", "-5" or "1e9"),
-- clamped to lo..hi; anything else is `default`
local function Num(s, lo, hi, default)
  if type(s) ~= "string" or #s > 15 or not s:match("^%d+$") then return default end
  return math.max(lo, math.min(hi, tonumber(s)))
end

------------------------------------------------------------------------
-- Permissions
------------------------------------------------------------------------
-- what the game showed one of our characters of this rank at the banker:
-- true / false while that's newer than the Guild Master's map and no older
-- than B.SEEN_MAX_AGE, otherwise nil
local function SeenFresh(tab, rank)
  local b = G()
  local s = rank ~= nil and b and b.seen and b.seen[tab] and b.seen[tab][rank]
  if type(s) ~= "table" or type(s.ts) ~= "number" then return nil end
  if b.perm and (b.perm.ts or 0) >= s.ts then return nil end
  if ns.Now() - s.ts > B.SEEN_MAX_AGE then return nil end
  return s.ok == true
end

-- may members of this rank view this tab? true / false, or nil if we can't
-- know (no map, and none of our characters of that rank has been to the
-- bank since). See the header.
local function RankMayView(tab, rank)
  if rank == nil then return false end
  if tab == 0 or rank == 0 then return true end
  local seen = SeenFresh(tab, rank)
  if seen ~= nil then return seen end
  local b = G()
  local view = b and b.perm and b.perm.view
  -- (ranks added or removed since the map was made: its rank numbers may
  -- point at different ranks now, so it says nothing until it's read again)
  local nowRanks = GuildControlGetNumRanks and GuildControlGetNumRanks()
  if view and type(nowRanks) == "number" and nowRanks > 0 and nowRanks ~= b.perm.ranks then view = nil end
  if view then return (view[tab] and view[tab][rank]) and true or false end
  return nil
end

local function MyRank() return P.RankIndex(ns.MyKey()) end

-- our rank for what we read at the banker right now: the roster's, unless the
-- game says otherwise (just promoted or demoted, and the roster hasn't caught
-- up), then false: record nothing from this visit. nil: no roster yet.
local function VisitRank()
  local mine = MyRank()
  if mine == nil then return nil end
  local live = GetGuildInfo and select(3, GetGuildInfo("player"))
  if type(live) == "number" and live ~= mine then return false end
  return mine
end

-- may this character keep and show this copy of a tab or log? (`rec.rank` is
-- the rank of whoever read it at the banker)
local function MayHold(tab, rec)
  local mine = MyRank()
  if mine == nil then return false end -- not until the roster says who we are
  local known = RankMayView(tab, mine)
  if known ~= nil then return known end
  -- no map: read by our rank or a lower one
  return type(rec) == "table" and rec.rank ~= nil and rec.rank >= mine
end
B.MayHold = MayHold

-- may we send this copy to this member?
local function ShouldSend(tab, rec, key)
  if not MayHold(tab, rec) then return false end
  local rank = P.RankIndex(key)
  if rank == nil then return false end
  local known = RankMayView(tab, rank)
  if known ~= nil then return known end
  -- no map: the same rank or higher than whoever read it
  return rec.rank ~= nil and rank <= rec.rank
end
B.ShouldSend = ShouldSend

local function EncodePerm(p)
  local parts = {}
  for tab, ranks in pairs(p.view or {}) do
    local rs = {}
    for r in pairs(ranks) do rs[#rs + 1] = tostring(r) end
    table.sort(rs, function(a, b) return tonumber(a) < tonumber(b) end)
    parts[#parts + 1] = tab .. ":" .. table.concat(rs, ".")
  end
  table.sort(parts)
  -- ("2": read alongside Guild Control. 0.33.1 and earlier only take "1",
  -- so they ignore these, and we ignore theirs: see G)
  return table.concat({ "2", Enc.ToB36(p.ts or 0), Safe(p.by), tostring(p.ranks or 0), tostring(p.tabs or 0),
                        table.concat(parts, ";") }, "^")
end

local function DecodePerm(text)
  local f = Enc.Split(text, "^")
  if f[1] ~= "2" then return nil end
  -- (whole numbers only: ranks 0-9, tabs 1-MAX_TABS; anything else is left out)
  local ranks, tabs = Num(f[4], 0, 99, nil), Num(f[5], 0, 99, nil)
  if not ranks or not tabs or ranks > 10 or tabs > B.MAX_TABS then return nil end
  local p = { fmt = 2, ts = Enc.FromB36(f[2]), by = f[3], ranks = ranks, tabs = tabs, view = {} }
  for _, part in ipairs(Enc.Split(f[6] or "", ";")) do
    local tabText, rs = part:match("^(%d%d?):([%d%.]*)$")
    local tab = Num(tabText, 1, B.MAX_TABS, nil)
    if tab and tabText == tostring(tab) then
      p.view[tab] = {}
      for _, r in ipairs(Enc.Split(rs, ".")) do
        local rank = Num(r, 0, 9, nil)
        if rank and r == tostring(rank) then p.view[tab][rank] = true end
      end
    end
  end
  return p
end

-- Guild Master only: save and share a new map (when it's different)
local function SaveMap(view, ranks, tabs)
  local b = G()
  if not b then return end
  local p = { ts = ns.Now(), by = ns.MyKey(), ranks = ranks, tabs = tabs, view = view, src = "own", fmt = 2 }
  if MapLooksBroken(p) then return end -- looks like a failed read (see MapLooksBroken)
  -- (the same map, already ours: nothing to do. One saved from an earlier
  -- Guild Master is replaced, so this Guild Master answers catch-up for it)
  if b.perm and b.perm.src == "own" and b.perm.by == ns.MyKey()
    and EncodePerm({ view = b.perm.view, ranks = b.perm.ranks, tabs = b.perm.tabs })
    == EncodePerm({ view = view, ranks = ranks, tabs = tabs }) then return end
  p.ts = math.max(p.ts, (b.perm and b.perm.ts or 0) + 1)
  b.perm = p
  ns.Send("p", EncodePerm(p))
  B.DropUnviewable()
  -- tabs opened up to more ranks: send them to the newly allowed members now
  C_Timer.After(2, function()
    for tab, t in pairs(b.tabs) do B.Distribute(tab, "t", t) end
    for tab, l in pairs(b.logs) do if tab ~= 0 then B.Distribute(tab, "l", l) end end
  end)
  ns.Fire("BANK_CHANGED")
end

-- Guild Master only: once every rank below the Guild Master has been looked
-- at (under the rank's current name, with the current number of tabs), build
-- the map from those answers. True if it's complete.
-- a rank's noted answers still count: same rank name, same number of tabs,
-- and looked at within B.SEEN_MAX_AGE (the Guild Master may have changed
-- permissions since with FableHub off)
local function DraftFresh(d, r, tabs)
  return type(d) == "table" and d.tabs == tabs and d.name == GuildControlGetRankName(r + 1)
    and type(d.ts) == "number" and ns.Now() - d.ts <= B.SEEN_MAX_AGE
end

function B.BuildMapFromDraft()
  local b = G()
  if not b or not b.permDraft or not P.IsGuildMaster() then return false end
  local ranks = (GuildControlGetNumRanks and GuildControlGetNumRanks()) or 0
  local tabs = math.min((GetNumGuildBankTabs and GetNumGuildBankTabs()) or 0, B.MAX_TABS)
  if ranks < 2 or tabs < 1 then return false end
  local view = {}
  for tab = 1, tabs do view[tab] = { [0] = true } end
  for r = 1, ranks - 1 do
    local d = b.permDraft[r]
    if not DraftFresh(d, r, tabs) then return false end
    for tab = 1, tabs do if d.view[tab] then view[tab][r] = true end end
  end
  SaveMap(view, ranks, tabs)
  return true
end

-- Guild Master only: the game's Guild Control window has just shown one
-- rank's Bank Tab Permissions (we run straight after Blizzard's own code,
-- which picked that rank with GuildControlSetRank, so the game's answers
-- are about that rank). Note them, then try to build the map a moment later.
local buildToken = 0
local function ReadShownRank(frame)
  if not P.IsGuildMaster() then return end
  local b = G()
  if not b or not (GetGuildBankTabPermissions and GuildControlGetNumRanks and GuildControlGetRankName) then return end
  local parent = frame and frame.GetParent and frame:GetParent()
  -- (only Blizzard's own Guild Control window counts, and only a rank its
  -- own code chose: if anything else set it, the game would have refused
  -- the rank change and every rank would read the Guild Master's answers)
  if not GuildControlUI or parent ~= GuildControlUI then return end
  if issecurevariable and not issecurevariable(GuildControlUI, "currentRank") then return end
  local order = parent and parent.currentRank -- 1 = Guild Master, 2 = the next rank down
  local ranks = GuildControlGetNumRanks() or 0
  if type(order) ~= "number" or order < 2 or order > ranks then return end
  local tabs = math.min((GetNumGuildBankTabs and GetNumGuildBankTabs()) or 0, B.MAX_TABS)
  if tabs < 1 then return end
  local view = {}
  for tab = 1, tabs do
    local canView = GetGuildBankTabPermissions(tab)
    if canView then view[tab] = true end
  end
  b.permDraft = b.permDraft or {}
  -- (ranks that no longer exist)
  for r in pairs(b.permDraft) do if type(r) ~= "number" or r >= ranks then b.permDraft[r] = nil end end
  b.permDraft[order - 1] = { name = GuildControlGetRankName(order), tabs = tabs, ts = ns.Now(), view = view }
  -- build once the Guild Master has stopped clicking through ranks for a
  -- moment, not after each one (a half-updated map would go out every click)
  buildToken = buildToken + 1
  local mine = buildToken
  C_Timer.After(B.MAP_SETTLE, function()
    if mine ~= buildToken then return end
    local ok, err = pcall(B.BuildMapFromDraft)
    if not ok then ns.ReportError(err) end
  end)
end
B.ReadShownRank = ReadShownRank

-- how many ranks below the Guild Master have been looked at (for /fhub bug)
function B.DraftStatus()
  local b = G()
  local ranks = (GuildControlGetNumRanks and GuildControlGetNumRanks()) or 0
  local tabs = math.min((GetNumGuildBankTabs and GetNumGuildBankTabs()) or 0, B.MAX_TABS)
  local done = 0
  if not GuildControlGetRankName then return 0, math.max(ranks - 1, 0) end
  for r = 1, ranks - 1 do
    if DraftFresh(b and b.permDraft and b.permDraft[r], r, tabs) then done = done + 1 end
  end
  return done, math.max(ranks - 1, 0)
end

-- hook Blizzard's Bank Tab Permissions page (a load-on-demand addon). A
-- secure hook only runs after Blizzard's code and changes nothing it does.
local hooked = false
local function HookGuildControl()
  if hooked or not GuildControlUI or type(GuildControlUI_BankTabPermissions_Update) ~= "function" or not hooksecurefunc then return end
  hooked = true
  hooksecurefunc("GuildControlUI_BankTabPermissions_Update", function(frame)
    local ok, err = pcall(ReadShownRank, frame)
    if not ok then ns.ReportError(err) end
  end)
end
ns.On("LOGIN", HookGuildControl)
ns.RegisterEvent("ADDON_LOADED", function() HookGuildControl() end)

ns.CommHandlers.p = function(sender, payload)
  local p = DecodePerm(payload)
  if not p or P.RankIndex(p.by) ~= 0 then return end -- only the Guild Master
  -- straight from the Guild Master: nobody else may pass it on (an officer
  -- could otherwise make one up in the Guild Master's name), and a sender
  -- matched only by first name doesn't count. The Guild Master's own client
  -- only trusts its own read.
  if sender ~= p.by or ns.IsLooseSender(sender) or p.by == ns.MyKey() then return end
  if not ns.TimeOK(p.ts) then return end
  if MapLooksBroken(p) then return end -- looks like a failed read (see MapLooksBroken)
  local b = G()
  if not b or (b.perm and (b.perm.ts or 0) >= p.ts) then return end
  p.src = "gm"
  b.perm = p
  B.DropUnviewable()
  ns.Fire("BANK_CHANGED")
end

-- forget copies of tabs (and logs) this character may not hold: its rank
-- can't view them, or (another character on this account) they were read by
-- a higher rank. Only once the roster says what our rank is. True if any went.
function B.DropUnviewable()
  local b = G()
  if not b or MyRank() == nil then return false end
  local dropped = false
  for tab, t in pairs(b.tabs) do
    if not MayHold(tab, t) then b.tabs[tab] = nil; dropped = true end
  end
  for tab, l in pairs(b.logs) do
    if tab ~= 0 and not MayHold(tab, l) then b.logs[tab] = nil; dropped = true end
  end
  return dropped
end

-- reads of ours made before the roster loaded (no rank yet): once the roster
-- and the game agree on our rank, recent ones get it and go out (see the
-- header). Older ones are left for DropUnviewable.
local function ClaimOwnReads()
  local b, rank = G(), VisitRank()
  if not b or not rank then return end
  local me, now = ns.MyKey(), ns.Now()
  local function Claim(tab, rec, msgType)
    if rec.by == me and rec.rank == nil and type(rec.ts) == "number" and now - rec.ts <= B.OWN_READ_CLAIM then
      rec.rank = rank
      B.Distribute(tab, msgType, rec)
    end
  end
  for tab, t in pairs(b.tabs) do Claim(tab, t, "t") end
  for tab, l in pairs(b.logs) do if tab ~= 0 then Claim(tab, l, "l") end end
end

-- once our rank is known (and whenever ranks change): drop what we may not hold
-- a copy's reader rank only ever moves towards the higher rank: if the
-- roster now says its reader is a higher rank than we noted (we heard the
-- copy before our roster caught up with a promotion), it's what they saw
local function RaiseReaderRanks()
  local b = G()
  if not b then return end
  local function Raise(rec)
    local now = rec.by and P.RankIndex(rec.by)
    if rec.rank ~= nil and now ~= nil and now < rec.rank then rec.rank = now end
  end
  for _, t in pairs(b.tabs) do Raise(t) end
  for tab, l in pairs(b.logs) do if tab ~= 0 then Raise(l) end end
end

ns.On("ROSTER_CHANGED", function()
  RaiseReaderRanks()
  ClaimOwnReads()
  if B.DropUnviewable() then ns.Fire("BANK_CHANGED") end
end)

------------------------------------------------------------------------
-- Encoding
------------------------------------------------------------------------
-- the parts of an item link that matter beyond its ID (random suffixes, enchants)
-- item:id:enchant:gem1:gem2:gem3:gem4:suffix:... - keep the first seven fields
-- only when the item has an enchant or random suffix ("of the Monkey")
local function ItemString(link)
  local s = type(link) == "string" and link:match("item:([%-%d:]+)")
  if not s then return nil end
  local f = {}
  for v in (s .. ":"):gmatch("([^:]*):") do f[#f + 1] = v end
  local id = tonumber(f[1])
  local enchant, suffix = tonumber(f[2]) or 0, tonumber(f[7]) or 0
  if not id then return nil end
  if enchant == 0 and suffix == 0 then return id, nil end
  local keep = {}
  for i = 1, 7 do keep[i] = f[i] or "" end
  return id, table.concat(keep, ":")
end
B.ItemString = ItemString

local function EncodeTab(tab, t)
  local items = {}
  for slot, it in pairs(t.items or {}) do
    items[#items + 1] = slot .. "." .. Enc.ToB36(it.id) .. "." .. (it.n or 1) .. (it.s and ("." .. it.s:gsub(":", "_")) or "")
  end
  table.sort(items)
  return table.concat({ "1", tab, Enc.ToB36(t.ts or 0), Safe(t.by), Safe(t.name), Safe(t.icon), table.concat(items, ",") }, "^")
end

B.EncodeTab = EncodeTab

local function DecodeTab(text)
  local f = Enc.Split(text, "^")
  local tab = tonumber(f[2])
  if f[1] ~= "1" or not tab or tab < 1 or tab > B.MAX_TABS then return nil end
  local t = { ts = Enc.FromB36(f[3]), by = f[4], name = f[5] ~= "" and f[5] or ("Tab " .. tab),
              icon = tonumber(f[6]) or (f[6] ~= "" and f[6]) or nil, items = {} }
  for _, part in ipairs(Enc.Split(f[7] or "", ",")) do
    local slot, id, n, s = part:match("^(%d+)%.(%w+)%.(%d+)%.?(.*)$")
    slot = tonumber(slot)
    if slot and slot >= 1 and slot <= B.SLOTS then
      -- s: the item string (enchant / random suffix), digits only, at most 120 characters
      local str = (s ~= "" and #s <= 120 and s:match("^[%d_%-]+$")) and (s:gsub("_", ":")) or nil
      t.items[slot] = { id = Enc.FromB36(id), n = tonumber(n) or 1, s = str }
    end
  end
  return tab, t
end

local function EncodeLog(tab, l)
  local entries = {}
  for _, e in ipairs(l.entries or {}) do
    entries[#entries + 1] = table.concat({ e.k or "", Safe(e.who), Enc.ToB36(e.id or 0), tostring(e.n or 0),
                                           Enc.ToB36(e.at or 0), tostring(e.from or 0), tostring(e.to or 0) }, "/")
  end
  return table.concat({ "1", tab, Enc.ToB36(l.ts or 0), Safe(l.by), table.concat(entries, ";") }, "^")
end

B.EncodeLog = EncodeLog

local function DecodeLog(text)
  local f = Enc.Split(text, "^")
  local tab = tonumber(f[2])
  if f[1] ~= "1" or not tab or tab < 0 or tab > B.MAX_TABS then return nil end
  local l = { ts = Enc.FromB36(f[3]), by = f[4], entries = {} }
  for _, part in ipairs(Enc.Split(f[5] or "", ";")) do
    local p = Enc.Split(part, "/")
    if p[1] and p[1] ~= "" and #l.entries < 100 then -- the game keeps 25 per tab
      -- n: item count or copper; from/to: tab numbers
      l.entries[#l.entries + 1] = { k = p[1], who = p[2], id = Enc.FromB36(p[3]), n = Num(p[4], 0, 1e12, 0),
                                    at = Enc.FromB36(p[5]), from = Num(p[6], 0, B.MAX_TABS, 0),
                                    to = Num(p[7], 0, B.MAX_TABS, 0) }
    end
  end
  return tab, l
end

------------------------------------------------------------------------
-- Sharing (respecting tab permissions)
------------------------------------------------------------------------
-- one copy of a tab or log to one member (addon whisper). A newer copy of
-- the same tab (or log) still waiting to go to them replaces the older one.
local function Whisper(key, msgType, tab, payload)
  if not key or key == ns.MyKey() then return end
  ns.QueueMsg(msgType, payload, { target = key, recKey = "\2bank" .. msgType .. tab })
end

-- send one copy of a tab ("t") or log ("l"): privately to each online
-- FableHub user we may send it to (or just `only`, for catch-up). Tabs 1-8
-- never go on the guild channel, even ones every rank may view; only the
-- gold log (tab 0) does. Each copy decides for itself (see the header).
local function Distribute(tab, msgType, rec, only)
  if type(rec) ~= "table" or not MayHold(tab, rec) then return end
  local payload = msgType == "t" and EncodeTab(tab, rec) or EncodeLog(tab, rec)
  if tab == 0 then
    if only then ns.SendTo(only, msgType, payload) else ns.Send(msgType, payload) end
    return
  end
  if only then
    if ShouldSend(tab, rec, only) then Whisper(only, msgType, tab, payload) end
    return
  end
  for key in pairs(ns.present) do
    if key ~= ns.MyKey() and ns.IsOnline(key) and ShouldSend(tab, rec, key) then Whisper(key, msgType, tab, payload) end
  end
end
B.Distribute = Distribute

local function Store(kind, tab, data, sender)
  local b = G()
  if not b or not ns.TimeOK(data.ts) then return false end
  local into = kind == "tab" and b.tabs or b.logs
  local cur = into[tab]
  -- (a copy we hold that's dated in the future, up to the 5 minutes TimeOK
  -- allows, counts as dated now: it can't hold off the next real read)
  local curTs = math.min(cur and cur.ts or 0, ns.Now())
  if cur and curTs >= (data.ts or 0) then return false end
  -- from the member who read it (or an officer); copies passed on by other
  -- members only fill a tab we have nothing for
  if cur and sender and not ns.FirstHand(sender, data.by) then return false end
  -- a read by a lower rank only replaces a higher rank's read once that's
  -- older than B.LOWER_REPLACE_AGE, unless the lower rank is known to view
  -- the tab (so made-up contents can't keep pushing out fresh real reads,
  -- but with no map the tab still updates from any rank's visit)
  if cur and cur.rank ~= nil and data.rank > cur.rank and RankMayView(tab, data.rank) ~= true
    and ns.Now() - curTs < B.LOWER_REPLACE_AGE then return false end
  -- (a copy dated in the future is kept as dated now, so any later real
  -- read replaces it)
  data.ts = math.min(data.ts, ns.Now())
  into[tab] = data
  ns.Fire("BANK_CHANGED")
  return true
end

-- a received copy: its reader must be a guild member whose rank may view the
-- tab (with no map, we can't tell: anyone), and we must be allowed to hold it.
-- Its rank is worked out here, never taken from the message.
local function Acceptable(tab, data)
  data.rank = P.RankIndex(data.by)
  if data.rank == nil or RankMayView(tab, data.rank) == false then return false end
  return MayHold(tab, data)
end

ns.CommHandlers.t = function(sender, payload)
  local tab, t = DecodeTab(payload)
  if tab and Acceptable(tab, t) then Store("tab", tab, t, sender) end
end

ns.CommHandlers.l = function(sender, payload)
  local tab, l = DecodeLog(payload)
  if tab and Acceptable(tab, l) then Store("log", tab, l, sender) end
end

ns.CommHandlers.g = function(sender, payload)
  local f = Enc.Split(payload, "^")
  if f[1] ~= "1" then return end
  local b = G()
  local v = Num(f[4], 0, 1e12) -- copper, a plain whole number
  if not v then return end
  local m = { ts = Enc.FromB36(f[2]), by = f[3], v = v }
  if not b or (b.money and (b.money.ts or 0) >= m.ts) or not P.RankIndex(m.by) or not ns.TimeOK(m.ts) then return end
  if b.money and not ns.FirstHand(sender, m.by) then return end -- second-hand copies only fill gaps
  b.money = m
  ns.Fire("BANK_CHANGED")
end

local function SendMoney(only)
  local b = G()
  local m = b and b.money
  if not m then return end
  local payload = table.concat({ "1", Enc.ToB36(m.ts), Safe(m.by), tostring(m.v or 0) }, "^")
  if only then ns.SendTo(only, "g", payload) else ns.Send("g", payload) end
end

------------------------------------------------------------------------
-- Reading the bank (anyone, while it's open)
------------------------------------------------------------------------
local reader = { open = false }
B.reader = reader

local function ReadTab(tab)
  local items, count = {}, 0
  for slot = 1, B.SLOTS do
    local link = GetGuildBankItemLink and GetGuildBankItemLink(tab, slot)
    if link then
      local _, n = GetGuildBankItemInfo(tab, slot)
      local id, s = ItemString(link)
      if id then items[slot] = { id = id, n = n or 1, s = s }; count = count + 1 end
    end
  end
  return items, count
end

local LOG_KINDS = { deposit = "d", withdraw = "w", move = "m", repair = "r", withdrawForTab = "w",
                    buyTab = "b", depositSummary = "d" }

local function ReadLog(tab)
  local entries = {}
  local now = ns.Now()
  local function Ago(y, mo, d, h)
    return now - ((((y or 0) * 12 + (mo or 0)) * 30 + (d or 0)) * 24 + (h or 0)) * 3600
  end
  if tab == 0 then
    local n = GetNumGuildBankMoneyTransactions and GetNumGuildBankMoneyTransactions() or 0
    for i = 1, n do
      local kind, who, amount, y, mo, d, h = GetGuildBankMoneyTransaction(i)
      if kind then
        entries[#entries + 1] = { k = kind == "deposit" and "gd" or (kind == "repair" and "gr" or "gw"),
                                  who = who or "?", n = amount or 0, at = Ago(y, mo, d, h) }
      end
    end
  else
    local n = GetNumGuildBankTransactions and GetNumGuildBankTransactions(tab) or 0
    for i = 1, n do
      local kind, who, link, count, from, to, y, mo, d, h = GetGuildBankTransaction(tab, i)
      local id = link and ItemString(link)
      if kind and id then
        entries[#entries + 1] = { k = LOG_KINDS[kind] or "m", who = who or "?", id = id, n = count or 1,
                                  at = Ago(y, mo, d, h), from = from or 0, to = to or 0 }
      end
    end
  end
  return entries
end

-- the tabs the game lets this character view, remembering the game's answer
-- (yes or no) for our rank on every tab (g.bank.seen, see the header; not
-- while the roster and the game disagree on our rank)
local function Viewable()
  local out = {}
  local n = GetNumGuildBankTabs and GetNumGuildBankTabs() or 0
  local b, rank, now = G(), VisitRank(), ns.Now()
  for tab = 1, math.min(n, B.MAX_TABS) do
    local name, icon, isViewable = GetGuildBankTabInfo(tab)
    if isViewable then out[#out + 1] = { tab = tab, name = name, icon = icon } end
    -- (no name: the tab info hasn't arrived yet, so its answer means nothing;
    -- GUILDBANK_UPDATE_TABS asks again)
    if b and rank and name then
      b.seen = b.seen or {}
      b.seen[tab] = b.seen[tab] or {}
      b.seen[tab][rank] = { ok = isViewable and true or false, ts = now }
    end
  end
  return out
end

local Step

-- ask the game which tabs we may view, and queue those not read yet this
-- visit (the tab info can arrive after the bank opens: GUILDBANK_UPDATE_TABS)
local function QueueViewable()
  local viewable, added = Viewable(), false
  for _, v in ipairs(viewable) do
    if not reader.queued[v.tab] then
      reader.queue[#reader.queue + 1] = { kind = "tab", tab = v.tab, name = v.name, icon = v.icon }
    end
  end
  for _, v in ipairs(viewable) do
    if not reader.queued[v.tab] then
      reader.queued[v.tab] = true
      reader.queue[#reader.queue + 1] = { kind = "log", tab = v.tab }
      added = true
    end
  end
  -- the game just told us what our rank may view: forget what it hides, and
  -- show what the Guild Master's map hid
  B.DropUnviewable()
  ns.Fire("BANK_CHANGED")
  -- the reading had already finished: start it again for the new tabs
  if added and not reader.busy then
    reader.busy = true
    C_Timer.After(0.5, Step)
  end
end

-- one tab at a time: ask the server for it, wait for the reply, read it
function Step()
  if not reader.open then return end
  local job = table.remove(reader.queue, 1)
  if not job then
    reader.busy = false
    B.ReadMoney()
    return
  end
  reader.busy, reader.job, reader.got = true, job, false
  if job.kind == "tab" then
    -- when we asked: a slots update right after this is still about the
    -- previous tab (or the bank opening), not this one (see Got)
    reader.queriedAt, job.recheck = GetTime(), nil
    if QueryGuildBankTab then QueryGuildBankTab(job.tab) end
  else
    if QueryGuildBankLog then QueryGuildBankLog(job.tab == 0 and (B.MAX_TABS + 1) or job.tab) end
  end
  local mine = job
  C_Timer.After(3, function() -- no reply: move on without saving anything
    if reader.job == mine and not reader.got then reader.job = nil; Step() end
  end)
end

-- returns true when the tab should be read again before trusting it
local function Finish(job)
  local b = G()
  if not b or not job then return end
  -- our rank: nil before the roster loads (kept with no rank, not sent: see
  -- ClaimOwnReads); false while the game and the roster disagree on it (a
  -- promotion or demotion the roster hasn't caught up with): nothing is kept
  local rank = VisitRank()
  if rank == false then return end
  local me = ns.MyKey()
  if job.kind == "tab" then
    local items, count = ReadTab(job.tab)
    local t = { name = job.name or ("Tab " .. job.tab), icon = job.icon, items = items, by = me, rank = rank }
    local cur = b.tabs[job.tab]
    -- an empty read of a tab we have items for is usually a reply that hadn't
    -- arrived yet: only believe it once a second read agrees
    if count == 0 and cur and next(cur.items or {}) and not job.emptyOnce then
      job.emptyOnce = true
      return true
    end
    if not cur or EncodeTab(job.tab, { name = cur.name, icon = cur.icon, items = cur.items })
                ~= EncodeTab(job.tab, { name = t.name, icon = t.icon, items = items }) then
      t.ts = math.max(ns.Now(), math.min(cur and cur.ts or 0, ns.Now()) + 1)
      b.tabs[job.tab] = t
      if rank then Distribute(job.tab, "t", t) end
      ns.Fire("BANK_CHANGED")
    elseif t.rank ~= nil then
      -- the copy we hold is what our rank sees: it counts as read by our rank
      cur.rank = t.rank
    end
  else
    local entries = ReadLog(job.tab)
    local cur = b.logs[job.tab]
    local l = { entries = entries, by = me, rank = rank }
    if #entries > 0 and (not cur or EncodeLog(job.tab, { entries = cur.entries }) ~= EncodeLog(job.tab, { entries = entries })) then
      l.ts = math.max(ns.Now(), math.min(cur and cur.ts or 0, ns.Now()) + 1)
      b.logs[job.tab] = l
      if rank then Distribute(job.tab, "l", l) end
      ns.Fire("BANK_CHANGED")
    elseif cur and #entries > 0 and l.rank ~= nil then
      cur.rank = l.rank -- (as for tabs)
    end
  end
end

function B.ReadMoney()
  if not reader.open or not GetGuildBankMoney then return end
  local v = GetGuildBankMoney()
  local b = G()
  if not b or not v then return end
  if b.money and b.money.v == v then return end
  b.money = { v = v, ts = math.max(ns.Now(), (b.money and b.money.ts or 0) + 1), by = ns.MyKey() }
  SendMoney()
  ns.Fire("BANK_CHANGED")
end

function B.OnOpen()
  -- GUILDBANKFRAME_OPENED and PLAYER_INTERACTION_MANAGER_FRAME_SHOW can both
  -- fire for one visit: read once
  if not IsInGuild() or reader.open then return end
  reader.open = true
  reader.queue, reader.queued = {}, {}
  reader.busy = true
  QueueViewable()
  reader.queue[#reader.queue + 1] = { kind = "log", tab = 0 }
  C_Timer.After(0.5, Step)
end

function B.OnClose()
  reader.open, reader.busy, reader.job = false, false, nil
end

local function Got(kind)
  local job = reader.job
  if not reader.open or not job or job.kind ~= kind or reader.got then return end
  -- the event doesn't say which tab: one arriving within ~0.2 s of our query
  -- is the reply for an earlier tab, not the one we just asked for. Look
  -- again shortly in case it was ours after all (or ours came at once).
  if kind == "tab" and GetTime() - (reader.queriedAt or 0) < 0.15 then
    if not job.recheck then
      job.recheck = true
      C_Timer.After(0.25, function() if reader.job == job and not reader.got then Got(kind) end end)
    end
    return
  end
  reader.got = true
  C_Timer.After(0.3, function()
    if reader.job ~= job then return end
    -- an empty read to double-check goes to the front of the queue again
    if Finish(job) then table.insert(reader.queue, 1, job) end
    reader.job = nil
    Step()
  end)
end

ns.RegisterEvent("GUILDBANKFRAME_OPENED", B.OnOpen)
ns.RegisterEvent("GUILDBANKFRAME_CLOSED", B.OnClose)
ns.RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", function(kind)
  local GB = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker
  if GB and kind == GB then B.OnOpen() end
end)
ns.RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", function(kind)
  local GB = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker
  if GB and kind == GB then B.OnClose() end
end)
ns.RegisterEvent("GUILDBANKBAGSLOTS_CHANGED", function() Got("tab") end)
ns.RegisterEvent("GUILDBANKLOG_UPDATE", function() Got("log") end)
ns.RegisterEvent("GUILDBANK_UPDATE_MONEY", function() B.ReadMoney() end)
ns.RegisterEvent("GUILDBANK_UPDATE_TABS", function()
  if not reader.open then return end
  QueueViewable()
end)

------------------------------------------------------------------------
-- Looking things up
------------------------------------------------------------------------
-- tabs this character may see, in order
function B.Tabs()
  local b = G()
  local out = {}
  if not b then return out end
  for tab, t in pairs(b.tabs) do
    if MayHold(tab, t) then out[#out + 1] = { tab = tab, data = t } end
  end
  table.sort(out, function(a, c) return a.tab < c.tab end)
  return out
end

-- totals per item across the visible tabs: { [id] = { id, n, tabs = { [tab] = n }, s } }
function B.Totals()
  local out = {}
  for _, v in ipairs(B.Tabs()) do
    for _, it in pairs(v.data.items or {}) do
      local t = out[it.id]
      if not t then t = { id = it.id, n = 0, tabs = {}, s = it.s }; out[it.id] = t end
      t.n = t.n + (it.n or 1)
      t.tabs[v.tab] = (t.tabs[v.tab] or 0) + (it.n or 1)
    end
  end
  return out
end

function B.FormatMoney(copper)
  copper = math.floor(copper or 0)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local gs = tostring(g):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return ("|cffffd700%sg|r |cffc7c7cf%ds|r |cffeda55f%dc|r"):format(gs, s, c)
end

------------------------------------------------------------------------
-- Item requests: members ask, officers hand over or decline
------------------------------------------------------------------------
local function EncodeReq(r)
  return table.concat({ "1", Safe(r.id), Safe(r.by), Enc.ToB36(r.item or 0), tostring(r.qty or 1), Safe(r.note),
                        r.status, Enc.ToB36(r.ts or 0), Safe(r.actor), Enc.ToB36(r.created or 0) }, "^")
end

local function DecodeReq(text)
  local f = Enc.Split(text, "^")
  if f[1] ~= "1" or not f[2] or f[2] == "" or not B.STATUS[f[7] or ""] then return nil end
  local note = (f[6] or ""):gsub("|", "") -- (shown in chat and the UI: no formatting codes)
  return { id = f[2], by = f[3], item = Enc.FromB36(f[4]), qty = Num(f[5], 1, 999, 1), -- as B.Request allows
           note = note ~= "" and note or nil, status = f[7], ts = Enc.FromB36(f[8]), actor = f[9],
           created = Enc.FromB36(f[10]) }
end

B.DecodeReq = DecodeReq -- for the officer change log

-- what was asked, by whom and when: fixed once posted (officers and the
-- requester only move the status along). Compared as sent, since EncodeReq
-- blanks some characters.
local function SameAsk(old, new)
  return Safe(old.by) == Safe(new.by) and (old.item or 0) == (new.item or 0) and (old.qty or 1) == (new.qty or 1)
    and (old.created or 0) == (new.created or 0) and Safe(old.note) == Safe(new.note)
end

local function Allowed(old, new, relayed)
  local actor = new.actor
  if not actor or actor == "" then return false end
  if not old then
    if new.status == "open" then return actor == new.by and P.IsOfficer(actor, "bankask") end
    -- we missed the earlier steps (caught up from a relay): trust the requester or an officer
    return relayed and (actor == new.by or P.IsOfficer(actor, "bankreq")) and P.IsOfficer(new.by, "bankask") or false
  end
  if not SameAsk(old, new) then return false end
  if P.IsOfficer(actor, "bankreq") then return true end
  -- the requester: cancel what's open, or reopen what they cancelled (not
  -- what an officer declined or gave)
  if actor ~= old.by then return false end
  return (new.status == "cancelled" and old.status == "open") or (new.status == "open" and old.status == "cancelled")
end

-- done with: handled a week ago, or still open a month after it was asked
-- (nobody is going to hand it over now, and it shouldn't sync forever)
local function Finished(r)
  if r.status == "open" then return ns.Now() - (r.created or r.ts or 0) > B.EXPIRE_OPEN end
  return ns.Now() - (r.ts or 0) > B.KEEP_DONE
end

local function ApplyReq(r, silent)
  local b = G()
  if not b or Finished(r) or Gone(r.id) then return false end
  local old = b.requests[r.id]
  if old and (old.ts or 0) >= (r.ts or 0) then return false end
  if not Allowed(old, r, true) then return false end
  b.requests[r.id] = r
  if not silent then
    if not old and r.by ~= ns.MyKey() and P.CanEdit("bankreq") and ns.Option("alertBankRequest") then
      local info = ns.Loot and ns.Loot.ItemInfo(r.item)
      ns.Print(("%s asks the guild bank for %s x%d. Type /fhub to hand it over."):format(ns.ShortName(r.by),
        (info and info.link) or ("item " .. r.item), r.qty))
    elseif old and r.by == ns.MyKey() and old.status ~= r.status and ns.Option("alertMyRequest") then
      local info = ns.Loot and ns.Loot.ItemInfo(r.item)
      ns.Print(("Your guild bank request for %s: %s."):format((info and info.link) or ("item " .. r.item),
        B.STATUS[r.status]:lower()))
    end
  end
  ns.Fire("BANK_CHANGED")
  return true
end

local function CommitReq(r)
  r.ts = math.max(ns.Now(), (r.ts or 0) + 1)
  r.actor = ns.MyKey()
  local b = G()
  if not b or not Allowed(b.requests[r.id], r) then return nil end
  b.requests[r.id] = r
  ns.Send("q", EncodeReq(r))
  ns.Fire("BANK_CHANGED")
  return r
end

local counter = 0
function B.Request(itemID, qty, note)
  if not itemID or not IsInGuild() or not P.CanEdit("bankask") then return nil end
  counter = counter + 1
  return CommitReq({ id = "b" .. Enc.ToB36(ns.Now()) .. Enc.ToB36(math.random(0, 1295)) .. counter, by = ns.MyKey(),
                     item = itemID, qty = math.max(1, math.min(999, tonumber(qty) or 1)),
                     note = note and note ~= "" and note:sub(1, 80) or nil, status = "open", created = ns.Now() })
end

function B.SetStatus(r, status)
  local c = {}
  for k, v in pairs(r) do c[k] = v end
  -- (our own change is first-hand, even to a passed-on copy, so it's remembered once cleared)
  c.relayed = nil
  c.status = status
  return CommitReq(c)
end

function B.Requests()
  local b = G()
  local out = {}
  for _, r in pairs(b and b.requests or {}) do
    if not Finished(r) and r.status ~= "cancelled" then out[#out + 1] = r end
  end
  table.sort(out, function(a, c)
    if (a.status == "open") ~= (c.status == "open") then return a.status == "open" end
    return (a.created or 0) > (c.created or 0)
  end)
  return out
end

function B.OpenCount()
  local n = 0
  for _, r in ipairs(B.Requests()) do if r.status == "open" then n = n + 1 end end
  return n
end

local MAX_OPEN = 10  -- open bank requests per member, so nobody can flood the officers
local MAX_TOTAL = 30 -- and requests of any kind (handled ones are kept a week)
local function HandleReq(sender, payload, replayed)
  local r = DecodeReq(payload)
  if not r or not ns.TimeOK(r.ts) or not ns.TimeOK(r.created) then return end
  -- handled and cleared here: an old copy from someone who missed that
  if Gone(r.id) then return end
  -- requesters must be guild members, so made-up names can't get round MAX_OPEN
  if next(ns.roster) and not ns.roster[r.by] then return end
  local b = G()
  local old = b and b.requests[r.id]
  -- (a cancelled request opened again counts as a new open one)
  if not old or (r.status == "open" and old.status ~= "open") then
    local open, total = 0, 0
    for _, x in pairs(b and b.requests or {}) do
      if x.by == r.by then
        total = total + 1
        if x.status == "open" then open = open + 1 end
      end
    end
    if open >= MAX_OPEN or (not old and total >= MAX_TOTAL) then return end
  end
  -- the actor must be the sender (or the sender an officer); copies passed on
  -- by other members during catch-up only fill in requests we don't have yet
  if not ns.FirstHand(sender, r.actor, "bankreq") then
    if old then return end
    r.relayed = true
    -- a request we never saw, open or handled: only from the member answering
    -- our catch-up (so nobody can ask in someone else's name, or hand things
    -- over in an officer's)
    if not replayed then
      if not ns.RelayGate(sender, "d", function() HandleReq(sender, payload, true) end) then return end
    end
  end
  ApplyReq(r)
end
ns.CommHandlers.q = function(sender, payload) HandleReq(sender, payload, false) end

------------------------------------------------------------------------
-- Catch-up
------------------------------------------------------------------------
-- requests catch-up passes on: not finished, and (once the roster has loaded)
-- from guild members only, since others refuse the rest
local function Shared(r)
  return not Finished(r) and (not next(ns.roster) or ns.roster[r.by] ~= nil)
end

function B.SendDigest()
  local b = G()
  if not b then return end
  local parts = { "m=" .. Enc.ToB36(b.money and b.money.ts or 0), "p=" .. Enc.ToB36(b.perm and b.perm.ts or 0) }
  -- count only requests catch-up passes on, so the counts can match
  local maxTs, n = 0, 0
  for _, r in pairs(b.requests) do
    if Shared(r) then n = n + 1 end
    if (r.ts or 0) > maxTs then maxTs = r.ts end
  end
  parts[#parts + 1] = "q=" .. Enc.ToB36(maxTs) .. "." .. n
  for tab, t in pairs(b.tabs) do parts[#parts + 1] = "t" .. tab .. "=" .. Enc.ToB36(t.ts or 0) end
  for tab, l in pairs(b.logs) do parts[#parts + 1] = "l" .. tab .. "=" .. Enc.ToB36(l.ts or 0) end
  ns.Send("d", "1^" .. table.concat(parts, ","))
end

local function HandleDigest(sender, payload, retried)
  -- the permission map only comes from the Guild Master's own client (nobody
  -- may pass it on, see the p handler); the rest comes from the usual relay
  local b = G()
  if not b then return end
  local member = ns.AmRelayFor(sender)
  local gmMap = b.perm ~= nil and b.perm.by == ns.MyKey() and b.perm.src == "own" and P.IsGuildMaster()
  if not member and not gmMap then return end
  -- a brand-new member may not be in our roster yet: their rank decides what they may get
  if P.RankIndex(sender) == nil and not retried then
    ns.RequestRoster()
    C_Timer.After(5, function() HandleDigest(sender, payload, true) end)
    return
  end
  local f = Enc.Split(payload, "^")
  local theirs = {}
  for _, item in ipairs(Enc.Split(f[2] or "", ",")) do
    local k, v = item:match("^(.-)=([%w%.]+)$")
    if k then theirs[k] = v end
  end
  local function Ts(k) return Enc.FromB36((theirs[k] or "0"):match("^(%w+)")) end
  if gmMap and b.perm.ts > Ts("p") then ns.SendTo(sender, "p", EncodePerm(b.perm)) end
  if not member then return end
  if b.money and b.money.ts > Ts("m") then SendMoney(sender) end
  local qTs, qN = (theirs.q or ""):match("^(%w+)%.(%d+)$")
  qTs, qN = Enc.FromB36(qTs), tonumber(qN) or 0
  local n = 0
  for _, r in pairs(b.requests) do if Shared(r) then n = n + 1 end end
  for _, r in pairs(b.requests) do
    if (qN < n or (r.ts or 0) > qTs) and Shared(r) then ns.SendTo(sender, "q", EncodeReq(r)) end
  end
  for tab, t in pairs(b.tabs) do
    if (t.ts or 0) > Ts("t" .. tab) then Distribute(tab, "t", t, sender) end
  end
  for tab, l in pairs(b.logs) do
    if (l.ts or 0) > Ts("l" .. tab) then Distribute(tab, "l", l, sender) end
  end
end
ns.CommHandlers.d = function(sender, payload) HandleDigest(sender, payload, false) end

ns.RegisterDigest(function() B.SendDigest() end)

-- tidy finished (and long-unanswered) requests, and those of members who
-- have left the guild: only with a loaded roster, and not if it would drop
-- most of them (a roster that's still filling in must not wipe them; as
-- Alts.PruneLeft)
function B.PruneRequests()
  local b = G()
  if not b then return end
  local now = ns.Now()
  local roster = next(ns.roster) and IsInGuild() and ns.roster
  local left, total = {}, 0
  for id, r in pairs(b.requests) do
    if Finished(r) then
      b.requests[id] = nil
      -- (remembered, so an old open copy can't bring it back; one dropped
      -- for being open too long is refused by its date anyway)
      if r.status ~= "open" and not r.relayed then b.requestsGone[id] = r.ts or now end
    else
      total = total + 1
      if roster and not roster[r.by] then left[#left + 1] = id end
    end
  end
  if #left > 0 and #left * 2 <= total then
    for _, id in ipairs(left) do b.requests[id] = nil end
  end
  for id, ts in pairs(b.requestsGone) do
    if type(ts) ~= "number" or now - ts > B.GONE_KEEP then b.requestsGone[id] = nil end
  end
end
ns.On("LOGIN", function()
  C_Timer.After(50, function() B.PruneRequests() end)
end)
