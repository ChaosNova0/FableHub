-- The new main window (the default from 1.0), built from the same pages as
-- the old one (Window.lua's page registry) and named FableHubFrame like it:
-- only one of the two is built each session (see Window.lua's header).
--
-- Layout (900x540 to start, 740x400 at the smallest):
--   title bar, 40 high: logo, guild name, the search box in the middle (300
--     wide, narrowing to 200 as the window gets down to its smallest), the
--     Settings cog and close. Drag it to move the window.
--   sidebar, 190 wide: the GUILD label, the pages, and the status text at the
--     bottom. A section's pages only show while you're on one of them;
--     clicking a closed section opens its first page. Settings and Officer
--     settings open from the cog, not the sidebar.
--   each page: its header (title and a dimmed count, UI.PageHeader) in the 32
--     pixels above it, then its toolbar and table. The hint line sits under
--     the pages, and the resize grip in the bottom-right corner.
--
-- The character panel (UI/Inspect.lua) sits on the window's side and closes
-- with it, as does an open right-click menu (T.Menu).
--
-- Nothing here is a protected frame, so the window opens and changes page in
-- combat like any other.

local _, ns = ...
local T, UI = ns.Theme, ns.UI
local W = UI._Window

local SEARCH_W, SEARCH_MIN_W = 300, 200
local CONTENT_TOP = 14 -- gap between the title bar and a page's header

function UI.BuildShell()
  local main = CreateFrame("Frame", "FableHubFrame", UIParent)
  W.Adopt(main)
  W.SetupFrame(main)
  local titleBar = W.TitleBar(main)

  -- search, in the middle of the title bar
  local box = ns.Search.CreateBox(titleBar, SEARCH_W)
  box:SetPoint("CENTER", titleBar, "CENTER", 0, 0)
  main.searchBox = box
  -- (a long guild name is cut short rather than running under the box)
  main.guildText:SetPoint("RIGHT", box, "LEFT", -12, -1)
  main.guildText:SetJustifyH("LEFT")
  main.guildText:SetWordWrap(false)
  -- 300 wide, down to 200 when the window is at its smallest (740)
  local function FitSearch(w)
    w = tonumber(w) or main:GetWidth() or 900
    box:SetWidth(math.max(SEARCH_MIN_W, math.min(SEARCH_W, math.floor(w - 540))))
  end
  main:SetScript("OnSizeChanged", function(_, w) FitSearch(w) end)
  local saved = FableHubDB.settings.window
  FitSearch(saved and saved.w or 900)

  local side, nav, navScroll = W.Sidebar(main, titleBar)
  local content = W.ContentArea(main, side, CONTENT_TOP + UI.HEADER_SPACE)

  -- sidebar entries in order: plain pages, and each section where its first
  -- page comes. entry.group = the section it belongs to (shown only while the
  -- current page is in that section).
  local panels, order, groups = UI._panels, UI._panelOrder, UI._groups
  local InGroup, FirstPanel = UI._InGroup, UI._FirstPanel
  local entries, emitted = {}, {}
  local pageNav, groupNav = {}, {}
  main.pageNav, main.groupNav = pageNav, groupNav

  local function AddGroup(g, within, depth)
    local b
    if depth == 0 then b = T.NavButton(nav, g.title, g.icon, { caret = true })
    else b = T.NavButton(nav, g.title, nil, { indent = true, caret = true }) end
    local gid = g.id
    b:SetScript("OnClick", function()
      local first = FirstPanel(gid)
      if first then UI.ShowPanel(first) end
    end)
    groupNav[gid] = b
    entries[#entries + 1] = { nav = b, group = within }
    for _, cid in ipairs(g.children) do
      if groups[cid] then
        AddGroup(groups[cid], gid, depth + 1)
      elseif panels[cid] then
        local pb = T.NavButton(nav, panels[cid].title, nil, { indent = depth == 0 and true or 2 })
        pb:SetScript("OnClick", function() UI.ShowPanel(cid) end)
        pageNav[cid] = pb
        entries[#entries + 1] = { nav = pb, group = gid }
      end
    end
  end

  for _, id in ipairs(order) do
    local p = panels[id]
    if p.group ~= "titlebar" then
      local top = p.group and groups[p.group]
      while top and top.parent and groups[top.parent] do top = groups[top.parent] end
      if top then
        if not emitted[top.id] then
          emitted[top.id] = true
          AddGroup(top, nil, 0)
        end
      else
        local b = T.NavButton(nav, p.title, p.icon)
        b:SetScript("OnClick", function() UI.ShowPanel(id) end)
        pageNav[id] = b
        entries[#entries + 1] = { nav = b }
      end
    end
  end

  local function LayoutNav(id)
    local y = 0
    for _, e in ipairs(entries) do
      local visible = not e.group or (id ~= nil and InGroup(id, e.group))
      e.nav:SetShown(visible)
      if visible then
        e.nav:ClearAllPoints()
        e.nav:SetPoint("TOPLEFT", 0, y)
        e.nav:SetPoint("TOPRIGHT", -1, y)
        e.nav.navY = -y
        y = y - (e.group and 26 or 30)
      end
    end
    nav:SetHeight(math.max(10, -y + 4))
    main.NavScrollTo(navScroll:GetVerticalScroll() or 0)
  end

  -- the sidebar for page id: its entry selected, its section open and brighter
  function main.PaintNav(id)
    for pid, b in pairs(pageNav) do b:SetSelected(pid == id) end
    for gid, b in pairs(groupNav) do
      local inside = InGroup(id, gid)
      b:SetActive(inside)
      b:SetOpen(inside)
    end
    LayoutNav(id)
    main.NavReveal(pageNav[id])
  end
  for _, b in pairs(groupNav) do b:SetOpen(false) end
  LayoutNav(nil)

  W.BuildPages(content)
  W.ResizeGrip(main)

  UI.ApplyOpacity()
  main:SetScript("OnShow", W.OnShow)
  main:SetScript("OnHide", function()
    ns.Search.Close()
    box:ClearFocus()
    if ns.Inspect then ns.Inspect.Close() end -- (the character panel closes with the window)
    if T.CloseMenu then T.CloseMenu() end -- (and so does an open member menu)
  end)
  return main
end
