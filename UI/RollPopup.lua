-- Roll popup: when an officer starts a roll (Features/Rolls.lua), FableHub users
-- in the group get this small window: the item, who called the roll, a
-- countdown, what FableHub knows about you and the item (your prio or wishlist
-- spot, or that you already have it) and Main spec / Off spec / Pass.
-- The buttons do a real /roll (RandomRoll). Picking one (or Pass, or typing
-- /roll) locks in your choice: the buttons give way to a line saying what you
-- did and a list of everyone who has rolled so far (R.incoming.rolls, read from
-- the game's own roll messages), sorted like the award window: main spec, then
-- off spec, then other ranges, highest first, with each guild member's prio
-- place for the item ("1st prio"). The list grows to LIST_ROWS rows, then
-- scrolls. When the roll ends the popup stays R.POPUP_LINGER seconds, fading
-- out over the last FADE seconds, then closes; a cancelled roll closes at once.
-- Pass and the close button send nothing. Escape doesn't close it (people press
-- Escape in combat to clear their target). Settings > Loot turns popups off.
--
-- Saved: FableHubDB.settings.rollPopupPos = { point, relPoint, x, y } once moved
-- (cleared by /fhub resetwindow). Nothing protected here, so it works in combat.

local _, ns = ...
local UI, T, L, R = ns.UI, ns.Theme, ns.Loot, ns.Rolls

local f

local WIDTH, BASE_H = 330, 124 -- the popup with its buttons
local LIST_TOP = 104           -- where the roll list starts (below the "You rolled" line)
local ROW_H, LIST_ROWS = 16, 8 -- the list grows to 8 rows, then scrolls
local FADE = 1.5               -- seconds of fading at the end of R.POPUP_LINGER

-- saved by its top-left corner, so the popup grows downwards as rolls come in
local function SavePosition()
  local left, top = f:GetLeft(), f:GetTop()
  if type(left) == "number" and type(top) == "number" then
    FableHubDB.settings.rollPopupPos = { "TOPLEFT", "BOTTOMLEFT", math.floor(left + 0.5), math.floor(top + 0.5) }
    return
  end
  local point, _, relPoint, x, y = f:GetPoint(1)
  if point then FableHubDB.settings.rollPopupPos = { point, relPoint, math.floor(x or 0), math.floor(y or 0) } end
end

local function Place()
  f:ClearAllPoints()
  local p = FableHubDB.settings.rollPopupPos
  if type(p) == "table" and type(p[1]) == "string" and tonumber(p[3]) and tonumber(p[4]) then
    f:SetPoint(p[1], UIParent, p[2] or p[1], tonumber(p[3]), tonumber(p[4]))
  else
    f:SetPoint("TOP", UIParent, "CENTER", 0, 180 + BASE_H / 2) -- (by its top: it grows downwards)
  end
end

