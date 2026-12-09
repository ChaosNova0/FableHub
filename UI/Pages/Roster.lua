-- Roster tab (Members): every guild member with level, rank and professions.
-- Search (UI/Search.lua) opens it with panel:ShowQuery(text, key): text in
-- the page's own search box and that member's row selected (the accent bar).
-- Clicking a row selects it too; clicking it again lets go.
--
-- In the new window (UI.NEW):
--   columns  Name, Lvl, Rank, Zone, Note, Item lvl (the average their own
--            FableHub shares, Sheet.ItemLevel; blank when unknown) and Last
--            seen. Played and Attendance are off until turned on with the
--            Columns button (saved in FableHubDB.settings.listCols["roster.new"]).
--   toolbar  filter box, Online first (online members at the top whatever the
--            sort), Hide alts (characters linked as someone's alt), All ranks,
--            All classes, Filters (the old window's Online only and Has
--            FableHub) and Columns.
--   clicks   right-click opens the member menu (UI/MemberMenu.lua). While the
--            character panel (UI/Inspect.lua) is open, clicking a member shows
--            them in it (clicking theirs again closes it); its member's row
--            keeps the accent bar.
-- The old window keeps its own toggles, columns and right-click to whisper.

local _, ns = ...
local UI = ns.UI

-- secondary skills (shown in their own column)
local SECONDARY = { [185] = "Cooking", [356] = "Fishing", [129] = "First Aid", [794] = "Archaeology" }
ns.SECONDARY = SECONDARY

-- Merge the live guild roster with stored FableHub records (a character's
-- summary while its whole record is on the way: see ns.MemberRecord).
function ns.AllMembers()
  local g = ns.GuildDB()
  local stored = g and g.members or {}
  local partials = g and g.partials or {}
  local out, seen = {}, {}
  local haveRoster = next(ns.roster) ~= nil
  for _, key in ipairs(ns.rosterOrder) do
    out[#out + 1] = { key = key, roster = ns.roster[key], rec = partials[key] or stored[key] }
    seen[key] = true
  end
  local mine = ns.MyRecord()
  if mine and not seen[mine.key] then
    out[#out + 1] = { key = mine.key, rec = mine }
    seen[mine.key] = true
  end
  if not haveRoster then -- roster not loaded yet: show what we have stored
    for key, rec in pairs(stored) do
      if not seen[key] then out[#out + 1] = { key = key, rec = partials[key] or rec }; seen[key] = true end
    end
    for key, rec in pairs(partials) do
      if not seen[key] then out[#out + 1] = { key = key, rec = rec } end
    end
  end
  return out
end

-- professions of a record, split and sorted (highest skill first)
function ns.SplitProfessions(rec)
  local primary, secondary = {}, {}
  if rec and rec.profs then
    for skillLine, p in pairs(rec.profs) do
      local entry = { skillLine = skillLine, name = p.name, rank = p.rank or 0, max = p.max or 0,
                      recipes = p.recipes, scanned = p.scanned }
      if SECONDARY[skillLine] then table.insert(secondary, entry) else table.insert(primary, entry) end
    end
  end
  local bySkill = function(a, b) if a.rank == b.rank then return a.name < b.name end return a.rank > b.rank end
  table.sort(primary, bySkill)
  table.sort(secondary, bySkill)
  return primary, secondary
end

local function CountRecipes(p)
  local n = 0
  for _ in pairs(p.recipes or {}) do n = n + 1 end
  return n
end
ns.CountRecipes = CountRecipes

ns.RegisterPanel("roster", "Members", nil, function(panel)
  local T = ns.Theme
  local NEW = UI.NEW -- (the new window's toolbar and columns; the old window keeps its own)
  local filterText, onlineOnly, addonOnly = "", false, false
  local onlineFirst, hideAlts = true, false   -- (new window)
  local rankFilter, classFilter = {}, {}      -- (new window) ticked ranks (rank index) and classes
  local selectedKey, reveal = nil, false -- the chosen member, and scroll to them on the next refresh
  local hdr = UI.PageHeader(panel, "Members")

  local search = T.SearchBox(panel, NEW and 180 or 220, NEW and "Filter this list" or "Search name, zone or note",
    function(t) filterText = t; panel:Refresh() end)
  search:SetPoint("TOPLEFT", 0, 0)

  local online, addon
  local firstToggle, altsToggle, rankBtn, classBtn, filterBtn, colsBtn
  if NEW then
    firstToggle = T.Toggle(panel, "Online first", function(v) onlineFirst = v; panel:Refresh() end)
    firstToggle:SetChecked(true)
    altsToggle = T.Toggle(panel, "Hide alts", function(v) hideAlts = v; panel:Refresh() end)
    rankBtn = T.Button(panel, "All ranks", 90)
    classBtn = T.Button(panel, "All classes", 96)
    filterBtn = T.Button(panel, "Filters", 70)
    colsBtn = T.Button(panel, "Columns", 80)
  else
    online = T.Toggle(panel, "Online only", function(v) onlineOnly = v; panel:Refresh() end)
    online:SetPoint("LEFT", search, "RIGHT", 16, 0)

    addon = T.Toggle(panel, "Has FableHub", function(v) addonOnly = v; panel:Refresh() end)
    addon:SetPoint("LEFT", online, "RIGHT", 14, 0)
  end

  -- (the count sits in the page header in the new window, in the toolbar in the old one)
  local count = T.Text(panel, 11, 0.4)

  local columns
  if NEW then
    -- Played and Attendance are off until turned on with the Columns button
    columns = {
      { id = "name", title = "Name", width = 170 },
      { id = "level", title = "Lvl", width = 34, justify = "RIGHT", defaultAsc = false },
      { id = "played", title = "Played", width = 66, justify = "RIGHT", defaultAsc = false, optional = true, default = false },
      { id = "rank", title = "Rank", width = 104 },
      { id = "zone", title = "Zone", flex = true },
      { id = "note", title = "Note", flex = true },
      { id = "ilvl", title = "Item lvl", width = 58, justify = "RIGHT", defaultAsc = false },
      { id = "attend", title = "Attendance", width = 76, justify = "RIGHT", defaultAsc = false, optional = true, default = false },
      { id = "seen", title = "Last seen", width = 76, justify = "RIGHT" },
    }
  else
    columns = {
      { title = "Name", width = 170 },
      { title = "Lvl", width = 30, justify = "RIGHT", defaultAsc = false },
      { title = "Played", width = 66, justify = "RIGHT", defaultAsc = false },
      { title = "Rank", width = 110 },
      { title = "Zone", flex = true },
      { title = "Note", flex = true },
      { title = "Attend.", width = 54, justify = "RIGHT", defaultAsc = false },
      { title = "Last seen", width = 80, justify = "RIGHT" },
    }
  end
  -- (the new window's table has its own saved widths and column choices, so
  -- switching windows doesn't reset either)
  local list = UI.CreateList(panel, columns, 24, { id = UI.NEW and "roster.new" or "roster" })
  list:SetPoint("TOPLEFT", 0, -34)
  list:SetPoint("BOTTOMRIGHT", 0, 0)
  panel.list, panel.search = list, search

  local bar = UI.Toolbar(panel)
  if NEW then
    bar:Add(search, { grow = true, min = 140, max = 180 })
    bar:Add(firstToggle, { gap = 16 })
    bar:Add(altsToggle, { gap = 14 })
    bar:Add(rankBtn, { right = true })
    bar:Add(classBtn)
    bar:Add(filterBtn)
    bar:Add(colsBtn)
    count:Hide()
  else
    bar:Add(search, { grow = true, min = 140, max = 220 })
    bar:Add(online, { gap = 16 })
    bar:Add(addon, { gap = 14 })
    if UI.NEW then count:Hide() else bar:Status(count) end
  end
  bar:Below(list)

  ----------------------------------------------------------------------
  -- New window: the rank, class, filter and column menus
  ----------------------------------------------------------------------
  local lastCounts = { ranks = {}, classes = {}, online = 0, users = 0 }
  local panelSelf = panel
  local function Ticked(t) return next(t) ~= nil end

  -- a button sized to its text ("Ranks: Officer +1")
  local function FitButton(b, min)
    local fs = b:GetFontString()
    local w = fs and fs.GetStringWidth and fs:GetStringWidth() or 0
    b:SetWidth(math.max(min, math.min(180, w + 24)))
  end

  local function ButtonText(base, names)
    if #names == 0 then return base end
    if #names == 1 then return names[1] end
    return names[1] .. " +" .. (#names - 1)
  end

  local function PaintMenus()
    if not NEW then return end
    local rn = {}
    for _, rk in ipairs(lastCounts.rankOrder or {}) do if rankFilter[rk] then rn[#rn + 1] = lastCounts.rankNames[rk] end end
    rankBtn:SetText(ButtonText("All ranks", rn))
    rankBtn:SetSelected(Ticked(rankFilter))
    FitButton(rankBtn, 90)
    local cn = {}
    for _, c in ipairs(lastCounts.classOrder or {}) do if classFilter[c] then cn[#cn + 1] = c:sub(1, 1) .. c:sub(2):lower() end end
    classBtn:SetText(ButtonText("All classes", cn))
    classBtn:SetSelected(Ticked(classFilter))
    FitButton(classBtn, 96)
    local nf = (onlineOnly and 1 or 0) + (addonOnly and 1 or 0)
    filterBtn:SetText(nf > 0 and ("Filters: " .. nf) or "Filters")
    filterBtn:SetSelected(nf > 0)
    FitButton(filterBtn, 70)
  end

  local menus = {}
  if NEW then
    menus.rank = {
      title = "Rank", width = 200,
      options = function()
        local out = {}
        for _, rk in ipairs(lastCounts.rankOrder or {}) do
          out[#out + 1] = { value = rk, text = lastCounts.rankNames[rk], count = lastCounts.ranks[rk] or 0, checked = rankFilter[rk] }
        end
        return out
      end,
      onToggle = function(v) rankFilter[v] = (not rankFilter[v]) or nil; panelSelf:Refresh() end,
      onClear = function() rankFilter = {}; panelSelf:Refresh() end,
    }
    menus.class = {
      title = "Class", width = 200,
      options = function()
        local out = {}
        for _, c in ipairs(lastCounts.classOrder or {}) do
          out[#out + 1] = { value = c, text = UI.Colorize(c:sub(1, 1) .. c:sub(2):lower(), ns.ClassColor(c)),
                            count = lastCounts.classes[c] or 0, checked = classFilter[c] }
        end
        return out
      end,
      onToggle = function(v) classFilter[v] = (not classFilter[v]) or nil; panelSelf:Refresh() end,
      onClear = function() classFilter = {}; panelSelf:Refresh() end,
    }
    -- (the old window's two toggles)
    menus.filter = {
      title = "Show only", width = 200,
      options = function()
        return {
          { value = "online", text = "Online only", count = lastCounts.online, checked = onlineOnly, show = true },
          { value = "addon", text = "Has FableHub", count = lastCounts.users, checked = addonOnly, show = true },
        }
      end,
      onToggle = function(v)
        if v == "online" then onlineOnly = not onlineOnly else addonOnly = not addonOnly end
        panelSelf:Refresh()
      end,
      onClear = function() onlineOnly, addonOnly = false, false; panelSelf:Refresh() end,
    }
    menus.cols = {
      title = "Columns", width = 180, clearText = "Default columns",
      options = function()
        local out = {}
        for _, col in ipairs(columns) do
          if col.optional then out[#out + 1] = { value = col.id, text = col.title, checked = list:ColumnShown(col.id), show = true } end
        end
        return out
      end,
      onToggle = function(v) list:SetColumnShown(v, not list:ColumnShown(v)); panelSelf:Refresh() end,
      onClear = function()
        for _, col in ipairs(columns) do
          if col.optional then list:SetColumnShown(col.id, col.default ~= false) end
        end
        panelSelf:Refresh()
      end,
    }
    rankBtn:SetScript("OnClick", function(self) T.CheckMenu(self, menus.rank) end)
    classBtn:SetScript("OnClick", function(self) T.CheckMenu(self, menus.class) end)
    filterBtn:SetScript("OnClick", function(self) T.CheckMenu(self, menus.filter) end)
    colsBtn:SetScript("OnClick", function(self) T.CheckMenu(self, menus.cols) end)
    panel:HookScript("OnHide", T.CloseCheckMenu)
    panel.menus = menus -- (for the tests)
    panel.buttons = { rank = rankBtn, class = classBtn, filter = filterBtn, cols = colsBtn,
                      onlineFirst = firstToggle, hideAlts = altsToggle }

    -- the character panel's member keeps the accent bar
    ns.On("INSPECT_CHANGED", function(key)
      selectedKey = key
      if panelSelf:IsShown() then panelSelf:Refresh() end
    end)
  end

  local function Tooltip(tt, item)
    local m = item.member
    local r, rec = m.roster, m.rec
    local classFile = (rec and rec.class) or (r and r.class)
    tt:AddLine(ns.Icons.Class(classFile, 16) .. " " .. ns.ShortName(m.key), ns.ClassColor(classFile))
    if r then
      tt:AddDoubleLine(r.rank or "", r.online and ("|cff40d66eOnline|r  " .. (r.zone or "")) or "|cff999999Offline|r")
      if r.note and r.note ~= "" then tt:AddLine(r.note, 0.8, 0.8, 0.8, true) end
    end
    -- average item level, from the gear their FableHub shares (Sheet.lua)
    local ilvl = ns.Sheet and ns.Sheet.ItemLevel(m.key)
    if ilvl and ilvl > 0 then tt:AddLine(("Item level: %.1f"):format(ilvl), 0.8, 0.8, 0.8) end
    if item.attTotal and item.attTotal > 0 then
      tt:AddLine(("Attended %d of the last %d raid nights (30 days)"):format(item.attended, item.attTotal), 0.8, 0.8, 0.8)
    end
    ns.Played.AddTooltip(tt, m.key, rec, r)
    tt:AddLine(" ")
    -- their FableHub version: this session, else the last one we saw
    local g = ns.GuildDB()
    local ver = ns.present[m.key] or (g and g.addonUsers[m.key] and g.addonUsers[m.key].version)
    if rec and rec.ts and rec.ts > 0 then
      tt:AddLine("Uses FableHub" .. (ver and (" " .. ver) or "") .. ", updated " .. UI.TimeAgo(rec.ts), 0.6, 0.6, 0.6)
    else
      tt:AddLine("Not using FableHub yet", 0.6, 0.6, 0.6)
    end
    tt:AddLine(NEW and "Right-click for more" or "Right-click to whisper", 0.6, 0.6, 0.6)
  end

  -- a click on a row: the old window marks nothing; the new one marks the row,
  -- or swaps the character panel to them while it's open
  local function RowClick(it, button)
    local key = it.member.key
    if button == "RightButton" then
      if NEW then UI.MemberMenu(key)
      elseif key ~= ns.MyKey() then UI.Whisper(key) end
    elseif NEW then
      local I = ns.Inspect
      if I and I.IsOpen() then
        if I.Key() == key then I.Close() else I.Open(key) end
      else
        selectedKey = (selectedKey ~= key) and key or nil
        panel:Refresh()
      end
    end
  end

  function panel:Refresh()
    UI.SetHint(NEW and "Hover a member for details. Right-click a name for more."
      or "Hover a member for details. Right-click to whisper.")
    local g = ns.GuildDB()
    local items, users, total, onlineN = {}, 0, 0, 0
    local chosen
    local ranks, rankNames, classes = {}, {}, {}
    local A = ns.Alts
    for _, m in ipairs(ns.AllMembers()) do
      total = total + 1
      local r, rec = m.roster, m.rec
      local hasData = rec and rec.ts and rec.ts > 0
      if hasData then users = users + 1 end
      local isOnline = (r and r.online) or m.key == ns.MyKey()
      if isOnline then onlineN = onlineN + 1 end
      local zone, note = (r and r.zone) or "", (r and r.note) or ""
      local hay = (ns.ShortName(m.key) .. " " .. zone .. " " .. note):lower()
      local classFile = (rec and rec.class) or (r and r.class)
      local rankIndex = (r and r.rankIndex) or 99

      local pass = (not onlineOnly or isOnline) and (not addonOnly or hasData)
        and (filterText == "" or hay:find(filterText, 1, true))
      if NEW and pass then
        -- (counts for the rank and class menus: what the other filters leave)
        if r and r.rank then
          rankNames[rankIndex] = r.rank
          if not Ticked(classFilter) or classFilter[classFile or ""] then ranks[rankIndex] = (ranks[rankIndex] or 0) + 1 end
        end
        if classFile and (not Ticked(rankFilter) or rankFilter[rankIndex]) then
          classes[classFile] = (classes[classFile] or 0) + 1
        end
        pass = (not Ticked(rankFilter) or rankFilter[rankIndex]) and (not Ticked(classFilter) or classFilter[classFile or ""])
          and not (hideAlts and A and A.MainOf(m.key) ~= m.key)
      end

      if pass then
        local level = (r and r.level) or (rec and rec.level) or 0
        local attended, attTotal = ns.Events.AttendanceStats(m.key, 30)
        local attPct = attTotal > 0 and math.floor(attended / attTotal * 100 + 0.5) or 0
        local seenTs = isOnline and ns.Now() or (r and r.lastSeen)
          or ((g and g.addonUsers[m.key] and g.addonUsers[m.key].seen) or 0)
        local played, playedSort = ns.Played.Cell(m.key, rec, r, isOnline)
        local attText = attTotal > 0 and (attPct >= 75 and UI.Colorize(attPct .. "%", 0.4, 0.85, 0.5) or (attPct >= 50 and (attPct .. "%"))
          or UI.Colorize(attPct .. "%", 0.9, 0.5, 0.45)) or UI.Dim("-", 0.3)
        local seenText = isOnline and "|cff40d66eonline|r" or UI.Dim(seenTs > 0 and UI.TimeAgo(seenTs) or "", 0.4)
        local item = {
          member = m,
          attended = attended, attTotal = attTotal,
          selected = selectedKey ~= nil and m.key == selectedKey,
          tooltip = Tooltip,
          onClick = RowClick,
        }
        if NEW then
          local ilvl = ns.Sheet and ns.Sheet.ItemLevel(m.key)
          item.cols = {
            UI.NameCell(m.key, classFile, isOnline),
            isOnline and tostring(level) or UI.Dim(tostring(level), 0.45),
            played,
            UI.Dim(r and r.rank or "", isOnline and 0.7 or 0.4),
            UI.Dim(zone, isOnline and 0.6 or 0.35),
            UI.Dim(note, 0.5),
            ilvl and ilvl > 0 and (isOnline and ("%.1f"):format(ilvl) or UI.Dim(("%.1f"):format(ilvl), 0.6)) or "",
            attText,
            seenText,
          }
          item.sort = { ns.ShortName(m.key):lower(), level, playedSort, rankIndex, zone:lower(), note:lower(),
                        (ilvl and ilvl > 0) and ilvl or -1, attTotal > 0 and attPct or -1, isOnline and math.huge or seenTs }
          item.pinned = (onlineFirst and isOnline) and true or false
        else
          item.cols = {
            UI.NameCell(m.key, classFile, isOnline),
            isOnline and tostring(level) or UI.Dim(tostring(level), 0.45),
            played,
            UI.Dim(r and r.rank or "", isOnline and 0.7 or 0.4),
            UI.Dim(zone, isOnline and 0.6 or 0.35),
            UI.Dim(note, 0.5),
            attText,
            seenText,
          }
          item.sort = { ns.ShortName(m.key):lower(), level, playedSort, rankIndex, zone:lower(), note:lower(),
                        attTotal > 0 and attPct or -1, isOnline and math.huge or seenTs }
        end
        items[#items + 1] = item
        if item.selected then chosen = item end
      end
    end
    if NEW then
      local rankOrder, classOrder = {}, {}
      for rk in pairs(rankNames) do rankOrder[#rankOrder + 1] = rk end
      table.sort(rankOrder)
      for c in pairs(classes) do classOrder[#classOrder + 1] = c end
      for c in pairs(classFilter) do if not classes[c] then classOrder[#classOrder + 1] = c end end
      table.sort(classOrder)
      lastCounts = { ranks = ranks, rankNames = rankNames, rankOrder = rankOrder, classes = classes,
                     classOrder = classOrder, online = onlineN, users = users }
      PaintMenus()
      if T.CheckMenuOpen() then T.PaintCheckMenu() end
    end
    count:SetText(("%d shown  ·  %d of %d use FableHub"):format(#items, users, total))
    hdr:SetCount(("%d members, %d online"):format(total, onlineN)
      .. (#items < total and ("  ·  %d shown"):format(#items) or ""))
    list:SetItems(items, IsInGuild() and "No members match your filters" or "You're not in a guild")
    if reveal and chosen then list:ScrollToItem(chosen) end
    reveal = false
  end

  -- show what was searched for, with this member selected and scrolled to
  -- (the filters that could hide them are turned off)
  function panel:ShowQuery(text, key)
    text = tostring(text or "")
    onlineOnly, addonOnly = false, false
    if NEW then
      rankFilter, classFilter, hideAlts = {}, {}, false
      altsToggle:SetChecked(false)
    else
      online:SetChecked(false)
      addon:SetChecked(false)
    end
    search:SetText(text)
    filterText = text:lower()
    selectedKey, reveal = key, key ~= nil
    panel:Refresh()
  end
end, "rostergroup")
