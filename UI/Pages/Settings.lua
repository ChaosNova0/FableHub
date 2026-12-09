-- Settings: every FableHub option in one place. Opened from the cog next to the close button.
--
-- Two columns (one under the other when the window is narrow), in sections:
--   left:  Window, Chat alerts, Raids & loot, Privacy
--   right: Officer tools, Data & troubleshooting, Developer (developer
--          accounts only), then the version line
-- Officer-only controls are hidden from anyone who can't use them, rather than
-- greyed out: each row has a show() test, and panel:Refresh lays the rows out
-- again (positions worked out on every refresh), so hidden rows leave no gaps.
-- A section heading only shows when something under it does.
--   announce loot, award window, roll length -> P.CanEdit("loot")
--   guild bank request alert                 -> P.CanEdit("bankreq")
--   change log                               -> P.CanEdit() (officers)
--   Officer settings button                  -> officers (the Guild Master
--     changes things there; other officers can look)
--   everyone else sees one line: "Officer ranks: up to <rank>"
-- Every switch has hover help.

local _, ns = ...
local UI = ns.UI

ns.RegisterPanel("settings", "Settings", "Interface\\Icons\\Trade_Engineering", function(panel)
  local T, P = ns.Theme, ns.Perms
  local refreshers = {}
  UI.PageHeader(panel, "Settings")

  -- the page scrolls; when the window is narrow the right-hand column moves
  -- under the left one instead of sitting beside it
  local scroll = CreateFrame("ScrollFrame", nil, panel)
  scroll:SetAllPoints()
  local body = CreateFrame("Frame", nil, scroll)
  body:SetSize(640, 400)
  scroll:SetScrollChild(body)
  local thumb = panel:CreateTexture(nil, "OVERLAY")
  thumb:SetColorTexture(1, 1, 1, 0.18)
  thumb:SetWidth(3)
  local function ScrollTo(v)
    local max = math.max(0, (body:GetHeight() or 0) - (scroll:GetHeight() or 0))
    v = math.max(0, math.min(max, v or 0))
    scroll:SetVerticalScroll(v)
    local h = scroll:GetHeight() or 0
    if max > 0 and h > 0 then
      local th = math.max(20, h * h / (h + max))
      thumb:ClearAllPoints()
      thumb:SetPoint("TOPRIGHT", panel, "TOPRIGHT", 0, -(h - th) * v / max)
      thumb:SetHeight(th)
      thumb:Show()
    else
      thumb:Hide()
    end
  end
  scroll:EnableMouseWheel(true)
  scroll:SetScript("OnMouseWheel", function(_, delta) ScrollTo((scroll:GetVerticalScroll() or 0) - delta * 40) end)

  local function AddTip(f, title, tip)
    f.tip = tip
    f:HookScript("OnEnter", function(b)
      GameTooltip:SetOwner(b, "ANCHOR_RIGHT")
      GameTooltip:AddLine(title, 1, 1, 1)
      GameTooltip:AddLine(tip, 0.8, 0.8, 0.8, true)
      GameTooltip:Show()
    end)
    f:HookScript("OnLeave", function() GameTooltip:Hide() end)
  end

  -- A column is a list of rows: { f = frame, h = height, show = fn or nil,
  -- header = true for section headings, label = text }. Layout() places the
  -- rows that show, top to bottom.
  local function Column()
    local col = { items = {} }
    col.frame = CreateFrame("Frame", nil, body)
    col.frame:SetSize(300, 10)
    local parentFrame = col.frame
    local function Add(f, h, show, label, header)
      local it = { f = f, h = h, show = show, label = label, header = header }
      col.items[#col.items + 1] = it
      return it
    end
    function col:Header(text)
      local f = CreateFrame("Frame", nil, parentFrame)
      f:SetSize(300, 24)
      local fs = T.Text(f, 11, 0.45)
      fs:SetPoint("TOPLEFT", 0, 0)
      fs:SetText(text:upper())
      local line = f:CreateTexture(nil, "ARTWORK")
      line:SetColorTexture(1, 1, 1, 0.07)
      line:SetHeight(1)
      line:SetPoint("TOPLEFT", 0, -16)
      line:SetWidth(300)
      Add(f, 24, nil, text, true)
    end
    function col:Toggle(label, get, set, tip, show)
      local t = T.Toggle(parentFrame, label, function(v) set(v); panel:Refresh() end)
      if tip then AddTip(t, label, tip) end
      refreshers[#refreshers + 1] = function() t:SetChecked(get()) end
      Add(t, 26, show, label)
      return t
    end
    function col:Option(label, key, tip, show)
      return self:Toggle(label, function() return ns.Option(key) end, function(v) ns.SetOption(key, v) end, tip, show)
    end
    function col:Button(text, width, onClick, tip, show)
      local b = T.Button(parentFrame, text, width)
      b:SetScript("OnClick", onClick)
      if tip then AddTip(b, text, tip) end
      Add(b, 30, show, text)
      return b
    end
    function col:Note(show)
      local fs = T.Text(parentFrame, 11, 0.45)
      fs:SetWidth(300)
      fs:SetJustifyH("LEFT")
      Add(fs, 20, show, "note")
      return fs
    end
    -- any other frame, `h` tall
    function col:Row(f, h, label, show)
      Add(f, h, show, label)
      return f
    end
    function col:Layout()
      local header
      for _, it in ipairs(self.items) do
        if it.header then
          header = it
          it.on = false
        else
          it.on = (it.show == nil) or (it.show() and true or false)
          if it.on and header then header.on = true end
        end
      end
      local y = 0
      for _, it in ipairs(self.items) do
        it.f:SetShown(it.on)
        if it.on then
          if it.header and y < 0 then y = y - 10 end
          it.f:ClearAllPoints()
          it.f:SetPoint("TOPLEFT", parentFrame, "TOPLEFT", 0, y)
          it.y = y
          y = y - it.h
        else
          it.y = nil
        end
      end
      self.height = -y + 4
    end
    return col
  end

  local function LootOfficer() return P.CanEdit("loot") end
  local function Officer() return P.CanEdit() end

  ------------------------------------------------------------------------
  local L = Column()
  L:Header("Window")
  L:Toggle("Show the minimap button", function() return not (FableHubDB.settings.minimap and FableHubDB.settings.minimap.hide) end,
    function() if ns.ToggleMinimapButton then ns.ToggleMinimapButton() end end,
    "A FableHub button on the edge of the minimap: click it to open FableHub, drag it to move it around. /fhub minimap also shows or hides it.")
  L:Option("Request count on the minimap button", "minimapBadge",
    "A small number on the minimap button when there are open craft requests one of your characters can make.")
  L:Option("FableHub tab on the Guild window", "guildTab", "Adds a FableHub tab under the tabs down the right-hand side of the game's Guild & Communities window. It only shows while you're in a guild.")
  L:Option("Open on Home each session", "homeFirst", "Otherwise FableHub reopens on the page you last used.")
  L:Option("Getting started tips on Home", "homeTips", "A card on Home listing setup still to do, such as professions whose recipes haven't been shared yet.")

  -- window opacity: a slider from 50% to 100% in steps of 5
  local opRow = CreateFrame("Frame", nil, L.frame)
  opRow:SetSize(300, 26)
  local opLabel = T.Text(opRow, 12, 0.8)
  opRow.label = opLabel
  opLabel:SetPoint("TOPLEFT", 0, -3)
  local function OpacityText(n) opLabel:SetText(("Window opacity: %d%%"):format(n)) end
  local opSlider = T.Slider(opRow, 130, 50, 100, 5, function(n)
    FableHubDB.settings.opacity = n / 100
    UI.ApplyOpacity()
    OpacityText(n)
  end)
  opSlider:SetPoint("TOPLEFT", 160, -2)
  refreshers[#refreshers + 1] = function()
    local n = math.floor(UI.Opacity() * 100 + 0.5)
    opSlider:SetTo(n)
    OpacityText(n) -- (the real value: /fhub opacity allows any number)
  end
  L:Row(opRow, 30, "Window opacity")
  L:Button("Reset window size and position", 220, function()
    if ns.ResetWindow then ns.ResetWindow() end
  end)

  L:Header("Chat alerts")
  L:Option("Raid nights I haven't signed up for", "alertRaid", "A reminder when a raid night is less than 24 hours away and you haven't answered.")
  L:Option("New craft requests I can make", "alertNewRequest",
    "A chat message when a guildmate asks for something one of your characters can craft.")
  L:Option("Open craft requests at login", "alertRequestLogin",
    "When you log in, a chat message saying how many open craft requests you can make.")
  L:Option("My craft request is claimed or done", "alertMyRequest",
    "A chat message when someone takes on your craft request or marks it done. It also tells you when your guild bank request is handed over or declined.")
  L:Option("New guild bank requests", "alertBankRequest", "A chat message when a member asks for an item from the guild bank.",
    function() return P.CanEdit("bankreq") end)

  L:Header("Raids & loot")
  L:Option("Check buffs and enchants at ready checks", "readyCheckAuto", "Fills the Raids > Ready check page every time a ready check starts. Check now still works when this is off.")
  L:Option("Prio lists in item tooltips", "lootTooltip", "Adds the prio list, wishlist and who already has the item to item tooltips. Turn it off if another addon (such as Gargul) already shows them.")
  L:Option("Show roll popups", "rollPopup", "When an officer starts a roll, a small window shows the item with Main spec, Off spec and Pass buttons. Turn it off if you use another addon's roll window (such as Gargul's). Typing /roll always works. /fhub testroll shows a sample to drag into place.")

  L:Header("Privacy")
  L:Toggle("Share my time played with the guild", function() return ns.Option("sharePlayed") end,
    function(v) ns.Played.SetSharing(v) end,
    "Off by default. When on, guildmates see your total /played on the roster and, for characters under 60, level progress and XP per hour. Turning it off removes it from everyone's roster on their next sync. Your other characters update the next time you log in on them.")
  L:Toggle("Share my gear and talents with the guild", function() return ns.Option("shareSheet") end,
    function(v) ns.Sheet.SetSharing(v) end,
    "On by default. Guildmates can look at the gear you're wearing (with enchants), your talents and your average item level, even while you're offline. Turning it off removes them from guildmates' FableHub as soon as they hear about it. Your other characters update the next time you log in on them.")

  ------------------------------------------------------------------------
  local R = Column()
  R:Header("Officer tools")
  R:Button("Officer settings", 220, function() if P.CanEdit() then UI.ShowPanel("permissions") end end,
    "Which guild ranks are officers, and which ranks may use each officer feature. Only the Guild Master can change these; other officers can look.",
    Officer)
  local rankInfo = R:Note(function() return not P.CanEdit() end)
  R:Option("Announce awarded loot in raid chat", "lootAnnounce",
    "When you award an item, FableHub says who got it in raid chat (party chat in a party), with their prio or wishlist place.",
    LootOfficer)
  R:Option("Award window when I'm master looter", "awardWindow",
    "Opens FableHub's award window when you loot as master looter, with rolls, prio lists and attendance. Turn it off if your guild hands out loot with another addon, such as Gargul. Loot history is still recorded either way.",
    LootOfficer)
  local rollBtn = R:Button("Roll length", 220, function(self)
    if not P.CanEdit("loot") then return end
    local items = {}
    for _, s in ipairs(ns.Rolls.LENGTHS) do
      items[#items + 1] = { text = s .. " seconds", checked = ns.Rolls.Length() == s,
                            onClick = function() ns.Rolls.SetLength(s); panel:Refresh() end }
    end
    T.Menu(self, items, 160)
  end, nil, LootOfficer)
  R:Button("Change log", 220, function()
    if P.CanEdit() and ns.ChangeLog then ns.ChangeLog.Show() end
  end, nil, Officer)

  R:Header("Data & troubleshooting")
  R:Button("Sync with guild now", 220, function() if ns.ForceSync then ns.ForceSync() end end)
  R:Button("Rescan my character", 220, function()
    if ns.ScanAll then ns.ScanAll(true) end
    ns.Print("Rescanned your character.")
  end)
  -- the same as typing /fhub bug (Core/Diag.lua)
  R:Button("Report a problem", 220, function()
    local bug = ns.SlashHandlers and ns.SlashHandlers.bug
    if bug then bug("") end
  end, "Opens a short report about your game and FableHub (version, recent errors, what's been sent and received) to copy into Discord. The same as typing /fhub bug.")
  local confirmUntil = 0
  local clearBtn
  clearBtn = R:Button("Clear stored guild data", 220, function()
    if ns.Now() > confirmUntil then
      confirmUntil = ns.Now() + 5
      clearBtn:SetText("Click again to clear")
      C_Timer.After(5, function() panel:Refresh() end)
      return
    end
    confirmUntil = 0
    SlashCmdList.FABLEHUB("reset")
    panel:Refresh()
  end)
  local version = R:Note()
  -- Developer tools: only built on a developer account (ns.IsDeveloper)
  if ns.IsDeveloper() then
    R:Header("Developer")
    R:Toggle("Test officer mode (this computer only)", function() return P.TestMode() end, function(v)
      FableHubDB.settings.testOfficer = v and true or nil
      ns.Fire("PERMS_CHANGED")
      UI.QueueRefresh()
    end, "FableHub treats you as an officer so you can try officer features. Guildmates ignore anything you post as an officer unless your real rank is one.")
    R:Toggle("Debug messages", function() return FableHubDB.settings.debug and true or false end,
      function(v) FableHubDB.settings.debug = v and true or nil end,
      "Prints FableHub's behind-the-scenes messages in chat, for tracking down problems. It gets chatty.")
  end

  panel._columns = { L, R } -- (for the tests)

  local function Arrange()
    local w = panel:GetWidth() or 0
    if w <= 0 then return end
    local lh, rh = L.height or 10, R.height or 10
    L.frame:SetHeight(lh); R.frame:SetHeight(rh)
    L.frame:ClearAllPoints(); L.frame:SetPoint("TOPLEFT", body, "TOPLEFT", 0, 0)
    R.frame:ClearAllPoints()
    if w >= 650 then
      R.frame:SetPoint("TOPLEFT", body, "TOPLEFT", 340, 0)
      body:SetSize(w - 8, math.max(lh, rh))
    else
      R.frame:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -(lh + 10))
      body:SetSize(w - 8, lh + 10 + rh)
    end
    ScrollTo(scroll:GetVerticalScroll() or 0)
  end
  panel:SetScript("OnSizeChanged", Arrange)

  function panel:Refresh()
    UI.SetHint("Settings are saved for your whole account. Hover a switch for what it does.")
    for _, f in ipairs(refreshers) do f() end
    local names = P.RankNames()
    rankInfo:SetText("Officer ranks: up to " .. (names[P.OfficerRank()] or ("Rank " .. (P.OfficerRank() + 1))))
    rollBtn:SetText(("Roll length: %d seconds"):format(ns.Rolls.Length()))
    if ns.Now() > confirmUntil then clearBtn:SetText("Clear stored guild data") end
    version:SetText(("FableHub %s%s"):format(ns.VERSION or "", P.CanEdit() and "  ·  you're an officer" or ""))
    L:Layout()
    R:Layout()
    Arrange()
  end
end, "titlebar")

ns.On("OPTIONS_CHANGED", function() if UI.QueueRefresh then UI.QueueRefresh() end end)
