-- Search: the box in the new window's title bar (UI/Shell.lua) and its
-- results, plus /fhub find <text>. It only looks through what this computer
-- already knows: nothing is sent or asked for.
--
-- Sources (each one a group in the results, in this order):
--   Players: everyone in the guild roster (and stored members while it loads).
--     Choosing one opens Members with them selected (panel:ShowQuery) and
--     their character panel (UI/Inspect.lua); right-clicking one opens the
--     member menu (UI/MemberMenu.lua).
--   Recipes: every recipe a guildmate shared, by its name or the name of the
--     item it makes, with who can craft it (online first). Opens Recipes.
--   Guild Bank: items in the bank tabs this character may see (the same rule
--     as the Contents page, GuildBank.MayHold), with how many and which tab.
--     Opens Contents.
--   Loot history: each item handed out (deleted entries left out), who got it
--     and how long ago. Opens Loot history.
--   Each page opens with panel:ShowQuery(text, id): what was typed in its own
--   filter box and the chosen row selected (the accent bar) and scrolled to.
-- Item names only come from what this computer already knows (Loot.lua's
-- item cache and FableHubDB.itemIndex): search never asks the game to load
-- an item. An item whose name isn't known yet is left out, and found once its
-- name arrives and the list is rebuilt (LOOT_CHANGED).
-- A source is
--   Search.AddSource({
--     id, title,          -- "players", "Players" (the group's heading)
--     events = { ... },   -- bus events (ns.Fire) after which its list is out of date
--     collect(),          -- -> list of entries { text = the name searched and
--                         --    shown, also = (optional) a second name that's
--                         --    searched too, plus whatever show/sub/open need }
--     show(entry, q),     -- -> the result's text (Search.Highlight marks the match)
--     sub(entry),         -- -> the dimmed text on its right
--     open(entry, query), -- opens it (query = what was typed)
--     menu(entry),        -- (optional) what right-clicking it opens
--     inCombat = true,    -- (optional) rebuilt in combat too (a small list
--                         --    that must never go stale: the bank's tabs)
--   })
-- A source's list is built the first time it's searched, and again after
-- its events: collect() makes the whole list at once, then the lower-case
-- copies that matching needs are made in slices of 500 entries a frame (so a
-- big list never stalls the game). While the results list is open, a source
-- is rebuilt at most once every 2 seconds (a busy guild changes all the
-- time); the results are run again when the wait is over. In combat an older
-- list is used rather than rebuilding, except for sources marked inCombat.
--
-- Matching: lower case, plain text (no patterns), at least 2 letters, run
-- 0.15 seconds after the last key. A match at the start of a word ranks
-- first, then one inside a word, then one in the second name (`also`); then
-- the shorter name, then A to Z. Each group shows its best 4 and how many
-- matched in all.
--
-- Results: a 360-wide list under the box (at most 420 tall). Enter opens the
-- selected result (the top one unless Tab moved it), Tab / Shift+Tab move
-- through them, Escape clears the box, and clicking anywhere else closes the
-- list.

local _, ns = ...
local T, UI = ns.Theme, ns.UI
local Search = {}
ns.Search = Search

Search.MIN_CHARS = 2      -- letters needed before anything is searched
Search.DELAY = 0.15       -- seconds after the last key
Search.SLICE = 500        -- entries made ready per frame when a list is rebuilt
Search.PER_GROUP = 4      -- results shown per group
Search.REBUILD_GAP = 2    -- seconds between rebuilds of one source while the results show
local DROP_W, DROP_MAX_H = 360, 420
local HEAD_H, ITEM_H = 22, 24

-- characters that start a new word (as well as a space)
local SEP = "[%-%(%)%[%]%.,'\"/:_]"

local sources = {}
Search.sources = sources

-- what was typed, ready to match: trimmed and lower case
local function Normalise(text)
  local s = tostring(text or ""):lower()
  s = s:gsub("^%s+", "")
  s = s:gsub("%s+$", "")
  return s
end

-- letters, not bytes (accented letters take two bytes)
local function CharCount(s)
  local _, n = s:gsub("[^\128-\191]", "")
  return n
end

-- the same text with every word start marked by a space in front
local function Words(lower)
  return " " .. (lower:gsub(SEP, " "))
end

------------------------------------------------------------------------
-- Sources and their lists
------------------------------------------------------------------------
function Search.AddSource(src)
  src.dirty = true
  sources[#sources + 1] = src
  for _, ev in ipairs(src.events or {}) do
    ns.On(ev, function() src.dirty = true end)
  end
  return src
end

-- make the next slice of a list being rebuilt ready; true when it's done
local function Step(src)
  local raw = src.building
  if not raw then return true end
  local stop = math.min(#raw, src.pos + Search.SLICE)
  for i = src.pos + 1, stop do
    local e = raw[i]
    local lower = tostring(e.text or ""):lower()
    e.lower, e.words = lower, Words(lower)
    if e.also then e.alsoLower = tostring(e.also):lower() end
  end
  src.pos = stop
  if stop < #raw then
    src.async = true
    C_Timer.After(0, src.step)
    return false
  end
  src.entries, src.building = raw, nil
  if src.async then
    src.async = nil
    Search.Refresh() -- (the list finished in the background: show its results)
  end
  return true
end

-- the source's list, rebuilt if it's out of date
local function Ensure(src)
  if src.building then return end
  if src.entries and not src.dirty then return end
  if src.entries and not src.inCombat and InCombatLockdown and InCombatLockdown() then
    return -- the older list will do for now
  end
  -- (the results are open: at most one rebuild every REBUILD_GAP seconds,
  -- then the search runs again with the new list)
  local now = GetTime()
  if src.entries and src.builtAt and Search.IsOpen() and now - src.builtAt < Search.REBUILD_GAP then
    if not src.waiting then
      src.waiting = true
      C_Timer.After(Search.REBUILD_GAP - (now - src.builtAt) + 0.01, function()
        src.waiting = nil
        Search.Refresh()
      end)
    end
    return
  end
  src.dirty, src.builtAt = false, now
  local ok, raw = pcall(src.collect)
  if not ok then ns.ReportError("search " .. tostring(src.id) .. ": " .. tostring(raw)); raw = nil end
  src.building, src.pos = type(raw) == "table" and raw or {}, 0
  src.step = src.step or function() Step(src) end
  Step(src)
end

-- 0 = at the start of a word, 1 = inside one, 2 = in the second name, nil = no match
local function Rank(e, q, qw)
  if not e.lower:find(q, 1, true) then
    if e.alsoLower and e.alsoLower:find(q, 1, true) then return 2 end
    return nil
  end
  if e.words:find(qw, 1, true) then return 0 end
  return 1
end

local function Better(ra, a, rb, b)
  if ra ~= rb then return ra < rb end
  if #a.lower ~= #b.lower then return #a.lower < #b.lower end
  return a.lower < b.lower
end

-- Search every source. Returns nil when there's too little to search,
-- else a list of groups { src, total, items = the best few, in order }
-- (only groups with matches), and the text as matched.
-- now: finish any list still being built first (a one-off search with no
-- dropdown to fill in later, e.g. /fhub find in the old window)
function Search.Query(text, now)
  local q = Normalise(text)
  if CharCount(q) < Search.MIN_CHARS then return nil, q end
  local qw = Words(q)
  local out = {}
  for _, src in ipairs(sources) do
    Ensure(src)
    if now then while src.building do Step(src) end end
    local list = src.entries
    local total, best, ranks = 0, {}, {}
    if list then
      local keep = Search.PER_GROUP
      for i = 1, #list do
        local e = list[i]
        local r = Rank(e, q, qw)
        if r then
          total = total + 1
          local n = #best
          if n < keep or Better(r, e, ranks[n], best[n]) then
            local pos = n < keep and n + 1 or n
            while pos > 1 and Better(r, e, ranks[pos - 1], best[pos - 1]) do
              best[pos], ranks[pos] = best[pos - 1], ranks[pos - 1]
              pos = pos - 1
            end
            best[pos], ranks[pos] = e, r
          end
        end
      end
    end
    if total > 0 then out[#out + 1] = { src = src, total = total, items = best } end
  end
  return out, q
end

-- an entry's text with the match picked out in the accent colour; the rest
-- in r, g, b (alpha a). "|" in the text is shown as it is.
function Search.Highlight(e, q, r, g, b, a)
  local text = tostring(e.text or "")
  local p
  if q and q ~= "" then
    p = (e.words or Words(text:lower())):find(Words(q), 1, true) -- (the start of a word first)
    if not p then p = text:lower():find(q, 1, true) end
  end
  local base = ("|c%02x%02x%02x%02x"):format(math.floor((a or 1) * 255), r * 255, g * 255, b * 255)
  local function Esc(s) return (s:gsub("|", "||")) end
  if not p then return base .. Esc(text) .. "|r" end
  local stop = p + #q - 1
  return base .. Esc(text:sub(1, p - 1)) .. "|r|c" .. T.AccentHex() .. Esc(text:sub(p, stop)) .. "|r"
    .. base .. Esc(text:sub(stop + 1)) .. "|r"
end

------------------------------------------------------------------------
-- Players
------------------------------------------------------------------------
local function PlayerInfo(key)
  local r = ns.roster[key]
  local rec = ns.MemberRecord and ns.MemberRecord(key)
  local classFile = (rec and rec.class) or (r and r.class)
  local online = (r and r.online) or key == ns.MyKey()
  local level = (r and r.level) or (rec and rec.level)
  return classFile, online and true or false, level, r and r.rank
end

Search.AddSource({
  id = "players",
  title = "Players",
  events = { "ROSTER_CHANGED", "DATA_CHANGED" },
  collect = function()
    local out = {}
    for _, m in ipairs(ns.AllMembers and ns.AllMembers() or {}) do
      out[#out + 1] = { text = ns.ShortName(m.key), key = m.key }
    end
    return out
  end,
  show = function(e, q)
    local classFile, online = PlayerInfo(e.key)
    local r, g, b = ns.ClassColor(classFile)
    return ns.Icons.Dot(online) .. " " .. ns.Icons.Class(classFile, 14) .. " " .. Search.Highlight(e, q, r, g, b, online and 1 or 0.6)
  end,
  sub = function(e)
    local _, _, level, rank = PlayerInfo(e.key)
    return ((level and tostring(level)) or "") .. ((rank and rank ~= "") and ("  " .. rank) or "")
  end,
  open = function(e, query)
    if not (FableHubFrame and FableHubFrame:IsShown()) then ns.ToggleUI() end
    UI.ShowPanel("roster")
    local p = UI._panels.roster
    if p and p.frame and p.frame.ShowQuery then p.frame:ShowQuery(query, e.key) end
    if UI.NEW and ns.Inspect then ns.Inspect.Open(e.key) end
  end,
  menu = function(e) UI.MemberMenu(e.key) end,
})

------------------------------------------------------------------------
-- Items: names only from what this computer already knows
------------------------------------------------------------------------
local function SafeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e = pcall(fn, ...)
  if ok then return a, b, c, d, e end
  return nil
end

-- an item's name and quality from Loot.lua's cache or the saved item index,
-- nil when neither has it (never asks the game to load it)
local function KnownItem(id)
  id = tonumber(id)
  if not id then return nil end
  local L = ns.Loot
  local c = L and L.CachedInfo and L.CachedInfo(id)
  if c and type(c.name) == "string" and c.name ~= "" then return c.name, tonumber(c.quality) end
  local idx = FableHubDB and FableHubDB.itemIndex
  local rec = type(idx) == "table" and idx[id]
  if type(rec) == "table" and type(rec.n) == "string" and rec.n ~= "" then return rec.n, tonumber(rec.q) end
  return nil
end
Search.KnownItem = KnownItem

local QUALITY = { [0] = { 0.62, 0.62, 0.62 }, [1] = { 1, 1, 1 }, [2] = { 0.12, 1, 0 }, [3] = { 0, 0.44, 0.87 },
                  [4] = { 0.64, 0.21, 0.93 }, [5] = { 1, 0.5, 0 } }
local function QualityRGB(q)
  local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if type(c) == "table" and c.r then return c.r, c.g, c.b end
  c = QUALITY[q or 1] or QUALITY[1]
  return c[1], c[2], c[3]
end

-- an item's icon (GetItemInfoInstant never asks the server)
local function ItemIcon(id)
  local _, _, _, _, tex = SafeCall(C_Item and C_Item.GetItemInfoInstant, id)
  return ("|T%s:14:14:0:0:64:64:5:59:5:59|t "):format(tostring(tex or "Interface\\Icons\\INV_Misc_QuestionMark"))
end

-- open page id with what was typed in its filter and row `key` chosen
local function OpenPage(id, query, key)
  if not (FableHubFrame and FableHubFrame:IsShown()) then ns.ToggleUI() end
  UI.ShowPanel(id)
  local p = UI._panels[id]
  if p and p.frame and p.frame.ShowQuery then p.frame:ShowQuery(query, key) end
end

local function Plain(s) return (tostring(s or ""):gsub("|", "")) end

------------------------------------------------------------------------
-- Recipes: by recipe name, or the name of the item it makes
------------------------------------------------------------------------
Search.AddSource({
  id = "recipes",
  title = "Recipes",
  -- (who's online is worked out when shown, in sub(), so the roster coming
  -- and going doesn't rebuild this big list)
  events = { "DATA_CHANGED", "LOOT_CHANGED" },
  collect = function()
    local out = {}
    if not ns.Crafting then return out end
    for skillLine, agg in pairs(ns.Crafting()) do
      for id, crafters in pairs(agg.recipes or {}) do
        local name, known = ns.RecipeName(id, true)
        local item = tonumber(agg.outputs and agg.outputs[id])
        local itemName, q = KnownItem(item)
        local text = (known and name) or itemName
        if text then
          out[#out + 1] = { text = text, also = (itemName and itemName ~= text) and itemName or nil, id = id,
                            skillLine = skillLine, item = item, quality = q, crafters = crafters }
        end
      end
    end
    return out
  end,
  show = function(e, q)
    local icon = e.item and ItemIcon(e.item) or (ns.Icons.Prof(e.skillLine, 14) .. " ")
    local r, g, b = QualityRGB(e.quality)
    return icon .. Search.Highlight(e, q, r, g, b, 1)
  end,
  sub = function(e)
    local list = {}
    for _, c in ipairs(e.crafters or {}) do list[#list + 1] = c end
    if #list > 2 then return ("%d crafters"):format(#list) end
    -- (online now, not when the list was built)
    table.sort(list, function(a, b)
      local oa, ob = ns.IsOnline(a.key) and true or false, ns.IsOnline(b.key) and true or false
      if oa ~= ob then return oa end
      return ns.ShortName(a.key) < ns.ShortName(b.key)
    end)
    local names = {}
    for i, c in ipairs(list) do names[i] = Plain(ns.ShortName(c.key)) end
    return table.concat(names, ", ")
  end,
  open = function(e, query) OpenPage("professions", query, e.id) end,
})

------------------------------------------------------------------------
-- Guild Bank: items in the tabs this character may see
------------------------------------------------------------------------
Search.AddSource({
  id = "bank",
  title = "Guild Bank",
  -- (ROSTER_CHANGED: our rank decides which tabs we may see. Rebuilt in
  -- combat too, so a rank change never leaves tabs we may no longer see in
  -- the results; the list is small.)
  events = { "BANK_CHANGED", "LOOT_CHANGED", "ROSTER_CHANGED" },
  inCombat = true,
  collect = function()
    local out = {}
    local B = ns.GuildBank
    if not B then return out end
    local names = {}
    for _, v in ipairs(B.Tabs()) do names[v.tab] = v.data.name end -- (B.Tabs: only tabs we may hold)
    for id, tot in pairs(B.Totals()) do
      local name, q = KnownItem(id)
      if name then
        local tabs = {}
        for tab in pairs(tot.tabs) do tabs[#tabs + 1] = tab end
        table.sort(tabs)
        out[#out + 1] = { text = name, id = id, quality = q, n = tot.n, tabs = tabs,
                          tabName = #tabs == 1 and Plain(names[tabs[1]] or ("Tab " .. tabs[1])) or nil }
      end
    end
    return out
  end,
  show = function(e, q)
    local r, g, b = QualityRGB(e.quality)
    return ItemIcon(e.id) .. Search.Highlight(e, q, r, g, b, 1)
  end,
  sub = function(e)
    return ("x%d  ·  %s"):format(e.n or 0, e.tabName or (#e.tabs .. " tabs"))
  end,
  open = function(e, query) OpenPage("guildbank", query, e.id) end,
})

------------------------------------------------------------------------
-- Loot history: each item handed out
------------------------------------------------------------------------
Search.AddSource({
  id = "loot",
  title = "Loot history",
  events = { "LOOT_CHANGED" },
  collect = function()
    local out = {}
    local L = ns.Loot
    if not L then return out end
    for _, e in ipairs(L.Entries()) do -- (deleted entries left out)
      local name, q = KnownItem(e.item)
      if name and type(e.to) == "string" then
        out[#out + 1] = { text = name, id = e.id, item = tonumber(e.item), quality = q, to = e.to, at = tonumber(e.at) }
      end
    end
    return out
  end,
  show = function(e, q)
    local r, g, b = QualityRGB(e.quality)
    return ItemIcon(e.item) .. Search.Highlight(e, q, r, g, b, 1)
  end,
  sub = function(e)
    return Plain(ns.ShortName(e.to)) .. "  ·  " .. (UI.TimeAgo(e.at):gsub(" ago$", ""))
  end,
  open = function(e, query) OpenPage("loothistory", query, e.id) end,
})

------------------------------------------------------------------------
-- The box and its results
------------------------------------------------------------------------
local box, drop, catcher
local shown = {}   -- results on show, top to bottom: { src, entry }
local sel = 1      -- the one Enter opens
local lastQuery = ""
local dueAt        -- when the search runs (0.15 s after the last key)

local function NewText(parent, size, alpha)
  local fs = T.Text(parent, size, alpha)
  fs:SetJustifyH("LEFT")
  fs:SetWordWrap(false)
  return fs
end

-- pooled rows: group headings and results
local heads, items = {}, {}
Search._shown, Search._heads, Search._items = shown, heads, items -- (for the tests)
local function Head(i)
  local h = heads[i]
  if h then return h end
  h = CreateFrame("Frame", nil, drop)
  h:SetHeight(HEAD_H)
  h.text = NewText(h, 11, T.section)
  h.text:SetPoint("BOTTOMLEFT", 10, 4)
  h.count = T.Text(h, 11, T.section)
  h.count:SetPoint("BOTTOMRIGHT", -10, 4)
  heads[i] = h
  return h
end

local function Item(i)
  local b = items[i]
  if b then return b end
  b = CreateFrame("Button", nil, drop)
  b:SetHeight(ITEM_H)
  b.sel = b:CreateTexture(nil, "BACKGROUND")
  b.sel:SetAllPoints()
  b.sel:Hide()
  local hl = b:CreateTexture(nil, "HIGHLIGHT")
  hl:SetAllPoints()
  hl:SetColorTexture(1, 1, 1, 0.05)
  b.sub = T.Text(b, 11, T.dim)
  b.sub:SetPoint("RIGHT", -10, 0)
  b.sub:SetJustifyH("RIGHT")
  b.sub:SetWordWrap(false)
  b.text = NewText(b, 12, 1)
  b.text:SetPoint("LEFT", 10, 0)
  b.text:SetPoint("RIGHT", b.sub, "LEFT", -8, 0)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:SetScript("OnClick", function(self, button)
    if not self.index then return end
    if button == "RightButton" then Search.MenuResult(self.index) else Search.OpenResult(self.index) end
  end)
  b:SetScript("OnEnter", function(self) if self.index then sel = self.index; Search.PaintSelection() end end)
  -- (pressed here but let go somewhere else: no click, so back to typing,
  -- once the click (if any) has had its turn)
  b:SetScript("OnMouseUp", function() C_Timer.After(0, Search.Refocus) end)
  items[i] = b
  return b
end

function Search.PaintSelection()
  local r, g, b = T.Accent()
  for i, it in ipairs(items) do
    it.sel:SetColorTexture(r, g, b, 0.12)
    it.sel:SetShown(it:IsShown() and it.index == sel)
  end
end

function Search.Close()
  if drop then drop:Hide() end
  if catcher then catcher:Hide() end
end

function Search.IsOpen() return drop and drop:IsShown() or false end

-- the list is still showing but the box lost the keyboard (a press on the
-- list that didn't open anything): give the keyboard back to the box
function Search.Refocus()
  if box and Search.IsOpen() and not box:HasFocus() then box:SetFocus() end
end

-- show these results (from Search.Query) under the box
local function ShowResults(groups, q)
  if not drop then return end
  for _, h in ipairs(heads) do h:Hide() end
  for _, it in ipairs(items) do it:Hide(); it.index = nil end
  for i = #shown, 1, -1 do shown[i] = nil end
  local y, hi, ii = -4, 0, 0
  local function Place(f, h)
    f:ClearAllPoints()
    f:SetPoint("TOPLEFT", 1, y)
    f:SetPoint("TOPRIGHT", -1, y)
    f:Show()
    y = y - h
  end
  for _, grp in ipairs(groups) do
    hi = hi + 1
    local h = Head(hi)
    h.text:SetText(grp.src.title:upper())
    h.count:SetText(tostring(grp.total))
    Place(h, HEAD_H)
    for _, e in ipairs(grp.items) do
      ii = ii + 1
      local b = Item(ii)
      local okT, text = pcall(grp.src.show, e, q)
      local okS, sub = pcall(grp.src.sub, e)
      -- (the plain name if show() failed, its "|" kept as text)
      b.text:SetText(okT and text or (tostring(e.text or ""):gsub("|", "||")))
      b.sub:SetText(okS and sub or "")
      shown[ii] = { src = grp.src, entry = e }
      b.index = ii
      Place(b, ITEM_H)
    end
  end
  if #groups == 0 then
    hi = hi + 1
    local h = Head(hi)
    h.text:SetText("NOTHING FOUND")
    h.count:SetText("")
    Place(h, HEAD_H)
  end
  -- footer: how to use it
  y = y - 4
  drop.line:ClearAllPoints()
  drop.line:SetPoint("TOPLEFT", 1, y)
  drop.line:SetPoint("TOPRIGHT", -1, y)
  y = y - 6
  drop.foot:ClearAllPoints()
  drop.foot:SetPoint("TOPLEFT", 10, y)
  drop.foot:SetPoint("TOPRIGHT", -10, y)
  drop.foot:SetText(#shown > 0 and "Enter opens the selected one  ·  Tab moves down" or "Try part of a name")
  y = y - 14
  drop:SetHeight(math.min(DROP_MAX_H, -y + 6))
  if sel > #shown or sel < 1 then sel = 1 end
  Search.PaintSelection()
  if catcher then catcher:Show() end
  drop:Show()
end

-- run the search for what's in the box now (force: show the results even
-- when the box isn't being typed in, e.g. /fhub find)
function Search.Run(text, force)
  dueAt = nil
  local groups, q = Search.Query(text)
  local changed = q ~= lastQuery
  lastQuery = q
  if not groups then Search.Close(); return end
  if changed then sel = 1 end
  if force or (box and box:HasFocus()) then ShowResults(groups, q) end
end

-- run it again (a list finished rebuilding) if the results are showing
function Search.Refresh()
  if Search.IsOpen() and box then Search.Run(box:GetText(), true) end
end

-- open result i (default: the selected one)
function Search.OpenResult(i)
  local s = shown[i or sel]
  if not s then return false end
  -- (what was typed, as typed: Members shows it in its own search box)
  local query = lastQuery
  if box then query = (box:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "") end
  Search.Close()
  if box then box:ClearFocus() end
  local ok, err = pcall(s.src.open, s.entry, query)
  if not ok then ns.ReportError("search open: " .. tostring(err)) end
  return true
end

-- right-click on result i: its menu (players: the member menu), if it has one
function Search.MenuResult(i)
  local s = shown[i]
  if not (s and s.src.menu) then return false end
  Search.Close()
  if box then box:ClearFocus() end
  local ok, err = pcall(s.src.menu, s.entry)
  if not ok then ns.ReportError("search menu: " .. tostring(err)) end
  return true
end

local function Due()
  if not dueAt or GetTime() + 0.001 < dueAt then return end -- (a later key moved it)
  if box then Search.Run(box:GetText()) end
end

-- the search box (T.SearchBox) with its results list; the window places it
function Search.CreateBox(parent, width)
  box = T.SearchBox(parent, width, "Search players, items, recipes, bank...", function()
    dueAt = GetTime() + Search.DELAY
    C_Timer.After(Search.DELAY, Due)
  end)
  Search.box = box

  -- "Enter" at the right while there's something to open (the text stops short of it)
  box:SetTextInsets(22, 40, 0, 0)
  local key = T.Text(box, 11, 0.28)
  key:SetPoint("RIGHT", -6, 0)
  key:SetText("Enter")
  key:Hide()
  box.keyHint = key

  drop = CreateFrame("Frame", nil, UIParent)
  drop:SetFrameStrata("FULLSCREEN_DIALOG")
  drop:SetClampedToScreen(true)
  drop:EnableMouse(true)
  drop:SetWidth(DROP_W)
  drop:SetPoint("TOP", box, "BOTTOM", 0, -3)
  T.Fill(drop, { 0.055, 0.047, 0.038, 0.98 })
  T.Border(drop, 0.14)
  drop.line = drop:CreateTexture(nil, "ARTWORK")
  drop.line:SetColorTexture(1, 1, 1, T.border)
  drop.line:SetHeight(1)
  drop.foot = NewText(drop, 11, 0.35)
  drop:Hide()
  drop:SetScript("OnShow", function() key:Show() end)
  drop:SetScript("OnHide", function() key:Hide() end)
  Search.drop = drop

  -- a click anywhere else closes the list (and stops typing in the box)
  catcher = CreateFrame("Button", nil, UIParent)
  catcher:SetAllPoints(UIParent)
  catcher:SetFrameStrata("FULLSCREEN")
  catcher:RegisterForClicks("AnyUp")
  catcher:SetScript("OnClick", function()
    if UI.IsMouseOver(box) then return end -- (a click on the box itself keeps typing)
    Search.Close()
    box:ClearFocus()
  end)
  catcher:Hide()
  Search._catcher = catcher

  box:SetScript("OnEnterPressed", function(self)
    if dueAt then Search.Run(self:GetText(), true) end -- (Enter before the search ran)
    -- (nothing to open: give the keyboard back, as every other box does on
    -- Enter, so movement keys don't keep typing here)
    if not Search.OpenResult() then
      Search.Close()
      self:ClearFocus()
    end
  end)
  box:SetScript("OnEscapePressed", function(self)
    self:SetText("")
    dueAt = nil -- (no search for the emptied box)
    Search.Close()
    self:ClearFocus()
  end)
  box:SetScript("OnTabPressed", function()
    if not Search.IsOpen() or #shown == 0 then return end
    if IsShiftKeyDown and IsShiftKeyDown() then sel = sel - 1 else sel = sel + 1 end
    if sel > #shown then sel = 1 elseif sel < 1 then sel = #shown end
    Search.PaintSelection()
  end)
  -- the box lost the keyboard some other way (a loading screen, another
  -- box): close the list and its click-catcher so no click is eaten later.
  -- Pressing the mouse on a result also takes the keyboard from the box
  -- (the game does that on the press, before the click), so the list stays
  -- open while the mouse is over it: the click then opens the result.
  box:HookScript("OnEditFocusLost", function()
    if drop and drop:IsShown() and UI.IsMouseOver(drop) then return end
    Search.Close()
  end)
  -- (a click on the list's headings or gaps: back to typing in the box)
  drop:SetScript("OnMouseUp", function() Search.Refocus() end)
  -- back in the box with something typed: show its results again
  box:HookScript("OnEditFocusGained", function(self)
    if CharCount(Normalise(self:GetText())) >= Search.MIN_CHARS then Search.Run(self:GetText(), true) end
  end)
  return box
end

------------------------------------------------------------------------
-- /fhub find <text>: the search box with that typed in (in the old window,
-- straight to the best match)
------------------------------------------------------------------------
ns.SlashHandlers.find = function(rest)
  local q = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if CharCount(q) < Search.MIN_CHARS then
    ns.Print("Type at least 2 letters to search, for example: /fhub find kesh")
    return
  end
  if UI.ChooseWindow() then
    if not (FableHubFrame and FableHubFrame:IsShown()) then ns.ToggleUI() end
    if not box then return end
    box:SetText(q)
    box:SetFocus()
    Search.Run(q, true)
    return
  end
  local groups = Search.Query(q, true)
  local top = groups and groups[1]
  if top and top.items[1] then
    local ok, err = pcall(top.src.open, top.items[1], q)
    if not ok then ns.ReportError("search open: " .. tostring(err)) end
  else
    ns.Print(("Nothing found for \"%s\"."):format((q:gsub("|", "||"))))
  end
end
