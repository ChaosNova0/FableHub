-- Inspect: the character panel on the side of the new window
-- (FableHubInspectFrame). It shows one guild member's gear, enchants,
-- talents, professions, loot and alts, from what their own FableHub shares
-- (Features/Sheet.lua) and what this computer already holds. New window only.
--
-- Opened from the member menu's Inspect and Show alts (UI/MemberMenu.lua), a
-- player in the search box, or by clicking another member on the Members page
-- while it's open (it swaps to them; their row keeps the accent bar).
--   ns.Inspect.Open(key, tab)   tab: "overview" (the first time), "gear",
--                               "talents", "loot" or "alts"; nil keeps the last
--   ns.Inspect.Close(), .IsOpen(), .Key()
-- ns.Fire("INSPECT_CHANGED", key) when it opens or swaps, (nil) when it closes.
--
-- Layout (300 wide, as tall as the window):
--   header, 76 high: class icon, the name in class colour, "Level 60 Troll
--     Shaman  ·  Officer", "Online  ·  zone" or "Last seen 3h ago  ·  zone"
--   tabs, 28 high: Overview, Gear, Talents, Loot, Alts
--   the tab's contents (scrolls with the mouse wheel)
--   footer, 38 high: Whisper and Invite (the member menu's rules), and
--     "Updated 12m ago" when their own FableHub sent it, or "Passed on 12m
--     ago" when a guildmate did (the tooltip says which)
-- It sits outside the window's right edge, or its left edge when the right
-- one has no room on screen (checked again when the window is moved or
-- resized). It's a child of the window, so it moves with it and closes with it.
--
-- Escape closes the panel first, then the window: while the panel shows, its
-- name takes the window's place in UISpecialFrames (the game closes every
-- frame on that list at once, so both can't be on it), and the window's comes
-- back when the panel closes.
--
-- Tabs
--   Overview  average item level, missing enchants and alts; points per
--             talent tree; professions with skill and cooldowns (ns.Cooldowns).
--   Gear      laid out like the character window: left column slots
--             1,2,3,15,5,4,19,9, right 10,6,7,8,11,12,13,14, bottom 16,17,18.
--             Each slot shows the item's icon with a border in its quality
--             colour, and a red corner when it's missing an enchant (the same
--             rule as the count the owner sends, Sheet.MissingSlots). Hovering
--             shows the game's tooltip for an item link built here from the
--             numbers in the sheet (Sheet.ItemString), never text from a
--             message. Icons come from GetItemInfoInstant (which never asks
--             the server); the quality colour needs the item loaded, and the
--             game is asked to load each item at most once a session. Items
--             it hasn't loaded yet are drawn again when GET_ITEM_INFO_RECEIVED
--             says they've arrived; one it says doesn't exist (success =
--             false, e.g. a made-up id in a sheet or loot entry) is never
--             asked for again this session, so it can't keep the panel
--             redrawing. In the middle: the class icon (no 3D model), the
--             average item level and the slots missing an enchant ("All
--             enchanted" when none are). On a copy passed on by a guildmate
--             the missing-enchant warnings are dimmer.
--   Talents   a button per tree (its name and points; the one with the most
--             points to start with), the tree itself (UI/TalentView.lua: zoom
--             with the wheel or - and +, drag to move, Reset or double-click
--             to fit), and Pop out: FableHubTalentsFrame, a 700x470 window of
--             its own with every tree side by side, moved by its title bar.
--             Escape closes it on its own first (its own key handler, as
--             T.CheckMenu: it isn't in UISpecialFrames, so the panel and the
--             window stay open; in combat the game doesn't let it keep the
--             key, so Escape there closes the panel too, and a pop-out opened
--             in combat only listens for Escape once combat ends). It keeps
--             the character it was opened for; its title says "(passed on by
--             a guildmate)" when that sheet came second-hand.
--             Our own character is drawn from the game (Features/Talents.lua),
--             exact; anyone else from Data/Talents.lua and their sheet's rank
--             digits (TalentView.FromData), and only when the sheet's class
--             is the one the game's guild roster gives them (or the roster
--             doesn't say, and the sheet came from them, not passed on), so a
--             made-up sheet can't draw another class's tree. When it can't be
--             drawn (that, a class the data doesn't have, data that doesn't
--             match the game, or digits that don't fit it), or only a summary
--             has arrived, it shows the points per tree instead.
--             Redraws while it shows (the roster, their sheet, our talents:
--             CHARACTER_POINTS_CHANGED, or Talents.lua's TALENTS_CHANGED)
--             leave the tree in place, so they never cancel a drag or a
--             double-click; one that comes during a drag waits for it to end.
--   Loot      loot they received (newest first, at most 30) and their spots
--             on That's My BIS prio lists and wishlists
--   Alts      their linked characters (ns.Alts.GroupOf); clicking one swaps
--             the panel to it, right-clicking opens the member menu
--
-- Their sheet: our own character is read live (Sheet.Mine). For anyone else
-- we ask for it (Sheet.Ask) when the panel opens on them and the copy we hold
-- is missing, only a summary, passed on by a guildmate, or last heard from
-- them over a day ago (the sheet's `at`, when we received it, not the owner's
-- version date: a sheet that hasn't changed in weeks isn't asked for on every
-- open); the panel is drawn again when it arrives (SHEET_CHANGED) or the ask
-- runs out. It listens for loot changes only while its Loot tab is showing.
-- Until then: "Asking for their details...", and when nothing comes, "They
-- don't use FableHub (0.36 or newer) yet." A sheet they withdrew shows "They
-- don't share gear and talents."
-- Their class comes from the game's guild roster first, then their record,
-- and their sheet only when neither says (a passed-on sheet can't change it).
--
-- Nothing here is a protected frame: it opens, swaps and closes in combat.

local _, ns = ...
local T, UI = ns.Theme, ns.UI
local I = {}
ns.Inspect = I

local NAME = "FableHubInspectFrame"
local WIDTH = 300
local HEAD_H, TABS_H, FOOT_H = 76, 28, 38
local PAD_L, PAD_R = 14, 10
local BODY_W = WIDTH - PAD_L - PAD_R
local ROW_H, HEAD_ROW = 20, 20
local TREE_TAB_H, VIEW_H, TOOLS_H = 20, 300, 22
local TALENTS_H = TREE_TAB_H + 6 + VIEW_H + 6 + TOOLS_H
local POP_W, POP_H, POP_HEAD = 700, 470, 34
local STALE = 86400       -- a sheet received longer ago than this is asked for again
local MAX_LOOT, MAX_PRIO = 30, 30

local TABS = {
  { id = "overview", title = "Overview" },
  { id = "gear", title = "Gear" },
  { id = "talents", title = "Talents" },
  { id = "loot", title = "Loot" },
  { id = "alts", title = "Alts" },
}
local TAB_IDS = {}
for _, t in ipairs(TABS) do TAB_IDS[t.id] = true end

I.MSG = {
  none = "They don't use FableHub (0.36 or newer) yet.",
  off = "They don't share gear and talents.",
  asking = "Asking for their details...",
  summary = "Only a summary of their gear has reached you so far.",
  noTree = "Their talent tree can't be drawn here yet, so these are the points in each tree.",
}

-- the character window's layout
local DOLL_LEFT = { 1, 2, 3, 15, 5, 4, 19, 9 }
local DOLL_RIGHT = { 10, 6, 7, 8, 11, 12, 13, 14 }
local DOLL_BOTTOM = { 16, 17, 18 }
local SLOT_SIZE, SLOT_GAP, BOTTOM_GAP = 36, 4, 6
local COL_H = #DOLL_LEFT * SLOT_SIZE + (#DOLL_LEFT - 1) * SLOT_GAP   -- 316
local DOLL_H = COL_H + 8 + SLOT_SIZE
local SLOT_NAMES = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest", [6] = "Waist",
  [7] = "Legs", [8] = "Feet", [9] = "Wrist", [10] = "Hands", [11] = "Ring", [12] = "Ring", [13] = "Trinket",
  [14] = "Trinket", [15] = "Back", [16] = "Main hand", [17] = "Off hand", [18] = "Ranged", [19] = "Tabard" }
local SLOT_SHORT = { [16] = "Main", [17] = "Off" }

-- item quality colours when the game can't say (the classic ones)
local QUALITY = { [0] = { 0.62, 0.62, 0.62 }, [1] = { 1, 1, 1 }, [2] = { 0.12, 1, 0 }, [3] = { 0, 0.44, 0.87 },
                  [4] = { 0.64, 0.21, 0.93 }, [5] = { 1, 0.5, 0 } }
local GREEN, RED = { 0.4, 0.85, 0.5 }, { 1, 0.47, 0.39 }
local RED_DIM = { 0.72, 0.5, 0.46 }   -- the same warning on a copy a guildmate passed on

local panel
local cur = { key = nil, tab = "overview" }
local pending = {}   -- [itemId] = true: items on show the game is still loading
local requested = {} -- [itemId] = true: the game was asked to load it (once a session)
local failed = {}    -- [itemId] = true: the game said it doesn't exist (never asked again)
I._failed = failed -- (for the tests)

-- an item's details if the game has them, asking it to load them only the
-- first time (nil while loading, or for an item that doesn't exist)
local function ItemInfoOnce(id)
  local L = ns.Loot
  if not (L and id) then return nil end
  local info = L.ItemInfo(id, requested[id] or failed[id])
  requested[id] = true
  if not info and not failed[id] then pending[id] = true end
  return info
end

local function SafeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e = pcall(fn, ...)
  if ok then return a, b, c, d, e end
  return nil
end

local function QualityColor(q)
  if C_Item and C_Item.GetItemQualityColor then
    local r, g, b = SafeCall(C_Item.GetItemQualityColor, q)
    if r then return r, g, b end
  end
  local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
  if c and c.r then return c.r, c.g, c.b end
  c = QUALITY[q] or QUALITY[1]
  return c[1], c[2], c[3]
end

local function ClassName(classFile)
  if type(classFile) ~= "string" or classFile == "" then return nil end
  return classFile:sub(1, 1) .. classFile:sub(2):lower()
end

-- a race's file name as players say it ("NightElf" -> "Night Elf", "Scourge" -> "Undead")
local function RaceName(race)
  if type(race) ~= "string" or race == "" or race == "Unknown" then return nil end
  if race == "Scourge" then return "Undead" end
  return (race:gsub("(%l)(%u)", "%1 %2"))
end

------------------------------------------------------------------------
-- Escape: the panel takes the window's place in UISpecialFrames while it shows
------------------------------------------------------------------------
local function SwapEscape(showing)
  local list = UISpecialFrames
  if type(list) ~= "table" then return end
  local from, to = "FableHubFrame", NAME
  if not showing then from, to = NAME, "FableHubFrame" end
  local hasTo = false
  for i = 1, #list do if list[i] == to then hasTo = true end end
  -- (values are changed in place, never added or removed: the game may be
  -- going through the list right now, closing frames)
  for i = 1, #list do
    if list[i] == from then
      if not hasTo then list[i] = to end
      return
    end
  end
  if showing and not hasTo then list[#list + 1] = NAME end
end

------------------------------------------------------------------------
-- Building
------------------------------------------------------------------------
local ui = {}
I._ui = ui -- (for the tests)
local heads, rows, notes = {}, {}, {}
ui.heads, ui.rows, ui.notes = heads, rows, notes

local function Hairline(parent, point)
  local t = parent:CreateTexture(nil, "ARTWORK")
  t:SetColorTexture(1, 1, 1, T.border)
  t:SetHeight(1)
  t:SetPoint(point .. "LEFT")
  t:SetPoint(point .. "RIGHT")
  return t
end

local function Tooltip(owner, fill)
  GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
  fill(GameTooltip)
  GameTooltip:Show()
end

local Render, SafeRender, QueueRender -- (below)

local function PaintTabs()
  local r, g, b = T.Accent()
  for _, t in ipairs(TABS) do
    local btn = ui.tabs[t.id]
    local sel = cur.tab == t.id
    btn.text:SetTextColor(1, 1, 1, sel and 1 or T.dim)
    btn.bar:SetColorTexture(r, g, b, 1)
    btn.bar:SetShown(sel)
  end
end

function I.SetTab(id)
  if not TAB_IDS[id] then return end
  cur.tab = id
  if ui.scroll then ui.scroll:SetVerticalScroll(0) end
  PaintTabs()
  SafeRender()
end

-- the footer's two buttons: T.Button with a dimmed look when they can't be used
local function FootButton(parent, text, width)
  local b = T.Button(parent, text, width, 22)
  b.enabled = true
  function b:SetUsable(v, why)
    self.enabled, self.why = v and true or false, why
    self:SetAlpha(v and 1 or 0.4)
  end
  -- (why it can't be used, on hover)
  b:HookScript("OnEnter", function(self)
    if not self.enabled and self.why then Tooltip(self, function(tt) tt:AddLine(self.why, 1, 1, 1, true) end) end
  end)
  b:HookScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

local function Build(main)
  panel = CreateFrame("Frame", NAME, main)
  panel.main = main
  ui.panel = panel
  panel:SetWidth(WIDTH)
  panel:EnableMouse(true)
  panel:Hide()
  panel.bgTex = T.Fill(panel, T.bg)
  T.Border(panel, 0.08)

  -- header
  local head = CreateFrame("Frame", nil, panel)
  head:SetPoint("TOPLEFT")
  head:SetPoint("TOPRIGHT")
  head:SetHeight(HEAD_H)
  Hairline(head, "BOTTOM")
  local portrait = CreateFrame("Frame", nil, head)
  portrait:SetSize(40, 40)
  portrait:SetPoint("TOPLEFT", PAD_L, -12)
  T.Fill(portrait, T.input)
  T.Border(portrait, 0.15)
  ui.icon = T.Text(portrait, 12)
  ui.icon:SetPoint("CENTER")
  ui.name = T.Text(head, 17, 1)
  ui.name:SetPoint("TOPLEFT", portrait, "TOPRIGHT", 10, 1)
  ui.name:SetPoint("RIGHT", head, "RIGHT", -34, 0)
  ui.name:SetJustifyH("LEFT")
  ui.name:SetWordWrap(false)
  ui.line1 = T.Text(head, 12, T.dim)
  ui.line1:SetPoint("TOPLEFT", ui.name, "BOTTOMLEFT", 0, -3)
  ui.line1:SetPoint("RIGHT", head, "RIGHT", -12, 0)
  ui.line1:SetJustifyH("LEFT")
  ui.line1:SetWordWrap(false)
  ui.line2 = T.Text(head, 11, 1)
  ui.line2:SetPoint("TOPLEFT", ui.line1, "BOTTOMLEFT", 0, -3)
  ui.line2:SetPoint("RIGHT", head, "RIGHT", -12, 0)
  ui.line2:SetJustifyH("LEFT")
  ui.line2:SetWordWrap(false)
  ui.close = T.CloseButton(head, function() I.Close() end)
  ui.close:SetPoint("TOPRIGHT", -8, -8)

  -- tabs
  local tabBar = CreateFrame("Frame", nil, panel)
  tabBar:SetPoint("TOPLEFT", 0, -HEAD_H)
  tabBar:SetPoint("TOPRIGHT", 0, -HEAD_H)
  tabBar:SetHeight(TABS_H)
  Hairline(tabBar, "BOTTOM")
  ui.tabs = {}
  local x = 8
  for _, t in ipairs(TABS) do
    local b = CreateFrame("Button", nil, tabBar)
    b.text = T.Text(b, 12, T.dim)
    b.text:SetPoint("CENTER")
    b.text:SetText(t.title)
    local w = math.min(64, math.max(24, b.text:GetStringWidth() or 40)) + 20
    b:SetSize(w, TABS_H)
    b:SetPoint("LEFT", tabBar, "LEFT", x, 0)
    x = x + w
    b.bar = b:CreateTexture(nil, "OVERLAY")
    b.bar:SetHeight(2)
    b.bar:SetPoint("BOTTOMLEFT", 6, 0)
    b.bar:SetPoint("BOTTOMRIGHT", -6, 0)
    local id = t.id
    b:SetScript("OnClick", function() I.SetTab(id) end)
    b:SetScript("OnEnter", function(self) if cur.tab ~= id then self.text:SetTextColor(1, 1, 1, 0.85) end end)
    b:SetScript("OnLeave", function() PaintTabs() end)
    ui.tabs[id] = b
  end

  -- footer
  local foot = CreateFrame("Frame", nil, panel)
  foot:SetPoint("BOTTOMLEFT")
  foot:SetPoint("BOTTOMRIGHT")
  foot:SetHeight(FOOT_H)
  Hairline(foot, "TOP")
  ui.whisper = FootButton(foot, "Whisper", 72)
  ui.whisper:SetPoint("LEFT", PAD_L, 0)
  ui.whisper:SetScript("OnClick", function(self) if self.enabled and cur.key then UI.Whisper(cur.key) end end)
  ui.invite = FootButton(foot, "Invite", 62)
  ui.invite:SetPoint("LEFT", ui.whisper, "RIGHT", 6, 0)
  ui.invite:SetScript("OnClick", function(self) if self.enabled and cur.key then UI.Invite(cur.key) end end)
  ui.fresh = T.Text(foot, 11, 0.35)
  ui.fresh:SetPoint("RIGHT", -PAD_L, 0)
  ui.fresh:SetJustifyH("RIGHT")
  local freshHit = CreateFrame("Frame", nil, foot)
  freshHit:SetPoint("TOPLEFT", ui.fresh, "TOPLEFT", -4, 4)
  freshHit:SetPoint("BOTTOMRIGHT", ui.fresh, "BOTTOMRIGHT", 4, -4)
  freshHit:EnableMouse(true)
  freshHit:SetScript("OnEnter", function(self)
    if ui.freshTip then Tooltip(self, function(tt) tt:AddLine(ui.freshTip, 1, 1, 1, true) end) end
  end)
  freshHit:SetScript("OnLeave", function() GameTooltip:Hide() end)
  ui.freshHit = freshHit

  -- the tab's contents, scrolling
  local scroll = CreateFrame("ScrollFrame", nil, panel)
  scroll:SetPoint("TOPLEFT", 0, -(HEAD_H + TABS_H))
  scroll:SetPoint("BOTTOMRIGHT", 0, FOOT_H)
  if scroll.SetClipsChildren then scroll:SetClipsChildren(true) end
  local content = CreateFrame("Frame", nil, scroll)
  content:SetSize(WIDTH, 10)
  scroll:SetScrollChild(content)
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(self, delta)
    local max = math.max(0, (content:GetHeight() or 0) - (self:GetHeight() or 0))
    self:SetVerticalScroll(math.max(0, math.min(max, (self:GetVerticalScroll() or 0) - delta * 40)))
  end)
  ui.scroll, ui.content = scroll, content

  panel:SetScript("OnShow", function() SwapEscape(true) end)
  panel:SetScript("OnHide", function()
    SwapEscape(false)
    GameTooltip:Hide()
    cur.key = nil
    ns.Fire("INSPECT_CHANGED", nil)
  end)
end

------------------------------------------------------------------------
-- Pooled pieces of a tab, placed top to bottom (y: where the next one goes)
------------------------------------------------------------------------
local y = 0
local nHead, nRow, nNote = 0, 0, 0

local function Place(f, h)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", ui.content, "TOPLEFT", PAD_L, y)
  f:SetPoint("TOPRIGHT", ui.content, "TOPRIGHT", -PAD_R, y)
  f:SetHeight(h)
  f:Show()
  y = y - h
end

local function Head(text, right)
  nHead = nHead + 1
  local h = heads[nHead]
  if not h then
    h = CreateFrame("Frame", nil, ui.content)
    h.left = T.Text(h, 11, T.section)
    h.left:SetPoint("TOPLEFT", 0, -2)
    h.right = T.Text(h, 11, T.dim)
    h.right:SetPoint("TOPRIGHT", 0, -2)
    heads[nHead] = h
  end
  h.left:SetText(text)
  h.right:SetText(right or "")
  Place(h, HEAD_ROW)
  return h
end

-- a line with text on the left and dimmed text on the right.
-- o.onClick(button), o.tooltip(tt): what clicking and hovering do
local function Row(left, right, o)
  nRow = nRow + 1
  local r = rows[nRow]
  if not r then
    r = CreateFrame("Button", nil, ui.content)
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local hl = r:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.04)
    r.hl = hl
    r.right = T.Text(r, 12, T.dim)
    r.right:SetPoint("RIGHT", 0, 0)
    r.right:SetJustifyH("RIGHT")
    r.right:SetWordWrap(false)
    r.left = T.Text(r, 12)
    r.left:SetPoint("LEFT", 0, 0)
    r.left:SetPoint("RIGHT", r.right, "LEFT", -6, 0)
    r.left:SetJustifyH("LEFT")
    r.left:SetWordWrap(false)
    r:SetScript("OnClick", function(self, button) if self.o and self.o.onClick then self.o.onClick(button) end end)
    r:SetScript("OnEnter", function(self) if self.o and self.o.tooltip then Tooltip(self, self.o.tooltip) end end)
    r:SetScript("OnLeave", function() GameTooltip:Hide() end)
    rows[nRow] = r
  end
  r.o = o
  r.key = o and o.key
  r.left:SetText(left or "")
  r.right:SetText(right or "")
  r.hl:SetAlpha((o and (o.onClick or o.tooltip)) and 1 or 0)
  Place(r, ROW_H)
  return r
end

-- a wrapping line of text (empty states and notes)
local function Note(text, alpha, center)
  nNote = nNote + 1
  local n = notes[nNote]
  if not n then
    n = CreateFrame("Frame", nil, ui.content)
    n.text = T.Text(n, 12, 0.6)
    n.text:SetPoint("TOPLEFT")
    n.text:SetWidth(BODY_W)
    n.text:SetJustifyH("LEFT")
    notes[nNote] = n
  end
  n.text:SetJustifyH(center and "CENTER" or "LEFT")
  n.text:SetTextColor(1, 1, 1, alpha or 0.6)
  n.text:SetText(text)
  local h = math.ceil((n.text:GetStringHeight() or 14) + 4)
  Place(n, h)
  return n
end

local function Gap(h) y = y - (h or 12) end

local function HideAll()
  for _, f in ipairs(heads) do f:Hide() end
  for _, f in ipairs(rows) do f:Hide(); f.o = nil; f.key = nil end
  for _, f in ipairs(notes) do f:Hide() end
  if ui.stats then for _, s in ipairs(ui.stats) do s:Hide() end end
  if ui.doll then ui.doll:Hide() end
  -- (not the talent tree: Render hides it afterwards unless it's still on
  -- show, so a redraw doesn't hide and show it, which would end a drag)
  nHead, nRow, nNote = 0, 0, 0
end

------------------------------------------------------------------------
-- What's known about the character on show
------------------------------------------------------------------------
local function Context(key)
  local S = ns.Sheet
  local mine = key == ns.MyKey()
  local r = ns.roster[key]
  local rec = ns.MemberRecord(key) or (mine and ns.MyRecord and ns.MyRecord()) or nil
  local s = S and S.Get(key) or nil
  -- (our own is read live, shared or not: the footer says which)
  if mine and S then s = S.Mine(); if s then s.off = nil end end
  local ctx = { key = key, mine = mine, r = r, rec = rec, sheet = s,
                asking = (not mine) and S and S.Asking and S.Asking(key) or false }
  -- (the game's roster first: a sheet, maybe passed on, can't change it)
  ctx.class = (r and r.class) or (rec and rec.class) or (s and s.class)
  ctx.level = (r and r.level) or (rec and rec.level) or (s and s.lvl)
  return ctx
end

-- the message to show instead of the sheet, or nil (needFull: gear and
-- talents are needed, not just the summary)
local function EmptyState(ctx, needFull)
  local s = ctx.sheet
  if ctx.mine then return (not s) and "Your character can't be read right now." or nil end
  if s and s.off then return I.MSG.off end
  if s and (s.full or not needFull) then return nil end
  if ctx.asking then return I.MSG.asking end
  if s then return I.MSG.summary end
  return I.MSG.none
end
I._EmptyState = EmptyState

-- talent tree names for a class (our own from the game, others from Data/Talents.lua)
local function TreeNames(ctx, n)
  local out = {}
  local own = ctx.mine and ns.TreePoints and ns.TreePoints() or nil
  local data = ns.TalentData and ctx.class and ns.TalentData[ctx.class]
  for i = 1, n do
    out[i] = (own and own[i] and own[i].name) or (data and data[i] and data[i].name) or ("Tree " .. i)
  end
  return out
end

local function Points(s)
  local out = {}
  if s and not s.off and type(s.pts) == "string" and s.pts ~= "" then
    for p in s.pts:gmatch("[^/]+") do out[#out + 1] = tonumber(p) or 0 end
  end
  return out
end

local function AltsOf(key)
  local A = ns.Alts
  if not A then return {} end
  local out = {}
  local me = ns.MyKey()
  for _, k in ipairs(A.GroupOf(key)) do
    if k ~= key and (ns.roster[k] or k == me) then out[#out + 1] = k end
  end
  local main = A.MainOf(key)
  table.sort(out, function(a, b)
    if (a == main) ~= (b == main) then return a == main end
    local la, lb = A.Level(a) or 0, A.Level(b) or 0
    if la ~= lb then return la > lb end
    return a < b
  end)
  return out
end

------------------------------------------------------------------------
-- Header and footer
------------------------------------------------------------------------
local function RenderHeader(ctx)
  local key, r, s = ctx.key, ctx.r, ctx.sheet
  ui.icon:SetText(ns.Icons.Class(ctx.class, 36))
  ui.name:SetText(UI.Colorize(ns.ShortName(key), ns.ClassColor(ctx.class)))
  local parts = {}
  if ctx.level then parts[#parts + 1] = "Level " .. tostring(ctx.level) end
  local race = RaceName(s and s.race)
  if race then parts[#parts + 1] = race end
  local cls = ClassName(ctx.class)
  if cls then parts[#parts + 1] = cls end
  local line1 = table.concat(parts, " ")
  if r and r.rank and r.rank ~= "" then line1 = line1 .. (line1 ~= "" and "  ·  " or "") .. r.rank end
  ui.line1:SetText(line1)
  local zone = r and r.zone or ""
  local where = zone ~= "" and ("  ·  " .. zone) or ""
  if ns.IsOnline(key) then
    ui.line2:SetText("|cff40d66eOnline|r" .. UI.Dim(where))
  elseif r then
    local seen = r.lastSeen and r.lastSeen > 0 and ("Last seen " .. UI.TimeAgo(r.lastSeen)) or "Offline"
    ui.line2:SetText(UI.Dim(seen .. where))
  else
    ui.line2:SetText(UI.Dim("Not in the guild roster"))
  end
end

local function RenderFooter(ctx)
  local key, s = ctx.key, ctx.sheet
  local noWhisper = (key == ns.MyKey() and "That's you.") or ((not ns.IsOnline(key)) and "They're offline.") or nil
  ui.whisper:SetUsable(noWhisper == nil, noWhisper)
  local canInvite, why = UI.CanInvite(key)
  ui.invite:SetShown(canInvite ~= nil)
  ui.invite:SetUsable(canInvite and true or false, why)
  if ctx.mine then
    local sharing = ns.Sheet and ns.Sheet.Sharing()
    ui.fresh:SetText(sharing and ((s and s.ts and s.ts > 0) and ("Shared " .. UI.TimeAgo(s.ts)) or "Shared")
      or "Not shared")
    ui.freshTip = "Your own character, as it is right now. Settings > Privacy turns sharing with the guild on or off."
  elseif s and s.ts and s.ts > 0 then
    ui.fresh:SetText((s.relayed and "Passed on " or "Updated ") .. UI.TimeAgo(s.ts))
    ui.freshTip = s.relayed and "Passed on by a guildmate" or "Sent by their own FableHub"
  else
    ui.fresh:SetText("")
    ui.freshTip = nil
  end
end

------------------------------------------------------------------------
-- Tabs
------------------------------------------------------------------------
local function StatBoxes(values)
  if not ui.stats then
    ui.stats = {}
    for i = 1, 3 do
      local b = CreateFrame("Frame", nil, ui.content)
      T.Fill(b, { 0, 0, 0, 0.18 })
      T.Border(b, T.border)
      b.big = T.Text(b, 17, 1)
      b.big:SetPoint("TOPLEFT", 8, -5)
      b.small = T.Text(b, 11, T.dim)
      b.small:SetPoint("BOTTOMLEFT", 8, 5)
      ui.stats[i] = b
    end
  end
  local w = math.floor((BODY_W - 16) / 3)
  for i, b in ipairs(ui.stats) do
    local v = values[i]
    b:ClearAllPoints()
    b:SetPoint("TOPLEFT", ui.content, "TOPLEFT", PAD_L + (i - 1) * (w + 8), y)
    b:SetSize(w, 42)
    b.big:SetText(v.big)
    local warn = v.warn and (v.dim and RED_DIM or RED)
    if warn then b.big:SetTextColor(warn[1], warn[2], warn[3], 1) else b.big:SetTextColor(1, 1, 1, 1) end
    b.small:SetText(v.small)
    b:Show()
  end
  y = y - 42 - 10
end

local function Overview(ctx)
  local msg = EmptyState(ctx, false)
  if msg then Note(msg, 0.6); Gap(8) end
  local s = (not msg) and ctx.sheet or nil
  local alts = AltsOf(ctx.key)
  local miss = s and not s.off and s.miss
  StatBoxes({
    { big = (s and s.ilvl) and ("%.1f"):format(s.ilvl) or "-", small = "Avg item level" },
    { big = miss and tostring(miss) or "-", small = "Missing enchants", warn = miss and miss > 0, dim = s and s.relayed },
    { big = tostring(#alts), small = "Alts" },
  })

  -- talents: points per tree
  local pts = Points(s)
  local names = TreeNames(ctx, math.max(#pts, 3))
  Head("TALENTS", #pts > 0 and table.concat(pts, " / ") or "")
  if #pts == 0 then
    Row(UI.Dim("Not known yet", 0.4), "")
  else
    for i, n in ipairs(pts) do
      Row(names[i], n > 0 and tostring(n) or UI.Dim(tostring(n), 0.35))
    end
  end
  Gap()

  -- professions: skill and cooldowns
  Head("PROFESSIONS")
  local rec = ctx.rec
  local primary, secondary = ns.SplitProfessions(rec)
  local CD = ns.Cooldowns
  local any = false
  for _, list in ipairs({ primary, secondary }) do
    for _, p in ipairs(list) do
      any = true
      local right = UI.Dim(tostring(p.rank or 0), T.dim)
      for _, cd in ipairs(CD and rec and CD.Of(rec) or {}) do
        if cd.skillLine == p.skillLine then
          local info = CD.Info(rec, cd.id)
          if info then right = right .. UI.Dim("  ·  ") .. CD.Text(info) end
        end
      end
      local skill = p.skillLine
      Row(ns.Icons.Prof(skill, 13) .. " " .. tostring(p.name or ""), right, CD and {
        tooltip = function(tt)
          tt:AddLine(tostring(p.name or ""), 1, 1, 1)
          tt:AddLine(("Skill %d / %d"):format(p.rank or 0, p.max or 0), 0.8, 0.8, 0.8)
          for _, cd in ipairs(ns.COOLDOWNS or {}) do
            if cd.skillLine == skill then CD.AddTooltip(tt, rec, cd) end
          end
        end,
      } or nil)
    end
  end
  if not any then
    Row(UI.Dim(rec and "None shared yet" or "Not shared yet", 0.4), "")
  end
  Gap()
end

-- the gear tab's doll: built the first time it's needed
local function SlotButton(parent, slot)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(SLOT_SIZE, SLOT_SIZE)
  b.slot = slot
  T.Fill(b, { 0, 0, 0, 0.45 })
  T.Border(b, 0.12)
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetPoint("TOPLEFT", 1, -1)
  b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
  b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  b.label = T.Text(b, 9, 0.22)
  b.label:SetPoint("CENTER")
  b.label:SetWidth(SLOT_SIZE - 2)
  b.label:SetJustifyH("CENTER")
  b.label:SetText(SLOT_SHORT[slot] or SLOT_NAMES[slot] or "")
  -- the red corner: no enchant
  b.corner = b:CreateTexture(nil, "OVERLAY")
  b.corner:SetSize(8, 8)
  b.corner:SetPoint("TOPRIGHT", -1, -1)
  b.corner:SetColorTexture(0.92, 0.27, 0.24, 1)
  b.corner:Hide()
  b:SetScript("OnEnter", function(self)
    local g = self.g
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if g then
      -- (an item link made here from the sheet's numbers)
      local link = ns.Sheet.ItemString(g)
      if GameTooltip.SetHyperlink then pcall(GameTooltip.SetHyperlink, GameTooltip, link) end
      if self.missing then
        local c = self.relayed and RED_DIM or RED
        GameTooltip:AddLine("No enchant", c[1], c[2], c[3])
      end
    else
      GameTooltip:AddLine(SLOT_NAMES[self.slot] or "", 1, 1, 1)
      GameTooltip:AddLine("Empty", 0.6, 0.6, 0.6)
    end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

local function BuildDoll()
  local doll = CreateFrame("Frame", nil, ui.content)
  local colH = COL_H
  doll:SetSize(BODY_W, DOLL_H)
  doll.slots = {}
  local function Column(list, x)
    for i, slot in ipairs(list) do
      local b = SlotButton(doll, slot)
      b:SetPoint("TOPLEFT", doll, "TOPLEFT", x, -(i - 1) * (SLOT_SIZE + SLOT_GAP))
      doll.slots[slot] = b
    end
  end
  Column(DOLL_LEFT, 0)
  Column(DOLL_RIGHT, BODY_W - SLOT_SIZE)
  local rowW = #DOLL_BOTTOM * SLOT_SIZE + (#DOLL_BOTTOM - 1) * BOTTOM_GAP
  for i, slot in ipairs(DOLL_BOTTOM) do
    local b = SlotButton(doll, slot)
    b:SetPoint("TOPLEFT", doll, "TOPLEFT", math.floor((BODY_W - rowW) / 2) + (i - 1) * (SLOT_SIZE + BOTTOM_GAP), -(colH + 8))
    doll.slots[slot] = b
  end
  -- the middle: class icon, average item level, missing enchants
  local mid = CreateFrame("Frame", nil, doll)
  mid:SetPoint("TOPLEFT", doll, "TOPLEFT", SLOT_SIZE + 8, 0)
  mid:SetSize(BODY_W - 2 * (SLOT_SIZE + 8), colH)
  local r, g, b = T.Accent()
  mid.bg = T.Fill(mid, { r, g, b, 0.05 })
  T.Border(mid, T.border)
  mid.figure = T.Text(mid, 12)
  mid.figure:SetPoint("TOP", 0, -28)
  mid.figure:SetAlpha(0.18)
  mid.miss = T.Text(mid, 10, 1)
  mid.miss:SetPoint("BOTTOM", 0, 8)
  mid.miss:SetWidth(BODY_W - 2 * (SLOT_SIZE + 8) - 12)
  mid.miss:SetJustifyH("CENTER")
  mid.ilvlLabel = T.Text(mid, 10, T.dim)
  mid.ilvlLabel:SetPoint("BOTTOM", mid.miss, "TOP", 0, 10)
  mid.ilvlLabel:SetText("Average item level")
  mid.ilvl = T.Text(mid, 20, 1)
  mid.ilvl:SetPoint("BOTTOM", mid.ilvlLabel, "TOP", 0, 2)
  doll.mid = mid
  ui.doll, ui.slots = doll, doll.slots
  return doll
end

local function PaintSlot(b, g, missing, relayed)
  b.g, b.missing, b.quality, b.relayed = g, (g and missing) and true or false, nil, relayed
  if not g then
    b.icon:Hide()
    b.label:Show()
    b.corner:Hide()
    b:SetBorderAlpha(0.12)
    return
  end
  b.label:Hide()
  local _, _, _, _, tex = SafeCall(C_Item and C_Item.GetItemInfoInstant, g.id)
  b.icon:SetTexture(tex or "Interface\\Icons\\INV_Misc_QuestionMark")
  b.icon:Show()
  -- (asked for once; while it loads it's drawn again when it arrives)
  local info = ItemInfoOnce(g.id)
  if info and info.quality then
    b.quality = info.quality
    local r, gg, bb = QualityColor(info.quality)
    b:SetBorderColor(r, gg, bb, 0.85)
  else
    b:SetBorderAlpha(0.12)
  end
  b.corner:SetAlpha(relayed and 0.45 or 1)
  b.corner:SetShown(b.missing)
end

local function Gear(ctx)
  local msg = EmptyState(ctx, true)
  if msg then Gap(30); Note(msg, 0.6, true); return end
  local s = ctx.sheet
  local gear = s.gear or {}
  local missing, nMiss = ns.Sheet.MissingSlots(gear)
  local doll = ui.doll or BuildDoll()
  for slot, b in pairs(doll.slots) do PaintSlot(b, gear[slot], missing[slot], s.relayed) end
  local mid = doll.mid
  mid.figure:SetText(ns.Icons.Class(ctx.class, 72))
  mid.ilvl:SetText(s.ilvl and ("%.1f"):format(s.ilvl) or "-")
  if nMiss > 0 then
    local names = {}
    for _, slot in ipairs(ns.Consumables and ns.Consumables.ENCHANT_SLOTS or {}) do
      if missing[slot] then names[#names + 1] = SLOT_NAMES[slot] end
    end
    local c = s.relayed and RED_DIM or RED
    mid.miss:SetText(UI.Colorize(("%d missing %s\n%s"):format(nMiss, nMiss == 1 and "enchant" or "enchants",
      table.concat(names, ", ")), c[1], c[2], c[3]))
  else
    mid.miss:SetText(UI.Colorize("All enchanted", GREEN[1], GREEN[2], GREEN[3]))
  end
  doll:ClearAllPoints()
  doll:SetPoint("TOPLEFT", ui.content, "TOPLEFT", PAD_L, y)
  doll:Show()
  y = y - DOLL_H - 12
end

-- the character's talent trees to draw (TalentView), nil when they can't be
local function TalentTrees(ctx)
  local TV = ns.TalentView
  if not TV then return nil end
  if ctx.mine then
    local live = TV.Live()
    if live then return live end
  end
  local s = ctx.sheet
  if not (s and s.full and not s.off and type(s.talents) == "table") then return nil end
  -- (only the class the roster gives them; when it doesn't say, only a sheet
  -- they sent themselves)
  local rosterClass = ctx.r and ctx.r.class
  if rosterClass then
    if s.class ~= rosterClass then return nil end
  elseif s.relayed and not ctx.mine then
    return nil
  end
  return (TV.FromData(s.class, s.talents))
end
I._TalentTrees = TalentTrees

local function MostPoints(trees)
  local best = 1
  for i, t in ipairs(trees) do
    if (t.points or 0) > (trees[best].points or 0) then best = i end
  end
  return best
end

local function PointsText(trees)
  local out = {}
  for i, t in ipairs(trees) do out[i] = tostring(t.points or 0) end
  return table.concat(out, " / ")
end

local talentKey, talentTree -- the character the Talents tab shows, and its chosen tree
local talentsPlaced         -- the tree was placed by this redraw (else it's hidden)
local heldRender            -- a redraw came while the tree was being dragged
local PopOut -- (below)

-- the Talents tab's tree buttons, view and tools: built the first time it's needed
local function BuildTalents()
  local f = CreateFrame("Frame", nil, ui.content)
  f:SetSize(BODY_W, TALENTS_H)
  f.tabs = {}
  for i = 1, (ns.TalentView and ns.TalentView.MAX_TREES or 4) do
    local b = T.Button(f, "", 60, TREE_TAB_H)
    local fs = b:GetFontString()
    if fs then fs:SetWordWrap(false) end
    b:SetScript("OnClick", function()
      talentTree = i
      SafeRender()
    end)
    f.tabs[i] = b
  end
  f.view = UI.TalentView(f, {
    -- (a redraw that waited for the drag)
    onDragEnd = function() if heldRender then heldRender = false; QueueRender() end end,
  })
  f.view:SetPoint("TOPLEFT", 0, -(TREE_TAB_H + 6))
  f.view:SetSize(BODY_W, VIEW_H)
  f.view:SetWidth(BODY_W)
  f.hint = T.Text(f, 10, 0.35)
  f.hint:SetPoint("BOTTOMLEFT", 0, 1)
  f.hint:SetJustifyH("LEFT")
  f.hint:SetText("Scroll to zoom, drag\nto move")
  f.pop = T.Button(f, "Pop out", 64, TOOLS_H)
  f.pop:SetPoint("BOTTOMRIGHT", 0, 0)
  f.pop:SetScript("OnClick", function() if cur.key then PopOut(cur.key) end end)
  f.reset = T.Button(f, "Reset", 50, TOOLS_H)
  f.reset:SetPoint("RIGHT", f.pop, "LEFT", -4, 0)
  f.reset:SetScript("OnClick", function() f.view:Fit() end)
  f.plus = T.Button(f, "+", 20, TOOLS_H)
  f.plus:SetPoint("RIGHT", f.reset, "LEFT", -4, 0)
  f.plus:SetScript("OnClick", function() f.view:ZoomBy(ns.TalentView.BUTTON_STEP) end)
  f.minus = T.Button(f, "-", 20, TOOLS_H)
  f.minus:SetPoint("RIGHT", f.plus, "LEFT", -4, 0)
  f.minus:SetScript("OnClick", function() f.view:ZoomBy(1 / ns.TalentView.BUTTON_STEP) end)
  ui.talents = f
  return f
end

-- the points per tree, as rows (when the trees can't be drawn)
local function TalentPoints(ctx)
  local pts = Points(ctx.sheet)
  local names = TreeNames(ctx, math.max(#pts, 3))
  Head("TALENTS", #pts > 0 and table.concat(pts, " / ") or "")
  if #pts == 0 then Row(UI.Dim("No talent points spent", 0.4), "") end
  for i, n in ipairs(pts) do Row(names[i], n > 0 and tostring(n) or UI.Dim(tostring(n), 0.35)) end
end

local function Talents(ctx)
  local msg = EmptyState(ctx, false)
  if msg then Gap(30); Note(msg, 0.6, true); return end
  local trees = TalentTrees(ctx)
  if not trees then
    TalentPoints(ctx)
    local s = ctx.sheet
    if s and s.full then Gap(16); Note(I.MSG.noTree, 0.45, true) end
    return
  end
  local f = ui.talents or BuildTalents()
  if talentKey ~= ctx.key or not trees[talentTree] then
    talentKey, talentTree = ctx.key, MostPoints(trees)
  end
  -- the tree buttons share the width
  local n = #trees
  local w = math.floor((BODY_W - (n - 1) * 4) / n)
  for i, b in ipairs(f.tabs) do
    local t = trees[i]
    b:SetShown(t ~= nil)
    if t then
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", f, "TOPLEFT", (i - 1) * (w + 4), 0)
      b:SetWidth(w)
      local fs = b:GetFontString()
      if fs then fs:SetWidth(w - 6) end
      b:SetText(tostring(t.name or "") .. "  |cffffffff" .. tostring(t.points or 0) .. "|r")
      b:SetSelected(i == talentTree)
    end
  end
  f.view:SetTrees({ trees[talentTree] }, ctx.key .. "#" .. talentTree)
  f:ClearAllPoints()
  f:SetPoint("TOPLEFT", ui.content, "TOPLEFT", PAD_L, y)
  if not f:IsShown() then f:Show() end
  talentsPlaced = true
  y = y - TALENTS_H - 12
end

local function ItemRow(id, right)
  local L = ns.Loot
  -- (asked for once: ItemText only reads what's already loaded)
  local info = ItemInfoOnce(id)
  Row((L and info) and L.ItemText(id, 14) or ("|cff9d9d9dItem #%d|r"):format(id), right, {
    tooltip = function(tt)
      if tt.SetHyperlink then pcall(tt.SetHyperlink, tt, "item:" .. id) end
    end,
  })
end

local function Loot(ctx)
  local key = ctx.key
  local L = ns.Loot
  local g = ns.GuildDB()
  local got = {}
  for _, e in pairs(g and g.loot or {}) do
    if type(e) == "table" and e.to == key and not e.deleted and tonumber(e.item) then got[#got + 1] = e end
  end
  table.sort(got, function(a, b) return (a.at or 0) > (b.at or 0) end)
  Head("LOOT RECEIVED", #got > 0 and tostring(#got) or "")
  for i = 1, math.min(#got, MAX_LOOT) do
    local e = got[i]
    local where = (type(e.inst) == "string" and e.inst ~= "") and (e.inst:gsub("|", "") .. "  ·  ") or ""
    ItemRow(tonumber(e.item), where .. UI.TimeAgo(e.at))
  end
  if #got == 0 then Row(UI.Dim("Nothing recorded yet", 0.4), "") end
  if #got > MAX_LOOT then Row(UI.Dim(("+%d older on the Loot history page"):format(#got - MAX_LOOT), 0.4), "") end
  Gap()

  -- That's My BIS prio lists and wishlists
  local spots = {}
  if L then
    for id in pairs(L.ItemsWithEntries()) do
      local prio, wish = L.ItemPriorities(id)
      for _, list in ipairs({ prio, wish }) do
        for _, row in ipairs(list) do
          if row.key == key then
            spots[#spots + 1] = { id = id, type = row.type, order = row.order or 1, received = row.received }
          end
        end
      end
    end
  end
  table.sort(spots, function(a, b)
    if a.type ~= b.type then return a.type < b.type end
    if a.order ~= b.order then return a.order < b.order end
    return a.id < b.id
  end)
  Head("PRIORITIES", #spots > 0 and tostring(#spots) or "")
  for i = 1, math.min(#spots, MAX_PRIO) do
    local sp = spots[i]
    local label = (sp.type == (L and L.TYPE_PRIO) and "Prio " or "Wishlist ") .. tostring(sp.order)
    ItemRow(sp.id, sp.received and (label .. "  ·  has it") or label)
  end
  if #spots == 0 then Row(UI.Dim("Not on any list", 0.4), "") end
  Gap()
end

local function Alts(ctx)
  local A = ns.Alts
  local key = ctx.key
  local alts = AltsOf(key)
  local main = A and A.MainOf(key) or key
  Head("ALTS", main ~= key and ("main: " .. ns.ShortName(main)) or (#alts > 0 and "this is the main" or ""))
  for _, k in ipairs(alts) do
    local r = ns.roster[k]
    local rec = ns.MemberRecord(k)
    local cls = (rec and rec.class) or (r and r.class)
    local level = A and A.Level(k)
    local right = (level and tostring(level) or "") .. (k == main and "  ·  main" or "")
    Row(ns.Icons.Class(cls, 14) .. " " .. UI.Colorize(ns.ShortName(k), ns.ClassColor(cls)), right, {
      key = k,
      onClick = function(button)
        if button == "RightButton" then UI.MemberMenu(k) else I.Open(k) end
      end,
      tooltip = function(tt)
        tt:AddLine(ns.ShortName(k), ns.ClassColor(cls))
        tt:AddLine("Click to show this character. Right-click for more.", 0.6, 0.6, 0.6, true)
      end,
    })
  end
  if #alts == 0 then Row(UI.Dim("No alts linked", 0.4), "") end
  Gap()
end

local TAB_RENDER = { overview = Overview, gear = Gear, talents = Talents, loot = Loot, alts = Alts }

function Render()
  if not (panel and panel:IsShown() and cur.key) then return end
  local ctx = Context(cur.key)
  panel.bgTex:SetColorTexture(T.bg[1], T.bg[2], T.bg[3], UI.Opacity and UI.Opacity() or T.bg[4])
  RenderHeader(ctx)
  RenderFooter(ctx)
  PaintTabs()
  for k in pairs(pending) do pending[k] = nil end
  HideAll()
  y = -10
  talentsPlaced = false
  TAB_RENDER[cur.tab](ctx)
  if ui.talents and not talentsPlaced and ui.talents:IsShown() then ui.talents:Hide() end
  ui.content:SetHeight(math.max(10, -y + 10))
  local sc = ui.scroll
  local max = math.max(0, (ui.content:GetHeight() or 0) - (sc:GetHeight() or 0))
  if (sc:GetVerticalScroll() or 0) > max then sc:SetVerticalScroll(max) end
end

function SafeRender()
  local ok, err = pcall(Render)
  if not ok then ns.ReportError("inspect: " .. tostring(err)) end
end

local queued = false
function QueueRender()
  if queued or not (panel and panel:IsShown()) then return end
  queued = true
  C_Timer.After(0.1, function()
    queued = false
    -- (the tree is being dragged: wait for the drag to end)
    local f = ui.talents
    if f and f:IsShown() and f.view:Dragging() then heldRender = true; return end
    SafeRender()
  end)
end
I.Refresh = SafeRender

------------------------------------------------------------------------
-- The pop-out talent window (FableHubTalentsFrame): every tree side by side
------------------------------------------------------------------------
local pop
local popKey -- the character it shows

local function BuildPop()
  pop = CreateFrame("Frame", "FableHubTalentsFrame", UIParent)
  pop:SetSize(POP_W, POP_H)
  pop:SetPoint("CENTER")
  pop:SetFrameStrata("DIALOG")
  pop:SetToplevel(true)
  pop:SetClampedToScreen(true)
  pop:SetMovable(true)
  pop:EnableMouse(true)
  pop:Hide()
  T.Fill(pop, T.bg)
  T.Border(pop, 0.12)
  -- Escape closes just this window (not the panel or the main window); other
  -- keys pass through (as T.CheckMenu)
  pop:SetScript("OnKeyDown", function(self, key)
    local free = not (InCombatLockdown and InCombatLockdown())
    if key == "ESCAPE" then
      if free then pcall(self.SetPropagateKeyboardInput, self, false) end
      self:Hide()
    elseif free then
      pcall(self.SetPropagateKeyboardInput, self, true)
    end
  end)

  -- the title bar: drag it to move the window
  local head = CreateFrame("Frame", nil, pop)
  head:SetPoint("TOPLEFT")
  head:SetPoint("TOPRIGHT")
  head:SetHeight(POP_HEAD)
  head:EnableMouse(true)
  head:RegisterForDrag("LeftButton")
  head:SetScript("OnDragStart", function() pop:StartMoving() end)
  head:SetScript("OnDragStop", function() pop:StopMovingOrSizing() end)
  Hairline(head, "BOTTOM")
  pop.name = T.Text(head, 13, 1)
  pop.name:SetPoint("LEFT", 14, 0)
  pop.sub = T.Text(head, 12, T.dim)
  pop.sub:SetPoint("LEFT", pop.name, "RIGHT", 10, 0)
  pop.close = T.CloseButton(head, function() pop:Hide() end)
  pop.close:SetPoint("RIGHT", -8, 0)
  pop.head = head

  pop.view = UI.TalentView(pop, { titles = true, fitMax = 1.4,
    hint = "Scroll to zoom, drag to move, double-click to reset" })
  pop.view:SetPoint("TOPLEFT", 10, -(POP_HEAD + 10))
  pop.view:SetPoint("BOTTOMRIGHT", -10, 10)
  pop:SetScript("OnHide", function() GameTooltip:Hide() end)
  ui.pop = pop
end

-- draw the pop-out for its character again (false: nothing to draw)
local function DrawPop()
  if not (pop and popKey) then return false end
  local ctx = Context(popKey)
  local trees = TalentTrees(ctx)
  if not trees then return false end
  pop.name:SetText(UI.Colorize(ns.ShortName(popKey), ns.ClassColor(ctx.class)))
  local relayed = not ctx.mine and ctx.sheet and ctx.sheet.relayed
  pop.sub:SetText("Talents  ·  " .. PointsText(trees) .. (relayed and "  (passed on by a guildmate)" or ""))
  pop.view:SetTrees(trees, popKey)
  return true
end

-- open the pop-out on a character's talents; false when they can't be drawn
function PopOut(key)
  if type(key) ~= "string" then return false end
  if not pop then BuildPop() end
  local was = popKey
  popKey = key
  if was ~= key then pop.view.id = nil end -- (fit the new character's trees)
  local ok, drew = pcall(DrawPop)
  if not ok then ns.ReportError("inspect: " .. tostring(drew)); drew = false end
  if not drew then popKey = was; return false end
  -- (listens for Escape; in combat the game won't let it pass other keys on,
  -- so it doesn't listen until combat ends)
  local free = not (InCombatLockdown and InCombatLockdown())
  pop:EnableKeyboard(free)
  if free then pcall(pop.SetPropagateKeyboardInput, pop, true) end
  pop:Show()
  return true
end
I.PopOut = PopOut
function I.PopKey() return pop and pop:IsShown() and popKey or nil end

local function RefreshPop(key)
  if not (pop and pop:IsShown()) or (key and key ~= popKey) then return end
  local ok, drew = pcall(DrawPop)
  if not ok then ns.ReportError("inspect: " .. tostring(drew)) end
  if not (ok and drew) then pop:Hide() end
end

------------------------------------------------------------------------
-- Which side of the window
------------------------------------------------------------------------
local function Attach()
  if not panel then return end
  local main = panel.main
  local left, right = main:GetLeft(), main:GetRight()
  local screen = UIParent:GetRight() or UIParent:GetWidth()
  local side = "right"
  if left and right and screen and right + WIDTH > screen then
    -- (no room on the right: the left if there's more room there)
    if left >= screen - right then side = "left" end
  end
  panel:ClearAllPoints()
  if side == "right" then
    panel:SetPoint("TOPLEFT", main, "TOPRIGHT", -1, 0)
    panel:SetPoint("BOTTOMLEFT", main, "BOTTOMRIGHT", -1, 0)
  else
    panel:SetPoint("TOPRIGHT", main, "TOPLEFT", 1, 0)
    panel:SetPoint("BOTTOMRIGHT", main, "BOTTOMLEFT", 1, 0)
  end
  panel.side = side
end
I.Attach = Attach

------------------------------------------------------------------------
-- Opening and closing
------------------------------------------------------------------------
-- ask for their sheet when ours is missing, only a summary, passed on, or
-- received over a day ago (s.at: when we got it, or last heard the owner send
-- that version; not s.ts, the owner's version date, which stays put while
-- their gear doesn't change)
local function MaybeAsk(key)
  local S = ns.Sheet
  if not S or key == ns.MyKey() then return end
  local s = S.Get(key)
  local need = not s or s.relayed or not (s.full or s.off) or ns.Now() - (tonumber(s.at) or 0) > STALE
  if need and S.Ask(key) then
    -- (no answer: the empty state changes once the ask runs out)
    C_Timer.After(S.ASK_WAIT + 1, function()
      if panel and panel:IsShown() and cur.key == key then QueueRender() end
    end)
  end
end

function I.Open(key, tab)
  if type(key) ~= "string" or key == "" or not UI.ChooseWindow() then return false end
  if not (FableHubFrame and FableHubFrame:IsShown()) then ns.ToggleUI() end
  local main = FableHubFrame
  if not (main and main:IsShown()) then return false end
  if not panel then Build(main) end
  if tab and TAB_IDS[tab] then cur.tab = tab end
  if cur.key ~= key then ui.scroll:SetVerticalScroll(0) end
  cur.key = key
  Attach()
  if not panel:IsShown() then panel:Show() end
  MaybeAsk(key)
  SafeRender()
  ns.Fire("INSPECT_CHANGED", key)
  return true
end

function I.Close()
  if panel and panel:IsShown() then panel:Hide() end
end

function I.IsOpen() return panel ~= nil and panel:IsShown() and cur.key ~= nil end
function I.Key() return I.IsOpen() and cur.key or nil end
function I.Tab() return cur.tab end

------------------------------------------------------------------------
-- Keeping it up to date
------------------------------------------------------------------------
ns.On("SHEET_CHANGED", function(key)
  if key == nil or key == cur.key then QueueRender() end
  RefreshPop(key)
end)
-- our own talents changed: the Talents tab and the pop-out show them live
-- (TALENTS_CHANGED: Talents.lua, also when the game only now said them, so
-- the Overview's points too)
local function OwnTalentsChanged()
  local me = ns.MyKey()
  if cur.key == me and (cur.tab == "talents" or cur.tab == "overview") then QueueRender() end
  if popKey == me then RefreshPop(me) end
end
ns.RegisterEvent("CHARACTER_POINTS_CHANGED", OwnTalentsChanged)
ns.On("TALENTS_CHANGED", OwnTalentsChanged)
for _, ev in ipairs({ "ROSTER_CHANGED", "ALTS_CHANGED", "DATA_CHANGED" }) do
  ns.On(ev, function() QueueRender() end)
end
-- (only the Loot tab shows loot; Loot.lua fires this whenever any item loads)
ns.On("LOOT_CHANGED", function() if cur.tab == "loot" then QueueRender() end end)
ns.On("WINDOW_MOVED", function() if panel and panel:IsShown() then Attach() end end)
-- a pop-out opened in combat starts listening for Escape once it's over
ns.RegisterEvent("PLAYER_REGEN_ENABLED", function()
  if pop and pop:IsShown() then
    pop:EnableKeyboard(true)
    pcall(pop.SetPropagateKeyboardInput, pop, true)
  end
end)
-- (only items on show: other addons load items all the time). success =
-- false: the item doesn't exist; it's never asked for again this session, so
-- a made-up id can't keep the panel redrawing.
ns.RegisterEvent("GET_ITEM_INFO_RECEIVED", function(itemId, success)
  local id = tonumber(itemId)
  if not id then return end
  if success == false then
    failed[id] = true
    pending[id] = nil
    return
  end
  if pending[id] then QueueRender() end
end)
