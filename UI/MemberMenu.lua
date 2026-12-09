-- Member menu: what right-clicking a guild member's name opens in the new
-- window (UI.MemberMenu), and the Copy name box (FableHubCopyFrame).
--
-- UI.MemberMenu(key, extra): a T.Menu at the mouse with, top to bottom,
--   their name in their class colour (a heading)
--   Whisper            not for yourself, or someone offline
--   Inspect            their character panel (UI/Inspect.lua)
--   Invite to group    not for yourself or someone offline, not while
--                      you're in a group you don't lead (or, in a raid, help
--                      lead as an assistant), not for someone already in your
--                      group (matched exactly, as Rolls.lua's group list does:
--                      by GUID or full name), and not while the group is full
--                      (5 in a party, 40 in a raid). Left out when the game
--                      has no invite function.
--   ----
--   Show alts          the character panel on its Alts tab
--   Copy name          the Copy name box
-- extra: the page's own actions for that row ({ text, onClick } items, as
-- T.Menu takes), under another line.
--
-- Used on Members, Alts, Home's Online now, the crafter lists, Loot history
-- (the player who got the item, while they're in the guild roster), request
-- authors and the search box's player results. The old window keeps
-- right-click to whisper.
--
-- The Copy name box (UI.CopyName): the name selected in a text box at the
-- mouse, "Ctrl+C to copy" (the game gives addons no clipboard). Escape or
-- Enter closes it, and typing in it puts the name back.
--
-- Nothing here is a protected frame: it all works in combat.

local _, ns = ...
local T, UI = ns.Theme, ns.UI

------------------------------------------------------------------------
-- Inviting
------------------------------------------------------------------------
local function InviteFunction()
  return (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
end

-- can we invite them? true, or false and why (nil: the game can't invite at all)
function UI.CanInvite(key)
  if not InviteFunction() then return nil end
  if not key or key == ns.MyKey() then return false, "That's you." end
  if not ns.IsOnline(key) then return false, "They're offline." end
  local raid = IsInRaid and IsInRaid()
  if raid or (IsInGroup and IsInGroup()) then
    local lead = UnitIsGroupLeader and UnitIsGroupLeader("player")
    local assist = raid and UnitIsGroupAssistant and UnitIsGroupAssistant("player")
    if not (lead or assist) then
      return false, raid and "Only the raid leader or an assistant can invite." or "Only the group leader can invite."
    end
    if ns.Rolls and ns.Rolls.MemberByKey and ns.Rolls.MemberByKey(key) then
      return false, "They're already in your group."
    end
    local n = (GetNumGroupMembers and GetNumGroupMembers()) or 0
    if n >= (raid and 40 or 5) then
      return false, raid and "Your raid is full." or "Your party is full."
    end
  end
  return true
end

-- invite them to our group, by the spelling whispers reach (names can have a
-- space: "Sniffin Tootsies"); true if it was asked for
function UI.Invite(key)
  if not UI.CanInvite(key) then return false end
  local target = (ns.WhisperTarget and ns.WhisperTarget(key)) or key
  local ok, err = pcall(InviteFunction(), target)
  if not ok then ns.ReportError("invite: " .. tostring(err)); return false end
  return true
end

local function WhisperReason(key)
  if key == ns.MyKey() then return "That's you." end
  if not ns.IsOnline(key) then return "They're offline." end
  return nil
end

------------------------------------------------------------------------
-- The menu
------------------------------------------------------------------------
local function ClassOf(key)
  local r = ns.roster[key]
  local rec = ns.MemberRecord(key)
  return (rec and rec.class) or (r and r.class)
end

local function Why(reason)
  return function(tt) tt:AddLine(reason, 1, 1, 1, true) end
end

-- the items (for the tests too)
function UI.MemberMenuItems(key, extra)
  local items = {}
  items[#items + 1] = { title = true, text = UI.Colorize(ns.ShortName(key), ns.ClassColor(ClassOf(key))) }

  local noWhisper = WhisperReason(key)
  items[#items + 1] = { text = "Whisper", disabled = noWhisper ~= nil, tooltip = noWhisper and Why(noWhisper),
                        onClick = function() UI.Whisper(key) end }
  items[#items + 1] = { text = "Inspect", hint = "character panel",
                        onClick = function() if ns.Inspect then ns.Inspect.Open(key) end end }
  local canInvite, why = UI.CanInvite(key)
  if canInvite ~= nil then
    items[#items + 1] = { text = "Invite to group", disabled = not canInvite, tooltip = why and Why(why),
                          onClick = function() UI.Invite(key) end }
  end
  items[#items + 1] = { separator = true }
  items[#items + 1] = { text = "Show alts", onClick = function() if ns.Inspect then ns.Inspect.Open(key, "alts") end end }
  items[#items + 1] = { text = "Copy name", onClick = function() UI.CopyName(key) end }
  if type(extra) == "table" and #extra > 0 then
    items[#items + 1] = { separator = true }
    for _, it in ipairs(extra) do items[#items + 1] = it end
  end
  return items
end

-- right-click menu for a member; extra = the page's own items for that row
function UI.MemberMenu(key, extra)
  if not key then return end
  T.Menu(UIParent, UI.MemberMenuItems(key, extra), 180)
end

------------------------------------------------------------------------
-- Copy name
------------------------------------------------------------------------
local copy
function UI.CopyName(key)
  if not key then return end
  if not copy then
    copy = CreateFrame("Frame", "FableHubCopyFrame", UIParent)
    copy:SetSize(240, 66)
    copy:SetFrameStrata("FULLSCREEN_DIALOG")
    copy:SetClampedToScreen(true)
    copy:EnableMouse(true)
    T.Fill(copy, { 0.055, 0.047, 0.038, 0.98 })
    T.Border(copy, 0.14)
    local title = T.Text(copy, 11, T.section)
    title:SetPoint("TOPLEFT", 10, -9)
    title:SetText("COPY NAME")
    local hint = T.Text(copy, 11, 0.45)
    hint:SetPoint("TOPRIGHT", -10, -9)
    hint:SetText("Ctrl+C to copy")
    copy.hint = hint
    local edit = T.Input(copy, 220)
    edit:SetPoint("BOTTOMLEFT", 10, 10)
    copy.edit = edit
    edit:SetScript("OnEscapePressed", function() copy:Hide() end)
    edit:SetScript("OnEnterPressed", function() copy:Hide() end)
    -- read-only: typing puts the name back, selected
    edit:HookScript("OnTextChanged", function(self, user)
      if user and self:GetText() ~= copy.name then
        self:SetText(copy.name or "")
        self:HighlightText()
      end
    end)
    copy:SetScript("OnHide", function() edit:ClearFocus() end)
    if UISpecialFrames then table.insert(UISpecialFrames, "FableHubCopyFrame") end
    copy:Hide()
  end
  -- (the name as the game spells it, without a realm; "|" can't be in a name,
  -- but it's taken out in case)
  copy.name = (ns.ShortName(key):gsub("|", ""))
  copy.edit:SetText(copy.name)
  local x, y = GetCursorPosition()
  local s = UIParent:GetEffectiveScale() or 1
  if s <= 0 then s = 1 end
  copy:ClearAllPoints()
  copy:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", (x or 0) / s + 2, (y or 0) / s - 2)
  copy:Show()
  copy.edit:SetFocus()
  copy.edit:HighlightText()
  return copy
end
