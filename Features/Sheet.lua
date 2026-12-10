-- Sheet: each member's character sheet (equipped gear, enchants, talents and
-- average item level), shared by their own FableHub so guildmates can look
-- them up from anywhere, even while they're offline. On by default; Settings >
-- Privacy turns it off (account-wide), which sends one "withdrawn" sheet that
-- replaces the old copies everywhere.
--
-- Saved data
--   FableHubDB.mySheets[charKey] = { ts, text, sentTs, sentAt }
--     our own characters' latest sheet: its version (ts, server time of the
--     change), its whole message text (a "k full", below), the version last
--     sent to the guild and when (sentAt, ns.Now()). Kept apart from
--     FableHubDB.chars, so nothing here can leak into the character records.
--   g.sheets[charKey] = { ts, at, class, race, lvl, ilvl, miss, pts, text,
--                         full, relayed, off }
--     ts       the owner's version, from the message
--     at       when we stored it, or last heard the owner send that version
--              (ns.Now())
--     ilvl     average item level x10 (an integer), as the owner worked it out
--     miss     how many of the ready check's enchant slots have no enchant
--     pts      points per tree, "31/20/0"
--     text     "<gear>^<talents>" exactly as sent (checked on arrival, decoded
--              only when shown)
--     full     true = gear and talents held; nil = a summary from catch-up
--     relayed  true = passed on by a guildmate, not the owner (the owner's
--              own copy always replaces it)
--     off      true = the owner stopped sharing (no gear, talents or item level kept)
--   Guild roster members and our own key only (our own sheet is mirrored in).
--   Cleanup.lua forgets leavers with the other per-member tables, and drops
--   sheets not heard of for KEEP_DAYS.
--
-- Messages (fields split by "^", numbers base36; the first field is the
-- format version, and a version we don't know is ignored; extra fields at the
-- end are ignored. Comm.lua's header has the sync format rules for 1.x. In k
-- the first field also names the kind, "1" full and "2" summary, so a new
-- format of either takes a new number.)
--   k full     1^<key>^<ts>^<class>^<race>^<lvl>^<ilvl10>^<miss>^<p1/p2/p3>^<gear>^<talents>^<flag>
--              gear    = "<slot>=<itemId>.<enchantId>.<suffix>" joined by ",",
--                        slots 1-19 (the game's inventory slots) in rising order,
--                        empty slots left out; suffix may be negative ("-1a")
--              talents = one string of rank digits per talent tree, joined by
--                        ".": tree cells in tier-then-column order (4 columns),
--                        trailing zeros dropped. By position, so it doesn't
--                        depend on the order the game lists talents in (read
--                        by Features/Talents.lua; on Forever a talent it
--                        couldn't place on the grid is left out here, though
--                        its ranks count in the points).
--              flag    = "1" sharing; "0" withdrawn (item level, enchants,
--                        points, gear and talents empty)
--              The owner sends it to the guild; anyone answers an "a" with it by whisper.
--   k summary  2^<entry>~<entry>...   entry = <key>:<ts>:<class>:<lvl>:<ilvl10>:<miss>:<p1/p2/p3>[:0]
--              (a trailing ":0" marks a withdrawn sheet). A relay's whispered
--              answer to "n". Extra ":" fields after the 8th are ignored, but
--              an 8th, when there, must be "0" or "1": a new entry field
--              goes 9th, with the 8th always sent ("1" for sharing).
--   (Fields added to a full sheet after 1.0 don't survive a pass through an
--   older FableHub: a copy it passes on is rebuilt from the fields it knows.
--   And our own sheet is compared whole (BodyOf), so a FableHub that adds
--   fields must compare only the fields older ones pass on, or copies
--   passed on by them would look changed and make it send its sheet again.)
--   n          1^<newest ts we hold>^<how many sheets we hold>  (catch-up request,
--              to the guild; a DIGESTS letter in Comm.lua, so its gap, answer
--              budget and relay windows apply). The count is every sheet we
--              hold (ours too, as the relay counts); the newest leaves out our
--              own, and in the session's first request (at login) those heard
--              before it, so what changed while we were away still comes.
--   a          1^<key>^<ts of the full sheet we hold first-hand, 0 for none
--              or only a passed-on one>  ("send me their sheet", by whisper)
--
-- Trust (the sender is always the one the game reports, never a name in the text)
--   1. First-hand: a full sheet from its own character (exact name, not a
--      first-name-only match), a roster member. Kept when newer than ours, or
--      when ours was only passed on (the owner's word wins even over a copy
--      that claims to be newer).
--   2. Passed-on full sheet: only by whisper, as the answer to an "a" we sent
--      that member about that character in the last ASK_WAIT seconds, dated
--      no later than now, and newer than what we hold. Kept marked relayed.
--   3. Summaries: only by whisper, and only through ns.RelayGate(sender, "n",
--      replay, true): the member answering our catch-up while it's due (no
--      shortcut for officers). Entries dated later than now are skipped (a
--      relay only passes on past versions). A summary never replaces a full
--      sheet of the same or a newer version. Kept marked relayed.
--   4. A copy of OUR OWN sheet (never first-hand) dated no later than now, at
--      or above our version, that differs from ours makes us send ours again,
--      newer (at most once per REASSERT_GAP per member setting it off; only
--      once our login check has run; with sharing off, a withdrawn one). Our
--      next version goes past it, and what it goes past (beatTs) is never
--      later than now, so ours is never dated ahead (a second at most).
--      We never store copies of our own sheet.
-- Checks on everything received (any failure drops the whole message): key a
-- roster member's name (no "-", at most 64 bytes, none of the separators),
-- ts not more than 5 minutes ahead (ns.TimeOK), class a known class, race
-- letters only (16 at most), level 1-100, item level x10 at most 3000,
-- missing enchants at most 19, at most 4 trees of at most 80 points, at most
-- 19 gear entries in rising slot order with item 1-10^6, enchant 0-10^5 and
-- suffix within +-10^5, at most 4 talent trees of 40 digits 0-5, a full sheet
-- at most MAX_FULL bytes, a summary batch at most MAX_BATCH entries. In a
-- summary batch, an entry for someone no longer in our roster is skipped
-- (rosters differ a little between clients). Item links are only ever built
-- here from the numbers, never taken from a message.
--
-- Answering
--   n  only when we're the member who answers that requester (ns.AmRelayFor):
--      one summary batch by whisper with what's newer than theirs (everything
--      when they hold fewer), newest first, as much as fits in one message.
--   a  any roster member by exact name, by whisper; at most ANSWERS_PER_MIN
--      answers per asker per minute, each character to the same asker at most
--      once per ANSWER_KEY_GAP, counted in Comm.lua's answer budget (none
--      while it's used up or the send queue is over BUSY_QUEUE). About
--      someone else: only when we hold something newer than they do. About
--      ourselves: whenever their version differs from ours (so a made-up
--      copy claiming to be newer is put right). One "a" gets at most one full
--      sheet back. While our own sharing is off, only asks about ourselves are
--      answered, and only with our withdrawn sheet (so a full copy of ours
--      someone still holds is put right); asks about anyone else aren't.
-- Asking (S.Ask, for the Inspect panel): the character itself if it's online
-- with a FableHub that shares sheets, else the member who'd answer our
-- catch-up among those online with one. At most one ask per character per
-- ASK_WAIT seconds, and MAX_ASKS waiting at once.
--
-- Our own sheet: read at login (+10 s) and after gear, talent or level changes
-- (SETTLE seconds after the latest change, at most SETTLE_MAX after the first,
-- so a swap made piece by piece goes out whole). Talent changes include the
-- game only saying our talents a while after login (Talents.lua's
-- TALENTS_CHANGED); until it does, the points and talents of the last sheet we
-- made are kept (none when there's no earlier one), never blanked. Items the game is still
-- loading are read again when they arrive (GET_ITEM_INFO_RECEIVED for those
-- items only), up to 5 times; then the shared version we had (if any) is kept
-- rather than one with a wrong item level. A new version only when the text differs; at most
-- one "k" to the guild per SEND_GAP (Comm.lua's queue also waits out combat
-- and boss fights). At login it's only sent when it changed since we last
-- sent it (a fresh start, ns.DATA_EPOCH, clears sentTs), or that was over
-- RESHARE_AGE ago. With sharing off, nothing is read and nothing is answered;
-- a withdrawn sheet that hasn't gone out yet goes at the next login.

local _, ns = ...
local Enc = ns.Encode
local S = {}
ns.Sheet = S

S.MIN_VERSION = "0.36.0"   -- first FableHub that shares sheets
S.SETTLE = 30              -- seconds changes settle before we read our sheet
S.SETTLE_MAX = 120         -- ... but no longer than this after the first change
S.SEND_GAP = 300           -- at most one sheet of ours to the guild this often
S.RESHARE_AGE = 86400      -- at login, re-send an unchanged sheet last sent longer ago than this
S.ASK_WAIT = 60            -- an ask waits this long for its answer
S.MAX_ASKS = 10            -- asks waiting at once
S.ANSWERS_PER_MIN = 5      -- answers to one asker per minute
S.ANSWER_KEY_GAP = 600     -- the same character to the same asker at most this often
S.REASSERT_GAP = 300       -- per member making us send ours again
S.KEEP_DAYS = 120          -- sheets not heard of for this long are dropped (Cleanup.lua)
S.MAX_FULL = 900           -- bytes in one full sheet
S.MAX_BATCH = 300          -- entries in one summary batch
S.MAX_SMALL = 80           -- bytes in an "a" or "n"

local MAX_TS = 4294967296
local MAX_KEY = 64
local MAX_ITEM, MAX_ENCHANT, MAX_SUFFIX = 1000000, 100000, 100000
local MAX_LEVEL, MAX_ILVL10, MAX_MISS, MAX_POINTS = 100, 3000, 19, 80
-- (40 digits a tree on the wire, though UI/TalentView.lua draws only 28, its
-- 4 x 7 grid. The difference is on purpose: a sheet with longer strings, from
-- a newer client or a talent layout with more rows, is still accepted and
-- shared, and the character panel shows its points per tree instead of
-- drawing it. Don't make one match the other.)
local MAX_TREES, MAX_CELLS, MAX_RANK = 4, 40, 5
local TALENT_COLUMNS = 4
-- A summary batch must fit in one message (Comm.lua MAX_PARTS.k = 40 parts):
-- we send at most 38 parts' worth, and refuse more than 40 parts' worth. (So
-- MAX_BATCH entries only fit when they're short: an answer stops at the bytes.)
local function Chunk()
  local CI = ns.CommInternal
  return (CI and CI.CHUNK) or 234
end
local function BatchBytes() return Chunk() * 38 end

local CLASSES = { WARRIOR = true, PALADIN = true, HUNTER = true, ROGUE = true, PRIEST = true, SHAMAN = true,
                  MAGE = true, WARLOCK = true, DRUID = true, DEATHKNIGHT = true, MONK = true, DEMONHUNTER = true,
                  EVOKER = true }
-- the slots averaged for item level: everything but the shirt (4) and tabard (19)
local ILVL_SLOTS = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }
local TWO_HAND = { INVTYPE_2HWEAPON = true }

local floor, max, min = math.floor, math.max, math.min
local B36, Num, Split = Enc.ToB36, Enc.Num, Enc.Split

local function Sharing() return ns.Option("shareSheet") and true or false end
S.Sharing = Sharing

-- g.sheets, made only when something is stored (create), so a message that
-- stores nothing never adds to saved data
local function Sheets(create)
  local g = ns.GuildDB()
  if not g then return nil end
  if create and type(g.sheets) ~= "table" then g.sheets = {} end
  return type(g.sheets) == "table" and g.sheets or nil
end
S.All = Sheets

local function MySheets()
  if type(FableHubDB.mySheets) ~= "table" then FableHubDB.mySheets = {} end
  return FableHubDB.mySheets
end

------------------------------------------------------------------------
-- Checking fields (strict: nil when anything is off)
------------------------------------------------------------------------
local function ValidKey(key)
  if type(key) ~= "string" or key == "" or #key > MAX_KEY then return nil end
  if key:find("[%-%^~:,=/%.|%c]") then return nil end
  if ns.NormalizeName(key) ~= key then return nil end
  return key
end

-- a base36 number that may start with "-"
local function SignedNum(s, limit)
  if type(s) ~= "string" then return nil end
  if s:sub(1, 1) == "-" then
    local v = Num(s:sub(2), limit)
    return v and -v or nil
  end
  return Num(s, limit)
end

-- "1v/k/0" (wire) -> "67/20/0" (display), nil if invalid. "" is no trees.
local function PointsFromWire(s)
  if type(s) ~= "string" then return nil end
  if s == "" then return "" end
  local parts = Split(s, "/")
  if #parts > MAX_TREES then return nil end
  for i, p in ipairs(parts) do
    local v = Num(p, MAX_POINTS)
    if not v then return nil end
    parts[i] = tostring(v)
  end
  return table.concat(parts, "/")
end

local function PointsToWire(s)
  if type(s) ~= "string" or s == "" then return "" end
  local parts = Split(s, "/")
  for i, p in ipairs(parts) do parts[i] = B36(tonumber(p) or 0) end
  return table.concat(parts, "/")
end

-- gear text -> { [slot] = { id, ench, suffix } }, nil if invalid
local function DecodeGear(s)
  if type(s) ~= "string" then return nil end
  local out = {}
  if s == "" then return out end
  local entries = Split(s, ",")
  if #entries > 19 then return nil end
  local last = 0
  for _, e in ipairs(entries) do
    local slot, id, ench, suffix = e:match("^(%w+)=(%w+)%.(%w+)%.(%-?%w+)$")
    slot, id, ench, suffix = Num(slot, 19), Num(id, MAX_ITEM), Num(ench, MAX_ENCHANT), SignedNum(suffix, MAX_SUFFIX)
    if not slot or slot <= last or not id or id < 1 or not ench or not suffix then return nil end
    last = slot
    out[slot] = { id = id, ench = ench, suffix = suffix }
  end
  return out
end

-- talents text -> { "rank digits", ... }, nil if invalid
local function DecodeTalents(s)
  if type(s) ~= "string" then return nil end
  if s == "" then return {} end
  local trees = Split(s, ".")
  if #trees > MAX_TREES then return nil end
  for _, t in ipairs(trees) do
    if #t > MAX_CELLS or not t:find("^[0-5]*$") then return nil end
  end
  return trees
end

local function ValidRace(s)
  return type(s) == "string" and #s <= 16 and s:find("^%u%a*$") ~= nil
end

-- a whole "k full" -> sheet table (see the header), nil if anything is off
local function DecodeFull(text)
  if type(text) ~= "string" or #text > S.MAX_FULL then return nil end
  local f = Split(text, "^")
  if f[1] ~= "1" or #f < 12 then return nil end
  local key, ts = ValidKey(f[2]), Num(f[3], MAX_TS)
  local class, race = f[4], f[5]
  local lvl, ilvl, miss = Num(f[6], MAX_LEVEL), Num(f[7], MAX_ILVL10), Num(f[8], MAX_MISS)
  local pts = PointsFromWire(f[9])
  if not key or not ts or not CLASSES[class or ""] or not ValidRace(race) or not lvl or lvl < 1
    or not ilvl or not miss or not pts then return nil end
  if not DecodeGear(f[10]) or not DecodeTalents(f[11]) then return nil end
  local flag = f[12]
  if flag ~= "1" and flag ~= "0" then return nil end
  local off = flag == "0"
  if off and (f[10] ~= "" or f[11] ~= "" or ilvl ~= 0 or miss ~= 0 or pts ~= "") then return nil end
  return { key = key, ts = ts, class = class, race = race, lvl = lvl, ilvl = ilvl, miss = miss, pts = pts,
           text = f[10] .. "^" .. f[11], off = off or nil }
end
S.DecodeFull = DecodeFull

-- the part of a full sheet that's its content (everything after key and ts)
local function BodyOf(text)
  return type(text) == "string" and text:match("^1%^[^%^]*%^[^%^]*%^(.*)$") or nil
end

-- what a summary says, to compare a copy of ours with our own
local function SummarySig(e)
  return table.concat({ e.class or "", e.lvl or 0, e.off and 0 or (e.ilvl or 0), e.off and 0 or (e.miss or 0),
                        e.off and "" or (e.pts or ""), e.off and "0" or "1" }, ":")
end

-- a summary batch -> list of entries, nil if anything is off
local function DecodeBatch(text)
  if type(text) ~= "string" or #text > Chunk() * 40 then return nil end
  local f = Split(text, "^")
  if f[1] ~= "2" or not f[2] or f[2] == "" then return nil end
  local raw = Split(f[2], "~")
  if #raw > S.MAX_BATCH then return nil end
  local out = {}
  for i, r in ipairs(raw) do
    local p = Split(r, ":")
    if #p < 7 then return nil end
    local key, ts, class = ValidKey(p[1]), Num(p[2], MAX_TS), p[3]
    local lvl, ilvl, miss, pts = Num(p[4], MAX_LEVEL), Num(p[5], MAX_ILVL10), Num(p[6], MAX_MISS), PointsFromWire(p[7])
    if not key or not ts or not ns.TimeOK(ts) or not CLASSES[class or ""] or not lvl or lvl < 1 or not ilvl
      or not miss or not pts then return nil end
    if p[8] ~= nil and p[8] ~= "0" and p[8] ~= "1" then return nil end
    out[i] = { key = key, ts = ts, class = class, lvl = lvl, ilvl = ilvl, miss = miss, pts = pts,
               off = p[8] == "0" or nil }
  end
  return out
end
S.DecodeBatch = DecodeBatch

------------------------------------------------------------------------
-- Building messages
------------------------------------------------------------------------
-- content fields of a sheet table (everything after key and ts)
local function EncodeBody(s)
  if s.off then
    return table.concat({ s.class, s.race, B36(s.lvl), "0", "0", "", "", "", "0" }, "^")
  end
  return table.concat({ s.class, s.race, B36(s.lvl), B36(s.ilvl), B36(s.miss), PointsToWire(s.pts),
                        s.text or "^", "1" }, "^")
end

local function EncodeFull(key, ts, s)
  return "1^" .. key .. "^" .. B36(ts) .. "^" .. EncodeBody(s)
end
S.EncodeFull = EncodeFull

local function EncodeEntry(key, e)
  local out = table.concat({ key, B36(e.ts), e.class, B36(e.lvl), B36(e.off and 0 or e.ilvl or 0),
                             B36(e.off and 0 or e.miss or 0), e.off and "" or PointsToWire(e.pts) }, ":")
  return e.off and (out .. ":0") or out
end

------------------------------------------------------------------------
-- Reading our own character
------------------------------------------------------------------------
local function SafeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f, g, h, i, j = pcall(fn, ...)
  if ok then return a, b, c, d, e, f, g, h, i, j end
  return nil
end

-- item:<id>:<enchant>:<gem1-4>:<suffix>:... -> id, enchant, suffix (nil: not an item link)
local function ParseLink(link)
  if type(link) ~= "string" then return nil end
  local s = link:match("item:([%-%d:]+)")
  if not s then return nil end
  local f = Split(s, ":")
  local id = tonumber(f[1])
  if not id or id < 1 or id > MAX_ITEM then return nil end
  local ench, suffix = tonumber(f[2] ~= "" and f[2] or nil) or 0, tonumber(f[7] ~= "" and f[7] or nil) or 0
  if ench < 0 or ench > MAX_ENCHANT then ench = 0 end
  if suffix < -MAX_SUFFIX or suffix > MAX_SUFFIX then suffix = 0 end
  return floor(id), floor(ench), floor(suffix)
end
S.ParseLink = ParseLink

-- an item's level (nil while the game hasn't loaded the item: asked for) and where it's worn
local function ItemLevel(link, id)
  local CI = C_Item
  local _, _, _, equipLoc = SafeCall(CI and CI.GetItemInfoInstant, link)
  local lvl = SafeCall(CI and CI.GetDetailedItemLevelInfo, link)
  if type(lvl) ~= "number" or lvl <= 0 then
    local name, _, _, base, _, _, _, _, loc = SafeCall((CI and CI.GetItemInfo) or GetItemInfo, link)
    if name and type(base) == "number" then lvl = base else lvl = nil end
    if not equipLoc and type(loc) == "string" then equipLoc = loc end
  end
  if not lvl then SafeCall(CI and CI.RequestLoadItemDataByID, id) end
  return lvl, equipLoc
end

-- points in each tree (Scan.lua's TreePoints), "31/20/0"
local function Points()
  local trees = ns.TreePoints and ns.TreePoints() or {}
  local out = {}
  for i = 1, min(#trees, MAX_TREES) do out[i] = tostring(max(0, min(MAX_POINTS, floor(tonumber(trees[i].points) or 0)))) end
  return table.concat(out, "/")
end

-- rank digits per tree, by position (tier, column); nil while the game
-- hasn't said our talents (Features/Talents.lua)
local function TalentText()
  local all = ns.Talents and ns.Talents.Read()
  if not all then return nil end
  local trees = {}
  for tab = 1, min(#all, MAX_TREES) do
    local cells, last = {}, 0
    for _, t in ipairs(all[tab].talents) do
      local tier, column, rank = tonumber(t.tier), tonumber(t.col), tonumber(t.rank)
      if tier and column and rank and column >= 1 and column <= TALENT_COLUMNS and tier >= 1 then
        local idx = (floor(tier) - 1) * TALENT_COLUMNS + floor(column)
        if idx <= MAX_CELLS and rank > 0 then
          cells[idx] = min(MAX_RANK, floor(rank))
          if idx > last then last = idx end
        end
      end
    end
    local digits = {}
    for c = 1, last do digits[c] = cells[c] or 0 end
    trees[tab] = table.concat(digits)
  end
  return table.concat(trees, ".")
end

-- points and talent text: the game's, or while it can't say, those of the
-- last sheet we made (so a late answer never blanks what we shared)
local function TalentParts()
  local text = TalentText()
  if text then return Points(), text end
  local me = ns.MyKey()
  local e = me and MySheets()[me]
  local had = type(e) == "table" and DecodeFull(e.text) or nil
  if had and not had.off then
    return had.pts or "", had.text:match("%^(.*)$") or ""
  end
  return "", ""
end

-- Our character now, as a sheet table; pending = { [itemId] = true } of the
-- items whose levels aren't loaded yet (the average leaves them out), nil when
-- none. nil when the game can't say.
local function Capture()
  local _, class = UnitClass("player")
  if not CLASSES[class or ""] then return nil end
  local _, race = SafeCall(UnitRace, "player")
  if not ValidRace(race) then race = "Unknown" end
  local lvl = max(1, min(MAX_LEVEL, floor(tonumber(UnitLevel("player")) or 1)))
  local gear, levels, locs, pending = {}, {}, {}, nil
  for slot = 1, 19 do
    local link = SafeCall(GetInventoryItemLink, "player", slot)
    local id, ench, suffix = ParseLink(link)
    if id then
      gear[#gear + 1] = B36(slot) .. "=" .. B36(id) .. "." .. B36(ench) .. "." .. (suffix < 0 and ("-" .. B36(-suffix)) or B36(suffix))
      local il, loc = ItemLevel(link, id)
      if il then
        levels[slot] = il
      elseif slot ~= 4 and slot ~= 19 then
        pending = pending or {}
        pending[id] = true
      end
      locs[slot] = { loc = loc, ench = ench }
    end
  end
  -- average: a two-hander with nothing in the off hand counts twice
  local sum = 0
  for _, slot in ipairs(ILVL_SLOTS) do sum = sum + (levels[slot] or 0) end
  if not locs[17] and locs[16] and TWO_HAND[locs[16].loc or ""] then sum = sum + (levels[16] or 0) end
  local ilvl = min(MAX_ILVL10, floor(sum * 10 / #ILVL_SLOTS + 0.5))
  -- missing enchants: the ready check's slots (Data/Consumables.lua)
  local Cons, miss = ns.Consumables, 0
  for _, slot in ipairs(Cons and Cons.ENCHANT_SLOTS or {}) do
    local e = locs[slot]
    if e and e.ench == 0 and not (slot == 17 and Cons.NO_ENCHANT_EQUIP[e.loc or ""]) then miss = miss + 1 end
  end
  local pts, talents = TalentParts()
  local s = { class = class, race = race, lvl = lvl, ilvl = ilvl, miss = min(MAX_MISS, miss), pts = pts,
              text = table.concat(gear, ",") .. "^" .. talents }
  return s, pending
end
S.Capture = Capture

------------------------------------------------------------------------
-- Our own sheet: versions and sending
------------------------------------------------------------------------
local started = false
local beatTs = 0          -- a copy of ours claimed this version: our next one goes past it
local lastSentAt = -1e9   -- GetTime() our last sheet went to the guild
local sendQueued, sendAgain = false, false

local function Mine()
  local me = ns.MyKey()
  local e = me and MySheets()[me]
  if type(e) ~= "table" or type(e.text) ~= "string" then return nil, me end
  return e, me
end

-- our own sheet into g.sheets, as its owner (so catch-up passes it on). The
-- version already there is left alone (a reload changes nothing), unless it
-- was stored long enough ago that Cleanup.lua would soon drop it.
local function Mirror()
  local mine, me = Mine()
  local list = mine and Sheets(true)
  if not list then return end
  local s = DecodeFull(mine.text)
  if not s then return end
  local cur = list[me]
  if type(cur) == "table" and cur.ts == s.ts and not cur.relayed
    and ns.Now() - (tonumber(cur.at) or 0) < S.KEEP_DAYS * 86400 / 2 then return end
  list[me] = { ts = s.ts, at = ns.Now(), class = s.class, race = s.race, lvl = s.lvl,
               ilvl = (not s.off) and s.ilvl or nil, miss = (not s.off) and s.miss or nil,
               pts = (not s.off) and s.pts or nil, text = (not s.off) and s.text or nil,
               full = (not s.off) or nil, off = s.off }
end

-- a new version of ours when the content differs (or `force`); true if made
local function NewVersion(s, force)
  local me = ns.MyKey()
  if not me or not ValidKey(me) then return false end
  local all = MySheets()
  local cur = all[me]
  if type(cur) ~= "table" then cur = nil end
  local body = EncodeBody(s)
  if cur and not force and BodyOf(cur.text) == body then return false end
  local ts = max(ns.Now(), (cur and tonumber(cur.ts) or 0) + 1, beatTs + 1)
  cur = cur or {}
  cur.ts, cur.text = ts, EncodeFull(me, ts, s)
  all[me] = cur
  Mirror()
  ns.Fire("SHEET_CHANGED", me)
  return true
end

local function SendNow()
  local mine = Mine()
  if not mine or not IsInGuild() then return end
  -- (counted as sent once it has really gone out, not when queued: the
  -- queue waits out combat and catch-up traffic, and a logout empties it.
  -- What didn't go out goes at the next login.)
  local ts = mine.ts
  ns.QueueMsg("k", mine.text, { onSent = function()
    if mine.ts == ts then mine.sentTs, mine.sentAt = ts, ns.Now() end
  end })
  lastSentAt = GetTime()
end

-- send our latest to the guild, at most once per SEND_GAP (again: even
-- when that version went out already, the login re-share)
function S.SendSoon(again)
  if again then sendAgain = true end
  if sendQueued then return end
  sendQueued = true
  C_Timer.After(max(0, lastSentAt + S.SEND_GAP - GetTime()), function()
    sendQueued = false
    local mine = Mine()
    if mine and (sendAgain or mine.sentTs ~= mine.ts) then SendNow() end
    sendAgain = false
  end)
end

-- Reading our sheet. QueueCapture: soon (earlier requests win over later
-- ones). QueueSettle, for a change: SETTLE seconds after the latest change,
-- but no later than SETTLE_MAX after the first one, so a gear swap made piece
-- by piece goes out whole. While changes settle, nothing reads it sooner.
local captureAt, captureGen, firstChangeAt = nil, 0, nil
local waitingIds, tries = nil, 0  -- items the game is loading for us: { [itemId] = true }
local function ArmCapture(at)
  captureGen = captureGen + 1
  local gen = captureGen
  captureAt = at
  C_Timer.After(max(0, at - GetTime()), function()
    if gen ~= captureGen then return end
    captureAt, firstChangeAt = nil, nil
    S.Refresh()
  end)
end
local function QueueCapture(delay)
  local at = GetTime() + delay
  if firstChangeAt or (captureAt and captureAt <= at) then return end
  ArmCapture(at)
end
local function QueueSettle()
  local now = GetTime()
  firstChangeAt = firstChangeAt or now
  local at = min(now + S.SETTLE, firstChangeAt + S.SETTLE_MAX)
  -- (several events for one change: one timer)
  if captureAt and math.abs(captureAt - at) < 1 then return end
  ArmCapture(at)
end

-- read our sheet now; a new version is sent (see the header)
function S.Refresh()
  if not started or not Sharing() then return end
  local s, pending = Capture()
  if not s then return end
  if pending then
    if tries < 5 then
      -- (the game is loading some items: read again once they're in)
      tries = tries + 1
      waitingIds = pending
      QueueCapture(10)
      return
    end
    -- (still not loaded after 5 tries: keep the version we have rather than
    -- send one with a wrong item level; the next change tries again. With no
    -- shared one yet, or a withdrawn one while sharing is on, this one is
    -- better than nothing.)
    tries, waitingIds = 0, nil
    local mine = Mine()
    local had = mine and DecodeFull(mine.text)
    if had and not had.off then return end
  end
  tries, waitingIds = 0, nil
  if NewVersion(s) then S.SendSoon() end
end

-- a withdrawn sheet, when the last one we made wasn't one already (force:
-- even when we never made one, for a made-up copy of ours going round)
local function Withdraw(force)
  local mine = Mine()
  local cur = mine and DecodeFull(mine.text)
  if (not mine and not force) or (cur and cur.off and not force) then return false end
  local _, class = UnitClass("player")
  local _, race = SafeCall(UnitRace, "player")
  local s = { off = true, class = CLASSES[class or ""] and class or (cur and cur.class) or "WARRIOR",
              race = ValidRace(race) and race or (cur and cur.race) or "Unknown",
              lvl = max(1, min(MAX_LEVEL, floor(tonumber(UnitLevel("player")) or 1))) }
  if NewVersion(s, true) then S.SendSoon() end
  return true
end

function S.SetSharing(on)
  ns.SetOption("shareSheet", on)
  if on then
    tries = 0
    QueueCapture(1)
  else
    Withdraw()
  end
  ns.Fire("SHEET_CHANGED", ns.MyKey())
end

-- login: read and send once our key is settled (the roster may rename us)
local function LoginCheck(attempt)
  if not (IsInGuild() and ns.GuildKey() and ns.MyKey() and (ns._myKeyConfirmed or attempt >= 8)) then
    if attempt < 30 then C_Timer.After(2, function() LoginCheck(attempt + 1) end) end
    return
  end
  started = true
  if not Sharing() then
    Withdraw()
    Mirror()
    -- (a withdrawn sheet that never went out: turned off and logged out
    -- within SEND_GAP, or out of a guild. It goes now.)
    local mine = Mine()
    if mine and mine.sentTs ~= mine.ts then S.SendSoon()
    -- (and once a day, like a shared sheet: a guildmate who missed it, or
    -- held a full copy from before, is told again)
    elseif mine and ns.Now() - (tonumber(mine.sentAt) or 0) > S.RESHARE_AGE then S.SendSoon(true) end
    return
  end
  local s, pending = Capture()
  if s and pending then
    -- (items still loading: Refresh sends it once they're in)
    waitingIds = pending
    tries = 1
    QueueCapture(10)
  elseif s then
    NewVersion(s)
  end
  Mirror()
  local mine = Mine()
  if mine and mine.sentTs ~= mine.ts then S.SendSoon()
  elseif mine and ns.Now() - (tonumber(mine.sentAt) or 0) > S.RESHARE_AGE then S.SendSoon(true) end
end

------------------------------------------------------------------------
-- Reading anyone's sheet
------------------------------------------------------------------------
-- a stored entry -> what the UI gets (see S.Get)
local function Decoded(e)
  if type(e) ~= "table" then return nil end
  local out = { class = e.class, race = e.race, lvl = e.lvl, ts = e.ts, at = tonumber(e.at),
                relayed = e.relayed and true or false,
                off = e.off and true or false, full = e.full and true or false, miss = e.miss, pts = e.pts }
  if not e.off and e.ilvl then out.ilvl10, out.ilvl = e.ilvl, e.ilvl / 10 end
  if e.full and type(e.text) == "string" then
    local gearText, talentText = e.text:match("^([^%^]*)%^(.*)$")
    out.gear = DecodeGear(gearText) or {}
    out.talents = DecodeTalents(talentText) or {}
  end
  return out
end

-- Our own character as it is right now (read live, even with sharing off):
-- { class, race, lvl, ilvl, ilvl10, miss, pts, gear, talents, ts, relayed = false,
--   off = sharing is off, full = true }
function S.Mine()
  local s = Capture()
  if not s then return nil end
  local mine = Mine()
  local out = Decoded({ class = s.class, race = s.race, lvl = s.lvl, ilvl = s.ilvl, miss = s.miss, pts = s.pts,
                        text = s.text, full = true, ts = mine and mine.ts or 0 })
  out.off = not Sharing()
  return out
end

-- A character's sheet as we hold it:
-- { class, race, lvl, ilvl (61.4), ilvl10 (614), miss, pts = "31/20/0",
--   gear = { [slot] = { id, ench, suffix } }, talents = { "0532...", ... },
--   ts, at, relayed, off, full }  (gear and talents only when full; at = when we
--   received it, or last heard the owner send that version). nil: nothing held.
function S.Get(key)
  if not key then return nil end
  if key == ns.MyKey() then return S.Mine() end
  local list = Sheets()
  return list and Decoded(list[key]) or nil
end

-- just the average item level (61.4), nil when unknown or not shared
function S.ItemLevel(key)
  if key and key == ns.MyKey() then
    local s = Capture()
    return s and s.ilvl / 10 or nil
  end
  local list = Sheets()
  local e = list and list[key]
  if type(e) ~= "table" or e.off or not e.ilvl then return nil end
  return e.ilvl / 10
end

-- an item link to show for one of a sheet's gear entries (built from the numbers)
function S.ItemString(g)
  return ("item:%d:%d:::::%d"):format(g.id or 0, g.ench or 0, g.suffix or 0)
end

-- A sheet's gear slots with no enchant, by the same rule as the count the
-- owner sends (the ready check's slots; an off-hand that can't be enchanted
-- doesn't count): { [slot] = true }, and how many.
function S.MissingSlots(gear)
  local Cons, out, n = ns.Consumables, {}, 0
  for _, slot in ipairs(Cons and Cons.ENCHANT_SLOTS or {}) do
    local g = type(gear) == "table" and gear[slot]
    if g and (g.ench or 0) == 0 then
      local loc
      if slot == 17 then
        local _, _, _, l = SafeCall(C_Item and C_Item.GetItemInfoInstant, g.id)
        loc = l
      end
      if not (slot == 17 and Cons.NO_ENCHANT_EQUIP[loc or ""]) then out[slot] = true; n = n + 1 end
    end
  end
  return out, n
end

------------------------------------------------------------------------
-- Receiving
------------------------------------------------------------------------
local pendingAsk = {}    -- [key] = { to = member asked, at = GetTime() }
local answers = {}       -- [asker] = { n, since = GetTime() }: answers to their asks this minute
local answeredKey = {}   -- [asker .. "\1" .. key] = GetTime() we last answered that ask
local reassertFrom = {}  -- [sender] = GetTime() their copy of ours last made us send ours again
local heardFrom = {}     -- [key] = true: sent us a sheet message this session (their FableHub shares sheets)
-- [key] = true: their sheet was stored this session before our first catch-up
-- request (left out of its newest; emptied once it's sent)
local storedNow = {}
local digestSent = false -- our first sheet catch-up request this session went out

-- does this member's FableHub share sheets?
local function Capable(key)
  if heardFrom[key] then return true end
  local ver = ns.present[key]
  return ver ~= nil and ns.VersionNumber(ver) >= ns.VersionNumber(S.MIN_VERSION)
end
S.Capable = Capable

-- an exact roster member (not ourselves, not matched by first name only)
local function Member(sender)
  return type(sender) == "string" and sender ~= ns.MyKey() and next(ns.roster) ~= nil and ns.roster[sender] ~= nil
    and not ns.IsLooseSender(sender)
end

-- a copy of our own sheet arrived: if it's at or past our version and says
-- something else, ours goes out again, newer (see the header, rule 4). Only
-- once our login check has run; with sharing off, a withdrawn one goes out.
-- (A copy of ours is never first-hand: dated later than now, it's made up and
-- the caller drops it.)
local function CheckOwn(sender, ts, sig, full)
  if not started or not Member(sender) then return end
  local mine = Mine()
  local cur = mine and DecodeFull(mine.text)
  if cur then
    if ts < cur.ts then return end
    local same
    if full then same = ts == cur.ts and BodyOf(mine.text) == full
    else same = ts == cur.ts and SummarySig(cur) == sig end
    if same then return end
  end
  local now = GetTime()
  if reassertFrom[sender] and now - reassertFrom[sender] < S.REASSERT_GAP then return end
  reassertFrom[sender] = now
  -- (never past now: our next version mustn't be dated in the future)
  beatTs = max(beatTs, min(ts, ns.Now()))
  if not Sharing() then
    -- (sharing off: a withdrawn one goes past it, never our full sheet)
    Withdraw(true)
  elseif not cur then
    -- (nothing of ours made yet: our first one goes past it)
    QueueCapture(2)
  elseif NewVersion(cur, true) then
    S.SendSoon()
  end
end

local function Store(s, relayed)
  local list = Sheets(true)
  if not list then return end
  list[s.key] = { ts = s.ts, at = ns.Now(), class = s.class, race = s.race, lvl = s.lvl,
                  ilvl = (not s.off) and s.ilvl or nil, miss = (not s.off) and s.miss or nil,
                  pts = (not s.off) and s.pts or nil, text = (not s.off) and s.text or nil,
                  full = (not s.off) or nil, relayed = relayed or nil, off = s.off and true or nil }
  if not digestSent then storedNow[s.key] = true end
  ns.Fire("SHEET_CHANGED", s.key)
end

local function HandleFull(sender, payload, channel)
  local s = DecodeFull(payload)
  if not s or not ns.TimeOK(s.ts) or not next(ns.roster) then return end
  if s.key == ns.MyKey() then
    if s.ts > ns.Now() then return end -- (a copy of ours from the future: made up)
    return CheckOwn(sender, s.ts, nil, BodyOf(payload))
  end
  if not ns.roster[s.key] or not Member(sender) then return end
  local list = Sheets()
  local cur = list and list[s.key]
  if type(cur) ~= "table" then cur = nil end
  if sender == s.key then
    -- first-hand: the owner's word (rule 1)
    if cur and not cur.relayed then
      if cur.ts > s.ts then return end
      if cur.ts == s.ts and (cur.full or cur.off) then
        -- (the version we hold, again: still current)
        if ns.Now() - (cur.at or 0) > 86400 then cur.at = ns.Now() end
        return
      end
    end
    pendingAsk[s.key] = nil
    Store(s, false)
    return
  end
  -- passed on: only our own ask's answer, and only a version from the past (rule 2)
  if channel ~= "WHISPER" or s.ts > ns.Now() then return end
  local p = pendingAsk[s.key]
  if not p or p.to ~= sender or GetTime() - p.at > S.ASK_WAIT then return end
  if cur and (cur.ts > s.ts or (cur.ts == s.ts and (cur.full or cur.off))) then return end
  pendingAsk[s.key] = nil
  Store(s, true)
end

local function HandleBatch(sender, payload, channel, replayed)
  if channel ~= "WHISPER" or not Member(sender) then return end
  local list = DecodeBatch(payload)
  if not list then return end
  if not replayed then
    -- (rule 3: only from the member answering our catch-up, while it's due;
    -- officers get no shortcut here)
    if not ns.RelayGate(sender, "n", function() HandleBatch(sender, payload, channel, true) end, true) then return end
  end
  local me, now = ns.MyKey(), ns.Now()
  local changed = false
  for _, e in ipairs(list) do
    if e.ts > now then
      -- (a relay only passes on versions from the past: skipped)
    elseif e.key == me then
      CheckOwn(sender, e.ts, SummarySig(e))
    elseif ns.roster[e.key] then
      local all = Sheets(true)
      local cur = all and all[e.key]
      if type(cur) ~= "table" then cur = nil end
      if all and (not cur or e.ts > cur.ts) then
        all[e.key] = { ts = e.ts, at = ns.Now(), class = e.class, race = cur and cur.race or nil, lvl = e.lvl,
                       ilvl = (not e.off) and e.ilvl or nil, miss = (not e.off) and e.miss or nil,
                       pts = (not e.off) and e.pts or nil, relayed = true, off = e.off }
        if not digestSent then storedNow[e.key] = true end
        changed = true
      end
    end
  end
  if changed then ns.Fire("SHEET_CHANGED") end
end

ns.CommHandlers.k = function(sender, payload, channel)
  if type(payload) ~= "string" then return end
  local kind = payload:sub(1, 2)
  if Member(sender) then heardFrom[sender] = true end
  if kind == "1^" then HandleFull(sender, payload, channel)
  elseif kind == "2^" then HandleBatch(sender, payload, channel, false) end
end

-- what we'd answer an ask about `key` with: full text, version (nil: nothing to send)
local function FullFor(key)
  if key == ns.MyKey() then
    local mine = Mine()
    if mine and DecodeFull(mine.text) then return mine.text, tonumber(mine.ts) end
    return nil
  end
  local list = Sheets()
  local e = list and list[key]
  if type(e) ~= "table" or not (e.full or e.off) or not e.race then return nil end
  if e.full and type(e.text) ~= "string" then return nil end
  return EncodeFull(key, e.ts, e), e.ts
end

ns.CommHandlers.a = function(sender, payload, channel)
  if channel ~= "WHISPER" or type(payload) ~= "string" or #payload > S.MAX_SMALL then return end
  if not Member(sender) then return end
  heardFrom[sender] = true
  local f = Split(payload, "^")
  if f[1] ~= "1" then return end
  local key, theirs = ValidKey(f[2]), Num(f[3], MAX_TS)
  if not key or not theirs or key == sender then return end
  local sharing = Sharing()
  -- (sharing off: asks about us only, answered with our withdrawn sheet)
  if not sharing and key ~= ns.MyKey() then return end
  local text, ts = FullFor(key)
  if not text or not ts then return end
  if not sharing then
    local d = DecodeFull(text)
    if not (d and d.off) then return end
  end
  -- (about ourselves: whenever theirs differs, so a made-up copy claiming to
  -- be newer is corrected too; anyone else's: only when ours is newer)
  if ts == theirs or (key ~= ns.MyKey() and ts < theirs) then return end
  local now = GetTime()
  local pair = sender .. "\1" .. key
  if answeredKey[pair] and now - answeredKey[pair] < S.ANSWER_KEY_GAP then return end
  local a = answers[sender]
  if not a or now - a.since >= 60 then a = { n = 0, since = now }; answers[sender] = a end
  if a.n >= S.ANSWERS_PER_MIN then return end
  -- (Comm.lua's answer budget, shared with catch-up answers; nothing while
  -- a lot is already waiting to go out)
  local CI = ns.CommInternal
  if CI and (ns.QueueLength() > CI.BUSY_QUEUE or CI.OverBudget(sender)) then return end
  a.n = a.n + 1
  answeredKey[pair] = now
  if CI then CI.CountAnswer(sender) end
  ns.SendTo(sender, "k", text)
end

ns.CommHandlers.n = function(sender, payload)
  if type(payload) ~= "string" or #payload > S.MAX_SMALL then return end
  if not Member(sender) then return end
  heardFrom[sender] = true
  if not ns.AmRelayFor(sender) then return end
  local f = Split(payload, "^")
  if f[1] ~= "1" then return end
  local theirs, theirN = Num(f[2], MAX_TS), Num(f[3], 100000)
  if not theirs or not theirN then return end
  local list = Sheets()
  if not list then return end
  local me = ns.MyKey()
  local held = {}
  for key, e in pairs(list) do
    if type(e) == "table" and (ns.roster[key] or key == me) and type(e.ts) == "number" and CLASSES[e.class or ""] then
      held[#held + 1] = key
    end
  end
  local all = theirN < #held
  local send = {}
  for _, key in ipairs(held) do
    if key ~= sender and (all or list[key].ts > theirs) then send[#send + 1] = key end
  end
  if #send == 0 then return end
  table.sort(send, function(x, y)
    if list[x].ts ~= list[y].ts then return list[x].ts > list[y].ts end
    return x < y
  end)
  local out, bytes, cap = {}, 2, BatchBytes()
  for _, key in ipairs(send) do
    local entry = EncodeEntry(key, list[key])
    if #out >= S.MAX_BATCH or bytes + #entry + 1 > cap then break end
    out[#out + 1] = entry
    bytes = bytes + #entry + 1
  end
  ns.SendTo(sender, "k", "2^" .. table.concat(out, "~"))
end

-- our catch-up request: the newest version and how many we hold. The count
-- is what the relay counts (ours included). The newest leaves out our own
-- sheet (made or re-made at login, newer than what we missed while away), and
-- in the first request of the session also the sheets heard before it (other
-- members logging in at the same time); later requests (/fhub sync) count
-- those, so a second round right after the first sends nothing again.
function S.SendDigest()
  local list = Sheets()
  local me = ns.MyKey()
  local newest, n = 0, 0
  for key, e in pairs(list or {}) do
    if type(e) == "table" and (ns.roster[key] or key == me or not next(ns.roster)) and type(e.ts) == "number"
      and CLASSES[e.class or ""] then
      n = n + 1
      if key ~= me and not storedNow[key] and e.ts > newest then newest = e.ts end
    end
  end
  digestSent = true
  storedNow = {}
  ns.Send("n", "1^" .. B36(newest) .. "^" .. B36(n))
end
ns.RegisterDigest(function() S.SendDigest() end)

------------------------------------------------------------------------
-- Asking for someone's sheet
------------------------------------------------------------------------
local function ExpireAsks(now)
  for key, p in pairs(pendingAsk) do
    if now - p.at > S.ASK_WAIT then pendingAsk[key] = nil end
  end
end

-- Ask for `key`'s full sheet (see the header). Returns who we asked, or nil
-- when we didn't (asked a moment ago, too many waiting, nobody to ask).
function S.Ask(key)
  local me = ns.MyKey()
  if not key or key == me or not ns.roster[key] or not IsInGuild() then return nil end
  local now = GetTime()
  ExpireAsks(now)
  if pendingAsk[key] then return nil end
  local waiting = 0
  for _ in pairs(pendingAsk) do waiting = waiting + 1 end
  if waiting >= S.MAX_ASKS then return nil end
  local target
  if ns.IsOnline(key) and Capable(key) then
    target = key
  else
    local CI = ns.CommInternal
    target = CI and CI.BestRelay(me, function(k) return k ~= key and k ~= me and Capable(k) end) or nil
  end
  if not target or target == me then return nil end
  local list = Sheets()
  local cur = list and list[key]
  -- (0 for a passed-on copy: one claiming to be newer mustn't stop the answer)
  local held = (type(cur) == "table" and (cur.full or cur.off) and not cur.relayed and cur.ts) or 0
  pendingAsk[key] = { to = target, at = now }
  ns.SendTo(target, "a", "1^" .. key .. "^" .. B36(held))
  return target
end

-- is an ask for `key` still waiting for its answer? (the Inspect panel's
-- "Asking for their details...")
function S.Asking(key)
  local p = key and pendingAsk[key]
  return p ~= nil and GetTime() - p.at <= S.ASK_WAIT
end

------------------------------------------------------------------------
-- Events
------------------------------------------------------------------------
local function Changed() if started and Sharing() then QueueSettle() end end
ns.RegisterEvent("PLAYER_EQUIPMENT_CHANGED", Changed)
ns.RegisterEvent("UNIT_INVENTORY_CHANGED", function(unit) if unit == "player" then Changed() end end)
ns.RegisterEvent("CHARACTER_POINTS_CHANGED", Changed)
ns.RegisterEvent("PLAYER_TALENT_UPDATE", Changed)
ns.RegisterEvent("PLAYER_LEVEL_UP", Changed)
-- (Talents.lua: our talents changed, or the game has only now said them)
ns.On("TALENTS_CHANGED", Changed)
-- (only the items we're waiting on: other addons load items all the time)
ns.RegisterEvent("GET_ITEM_INFO_RECEIVED", function(itemId)
  if not (waitingIds and waitingIds[tonumber(itemId) or 0]) then return end
  waitingIds[tonumber(itemId)] = nil
  if started and Sharing() then QueueCapture(1) end
end)

-- drop what's no longer needed from the answer and ask limits
local function Prune()
  local now = GetTime()
  ExpireAsks(now)
  for k, a in pairs(answers) do if now - a.since >= 60 then answers[k] = nil end end
  for k, t in pairs(answeredKey) do if now - t >= S.ANSWER_KEY_GAP then answeredKey[k] = nil end end
  for k, t in pairs(reassertFrom) do if now - t >= S.REASSERT_GAP then reassertFrom[k] = nil end end
  for k in pairs(heardFrom) do if not ns.roster[k] then heardFrom[k] = nil end end
  for k in pairs(storedNow) do if not ns.roster[k] then storedNow[k] = nil end end
end

local ticking = false
ns.On("LOGIN", function()
  C_Timer.After(10, function() LoginCheck(1) end)
  if not ticking then
    ticking = true
    C_Timer.NewTicker(60, Prune)
  end
end)

-- sizes of this file's in-memory tables (for ns._sizes, Comm.lua)
function S.Sizes(out, Count)
  out.sheetAsks, out.sheetAnswers, out.sheetAnsweredKey = Count(pendingAsk), Count(answers), Count(answeredKey)
  out.sheetReassert, out.sheetHeard, out.sheetStoredNow = Count(reassertFrom), Count(heardFrom), Count(storedNow)
end

-- for /fhub bug: held, full, summaries only, passed on, withdrawn; our own sheet
function S.Status()
  local held, full, summary, relayed, off = 0, 0, 0, 0, 0
  for _, e in pairs(Sheets() or {}) do
    if type(e) == "table" then
      held = held + 1
      if e.off then off = off + 1 elseif e.full then full = full + 1 else summary = summary + 1 end
      if e.relayed then relayed = relayed + 1 end
    end
  end
  local mine = Mine()
  return { held = held, full = full, summary = summary, relayed = relayed, off = off,
           sharing = Sharing(), ts = mine and mine.ts, sentAt = mine and mine.sentAt }
end