-- "You're Prio 2 on this", "Wishlist 1", "You already have it"
local function Context(itemID)
  local me = ns.MyKey()
  if not me then return "" end
  local parts = {}
  local prio, wish = L.ItemPriorities(itemID)
  local found
  for _, r in ipairs(prio) do if r.key == me then found = "You're Prio " .. r.order .. " on this" break end end
  if not found then
    for _, r in ipairs(wish) do if r.key == me then found = "Wishlist " .. r.order break end end
  end
  if found then parts[#parts + 1] = UI.Colorize(found, 1, 0.82, 0) end
  if L.Received(itemID, me) then parts[#parts + 1] = UI.Colorize("You already have it", 0.95, 0.45, 0.4) end
  return table.concat(parts, UI.Dim("  ·  ", 0.4))
end

-- 1 -> "1st", 2 -> "2nd", 11 -> "11th", 23 -> "23rd"
local function Ordinal(n)
  local t, d = n % 100, n % 10
  local s = "th"
  if t < 11 or t > 13 then s = d == 1 and "st" or d == 2 and "nd" or d == 3 and "rd" or "th" end
  return n .. s
end

-- what we did: "You rolled Main spec: 87", "You passed", ...
local function StatusText(inc)
  local mine = inc.mine
  if mine then
    local spec = mine.tier == R.TIER_MS and "Main spec" or mine.tier == R.TIER_OS and "Off spec"
    local what = spec and ("%s: %d"):format(spec, mine.roll) or ("%d (%d-%d)"):format(mine.roll, mine.low, mine.high)
    return UI.Colorize("You rolled " .. what, T.Accent())
  end
  if inc.choice == "pass" then return UI.Dim("You passed", 0.7) end
  if inc.choice == "ms" or inc.choice == "os" then
    if inc.endedAt then return UI.Dim("Your roll didn't show up in time", 0.7) end
    return UI.Dim((inc.choice == "ms" and "Main spec" or "Off spec") .. ": rolling...", 0.7)
  end
  return UI.Dim("You didn't roll", 0.7)
end

local function Build()
  f = CreateFrame("Frame", "FableHubRollFrame", UIParent)
  f:SetSize(WIDTH, BASE_H)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function() f:StopMovingOrSizing(); SavePosition() end)
  T.Fill(f, T.bg)
  T.Border(f, 0.12)
  f:Hide()

  f.title = T.Text(f, 12, 0.9)
  f.title:SetPoint("TOPLEFT", 12, -10)
  f.timeText = T.Text(f, 12, 0.6)
  f.timeText:SetPoint("TOPRIGHT", -34, -10)
  local close = T.CloseButton(f, function() R.ClosePopup() end)
  close:SetPoint("TOPRIGHT", -6, -6)

  -- item icon with its tooltip
  f.icon = CreateFrame("Button", nil, f)
  f.icon:SetSize(36, 36)
  f.icon:SetPoint("TOPLEFT", 12, -30)
  f.iconTex = f.icon:CreateTexture(nil, "ARTWORK")
  f.iconTex:SetAllPoints()
  T.Border(f.icon, 0.25)
  f.icon:SetScript("OnEnter", function(self)
    local inc = R.incoming
    if not inc then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if not pcall(GameTooltip.SetItemByID, GameTooltip, inc.item) then GameTooltip:AddLine(L.ItemText(inc.item)) end
    GameTooltip:Show()
  end)
  f.icon:SetScript("OnLeave", function() GameTooltip:Hide() end)

  f.itemText = T.Text(f, 13, 1)
  f.itemText:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 10, -2)
  f.itemText:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  f.itemText:SetJustifyH("LEFT")
  f.context = T.Text(f, 11, 0.8)
  f.context:SetPoint("TOPLEFT", f.itemText, "BOTTOMLEFT", 0, -4)
  f.context:SetPoint("RIGHT", f, "RIGHT", -12, 0)
  f.context:SetJustifyH("LEFT")

  -- countdown bar
  f.barBg = f:CreateTexture(nil, "ARTWORK")
  f.barBg:SetColorTexture(1, 1, 1, 0.06)
  f.barBg:SetHeight(3)
  f.barBg:SetPoint("TOPLEFT", 12, -74)
  f.barBg:SetPoint("TOPRIGHT", -12, -74)
  f.bar = f:CreateTexture(nil, "OVERLAY")
  f.bar:SetHeight(3)
  f.bar:SetPoint("TOPLEFT", f.barBg, "TOPLEFT")

  f.ms = T.Button(f, "Main spec (" .. R.MS .. ")", 112, 24)
  f.ms:SetPoint("BOTTOMLEFT", 12, 12)
  f.ms:SetScript("OnClick", function() R.PopupRoll("ms") end)
  f.os = T.Button(f, "Off spec (" .. R.OS .. ")", 112, 24)
  f.os:SetPoint("LEFT", f.ms, "RIGHT", 6, 0)
  f.os:SetScript("OnClick", function() R.PopupRoll("os") end)
  f.pass = T.Button(f, "Pass", 70, 24)
  f.pass:SetPoint("LEFT", f.os, "RIGHT", 6, 0)
  f.pass:SetScript("OnClick", function() R.PopupPass() end)
  f.ms:SetSelected(true)

  -- once the choice is locked in: what we did, then everyone's rolls
  f.status = T.Text(f, 12, 1)
  f.status:SetPoint("TOPLEFT", 12, -84)
  f.status:SetPoint("RIGHT", f, "RIGHT", -90, 0)
  f.status:SetJustifyH("LEFT")
  f.status:SetWordWrap(false)
  f.more = T.Text(f, 11, 0.45)
  f.more:SetPoint("TOPRIGHT", -12, -85)
  f.more:SetJustifyH("RIGHT")
  f.scroll = CreateFrame("ScrollFrame", nil, f)
  f.scroll:SetPoint("TOPLEFT", 12, -LIST_TOP)
  f.scroll:SetPoint("BOTTOMRIGHT", -12, 10)
  f.list = CreateFrame("Frame", nil, f.scroll)
  f.list:SetSize(WIDTH - 24, ROW_H)
  f.scroll:SetScrollChild(f.list)
  f.scroll:EnableMouseWheel(true)
  f.scroll:SetScript("OnMouseWheel", function(self, delta)
    local max = math.max(0, (f.rowsShown or 0) * ROW_H - LIST_ROWS * ROW_H)
    self:SetVerticalScroll(math.max(0, math.min(max, (self:GetVerticalScroll() or 0) - delta * ROW_H * 2)))
    f:UpdateMore()
  end)
  f.empty = T.Text(f.list, 11, 0.45)
  f.empty:SetPoint("TOPLEFT", 0, -1)
  f.empty:SetText("No rolls yet")
  f.rows = {}

  local function Row(i)
    local row = f.rows[i]
    if row then return row end
    row = {}
    local y = -(i - 1) * ROW_H - 1
    row.name = T.Text(f.list, 12, 1)
    row.name:SetPoint("TOPLEFT", 0, y)
    row.name:SetWidth(150)
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    row.prio = T.Text(f.list, 11, 1)
    row.prio:SetPoint("TOPLEFT", 154, y)
    row.prio:SetWidth(52)
    row.prio:SetJustifyH("LEFT")
    row.prio:SetWordWrap(false)
    row.roll = T.Text(f.list, 12, 1)
    row.roll:SetPoint("TOPRIGHT", 0, y)
    row.roll:SetWidth(100)
    row.roll:SetJustifyH("RIGHT")
    row.roll:SetWordWrap(false)
    f.rows[i] = row
    return row
  end

  -- "3 more below" while the list has rows scrolled out of sight
  function f:UpdateMore()
    local n = self.rowsShown or 0
    if not self.scroll:IsShown() or n <= LIST_ROWS then self.more:SetText("") return end
    local top = math.floor((self.scroll:GetVerticalScroll() or 0) / ROW_H + 0.5)
    local below = n - LIST_ROWS - top
    self.more:SetText(below > 0 and (below .. " more below") or "")
  end

  function f:FillRolls()
    local inc = R.incoming
    if not inc then return end
    -- prio places, once per popup (anyone who already has the item is left out)
    local prioOf = self.prioOf
    if not prioOf then
      prioOf = {}
      for _, r in ipairs((L.ItemPriorities(inc.item))) do
        if r.key and not r.received and not prioOf[r.key] then prioOf[r.key] = r.order end
      end
      self.prioOf = prioOf
    end
    local me = ns.MyKey()
    local list = R.Sorted(inc)
    for i, e in ipairs(list) do
      local row = Row(i)
      local name = tostring(e.name or "?"):gsub("|", "")
      local own = inc.mine and inc.rolls[e.id] == inc.mine or (e.key ~= nil and e.key == me)
      local member = e.key and ns.roster[e.key]
      if own then
        name = UI.Colorize(name, T.Accent()) .. UI.Dim(" (you)", 0.5)
      elseif member and member.class then
        name = UI.Colorize(name, ns.ClassColor(member.class))
      end
      row.name:SetText(name)
      local p = e.key and prioOf[e.key]
      row.prio:SetText(p and UI.Colorize(Ordinal(p) .. " prio", 1, 0.82, 0) or "")
      local text
      if e.tier == R.TIER_MS then text = "Main " .. e.roll
      elseif e.tier == R.TIER_OS then text = UI.Dim("Off ", 0.7) .. e.roll
      else text = UI.Dim(("%d (%d-%d)"):format(e.roll, e.low, e.high), 0.45) end
      if e.again and e.again > 0 then text = UI.Dim("x" .. (e.again + 1) .. " ", 0.45) .. text end
      if e.tie then text = UI.Colorize("tie ", 1, 0.82, 0) .. text end
      row.roll:SetText(text)
      row.name:Show(); row.prio:Show(); row.roll:Show()
    end
    for i = #list + 1, #self.rows do
      local row = self.rows[i]
      row.name:Hide(); row.prio:Hide(); row.roll:Hide()
    end
    self.rowsShown = #list
    self.empty:SetShown(#list == 0)
    self.list:SetHeight(math.max(1, #list) * ROW_H)
    local visible = math.max(1, math.min(LIST_ROWS, #list))
    self:SetHeight(LIST_TOP + visible * ROW_H + 10)
    local max = math.max(0, #list * ROW_H - LIST_ROWS * ROW_H)
    if (self.scroll:GetVerticalScroll() or 0) > max then self.scroll:SetVerticalScroll(max) end
    self:UpdateMore()
  end

  -- buttons until the choice is locked in (or the roll ends), then the list
  function f:Refresh()
    local inc = R.incoming
    if not inc then return end
    local locked = (inc.choice or inc.endedAt) and true or false
    self.ms:SetShown(not locked)
    self.os:SetShown(not locked)
    self.pass:SetShown(not locked)
    self.status:SetShown(locked)
    self.more:SetShown(locked)
    self.scroll:SetShown(locked)
    if locked then
      self.status:SetText(StatusText(inc))
      self:FillRolls()
    else
      self:SetHeight(BASE_H)
    end
    self:Tick()
  end

  -- anything else hiding it (the UI being hidden, a reload): that's a pass
  f:SetScript("OnHide", function() if R.incoming then R.ClosePopup() end end)

  local acc = 0
  f:SetScript("OnUpdate", function(self, elapsed)
    -- the fade at the end runs every frame; the countdown five times a second
    local inc = R.incoming
    if inc and inc.endedAt then
      local left = R.POPUP_LINGER - (GetTime() - inc.endedAt)
      self:SetAlpha(math.max(0, math.min(1, left / FADE)))
    end
    acc = acc + (elapsed or 0)
    if acc < 0.2 then return end
    acc = 0
    self:Tick()
  end)

  function f:Tick()
    local inc = R.incoming
    if not inc then return end
    if inc.endedAt then
      self.timeText:SetText(UI.Dim("Done", 0.6))
      self.bar:SetWidth(1)
    else
      local total = math.max(1, inc.localEnds - (inc.shownAt or GetTime()))
      local left = math.max(0, inc.localEnds - GetTime())
      self.timeText:SetText(("%ds"):format(math.ceil(left)))
      local w = self.barBg:GetWidth() or 0
      self.bar:SetWidth(math.max(1, w * left / total))
    end
    -- the item's name and icon load on demand
    if not self.loaded then self:FillItem() end
  end

  function f:FillItem()
    local inc = R.incoming
    if not inc then return end
    local info = L.ItemInfo(inc.item)
    self.loaded = info ~= nil
    self.itemText:SetText(info and info.link or ("item " .. inc.item))
    self.iconTex:SetTexture(info and info.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
  end
end

local function Show()
  local inc = R.incoming
  if not inc then
    if f and f:IsShown() then f:Hide() end
    return
  end
  if not f then Build() end
  if f.inc ~= inc then
    -- a new roll: back to its spot, fully shown, list scrolled to the top
    f.inc = inc
    f.prioOf = nil
    Place()
    f:SetAlpha(1)
    f.scroll:SetVerticalScroll(0)
    inc.shownAt = inc.shownAt or GetTime()
    local who = inc.own and "you" or ns.ShortName(inc.from)
    f.title:SetText(("|c%sFable|rHub roll%s"):format(T.AccentHex(), UI.Dim("   called by " .. who, 0.5)))
    local ar, ag, ab = T.Accent()
    f.bar:SetColorTexture(ar, ag, ab, 0.9)
    f.loaded = false
    f:FillItem()
    local ctx = Context(inc.item)
    f.context:SetText(ctx ~= "" and ctx or UI.Dim(inc.test and "A sample: drag it where you want it" or "Typing /roll works too", 0.45))
  end
  f:Show()
  f:Refresh()
end

ns.On("ROLL_POPUP", Show)
-- new rolls: redrawn at most ten times a second (a raid's rolls come in a burst)
local refreshPending = false
ns.On("ROLL_POPUP_ROLLS", function()
  if refreshPending then return end
  refreshPending = true
  C_Timer.After(0.1, function()
    refreshPending = false
    if f and f:IsShown() and R.incoming then f:Refresh() end
  end)
end)

-- a sample popup, to place it before raid night
ns.SlashHandlers["testroll"] = function() R.TestPopup() end
