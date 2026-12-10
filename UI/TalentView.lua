-- TalentView: a talent tree you can zoom and drag, used by the character
-- panel's Talents tab and its pop-out window (UI/Inspect.lua). New window only.
--
--   local view = UI.TalentView(parent, { hint = "Scroll to zoom...", titles = true, fitMax = 1.4,
--                                        onDragEnd = fn })  (fn runs whenever a drag ends)
--   view:SetTrees(trees, id)   draw these trees side by side (fits them again
--                              when id differs from the last one drawn)
--   view:ZoomBy(f)             zoom about the middle (the - and + buttons)
--   view:Fit()                 back to the whole tree in view (Reset, double-click)
--
-- A tree here: { name, points, talents = { { tier, col, max, rank, req = { tier, col },
--   spell = spell id, icon, name }, ... } }. ns.TalentView builds them:
--   TV.FromData(class, talents)  a guildmate's, from Data/Talents.lua and the rank
--                                digits their sheet carries (Features/Sheet.lua).
--                                nil (the caller shows points per tree instead)
--                                when the class isn't in the data, the data
--                                doesn't match the game for our own class, or
--                                the digits don't fit the data: more than
--                                MAX_TREES trees or MAX_CELLS digits, anything
--                                but 0-5, a rank on a spot with no talent, a
--                                rank above the talent's most.
--   TV.Live()                    our own, straight from the game (read by
--                                Features/Talents.lua): exact even when the data
--                                is out of date. On older clients each talent
--                                keeps its tab and index (for
--                                GameTooltip:SetTalent); on Forever it has its
--                                spell instead, and the tree's points are the
--                                game's (talents Talents.lua couldn't place
--                                aren't drawn, but count).
--   TV.SelfCheck()               compares our own class's trees in the game with
--                                Data/Talents.lua (once, 15 seconds after login,
--                                or when first needed). A difference is told
--                                once (ns.Debug) and shown in /fhub bug
--                                (TV.CheckText); other characters of our class
--                                then show points per tree. On Forever only
--                                the talents Talents.lua found by spell are
--                                compared spot by spot (their max ranks);
--                                talents it placed by position, or couldn't
--                                place, only count: a tree with more or fewer
--                                talents than the data is a difference. (A
--                                talent placed by position on a wrong spot is
--                                a reading problem, not the data's, and
--                                shows in /fhub bug's talents line.)
--
-- Layout: talents sit on a 4 x 7 grid (52 apart across, 46 down, 32 icons).
-- Borders: grey no points, green some, gold all; an n/m badge on each.
-- Lines join a talent to the one it needs (gold once that one is full, else
-- faint), straight down, sideways within a tier, or across then down.
-- Hovering a talent shows the game's own tooltip: for our own character the
-- talent itself (GameTooltip:SetTalent, right even when Data/Talents.lua is
-- out of date), otherwise its spell (GameTooltip:SetSpellByID), and its name
-- alone if neither can be shown. Then our own lines: "Rank n/m" (on Forever
-- every rank shares one spell, so the rank comes from us), and what's still
-- needed ("Requires 25 points in Restoration Talents", "Requires 5 points in
-- <talent>").
--
-- Zoom and drag: the mouse wheel zooms 0.6x to 3x towards the cursor; drag to
-- move (OnUpdate runs only while dragging, and the drag ends by itself if the
-- button was let go somewhere the game didn't see, e.g. after alt-tab);
-- double-click fits it again. At least KEEP pixels of the trees always stay in
-- view. All drawing is pooled.
-- The view clips its trees, but clipping may only stop drawing, not the
-- mouse: a talent shows its tooltip or starts a drag only while the view
-- itself is under the mouse, and talents that a zoom or drag puts fully
-- outside the view are hidden.
-- Nothing here is a protected frame.

local _, ns = ...
local T, UI = ns.Theme, ns.UI
local TV = {}
ns.TalentView = TV

TV.MIN_ZOOM, TV.MAX_ZOOM = 0.6, 3
TV.WHEEL_STEP = 1.15    -- one wheel notch
TV.BUTTON_STEP = 1.25   -- the - and + buttons
TV.MAX_TREES = 4
TV.COLUMNS, TV.TIERS = 4, 7
-- (28 spots, the grid drawn here, while Features/Sheet.lua accepts 40 digits
-- a tree on the wire. That's on purpose: longer strings (a newer client, a
-- layout with more rows) are still shared, and fall back to points per tree
-- here. Don't make one match the other.)
TV.MAX_CELLS = TV.COLUMNS * TV.TIERS -- 28
TV.MAX_RANK = 5
TV.KEEP = 40            -- pixels of the trees that always stay in view
TV.DOUBLE_CLICK = 0.35  -- seconds between two clicks that make a double-click

local ICON, CELL_X, CELL_Y, MARGIN = 32, 52, 46, 18
TV.TREE_W = 2 * MARGIN + (TV.COLUMNS - 1) * CELL_X + ICON -- 224
TV.TREE_H = 2 * MARGIN + (TV.TIERS - 1) * CELL_Y + ICON   -- 344
local TITLE_H, TREE_GAP, PAD = 18, 30, 10
local LINE = 2

local GREY, GREEN, GOLD = { 1, 1, 1, 0.18 }, { 0.12, 1, 0, 0.8 }, { 1, 0.82, 0, 0.9 }
local BADGE_DIM, BADGE_GREEN, BADGE_GOLD = { 1, 1, 1, 0.45 }, { 0.12, 1, 0, 1 }, { 1, 0.82, 0, 1 }
local LINE_ON, LINE_OFF = { 1, 0.82, 0, 0.55 }, { 1, 1, 1, 0.15 }
local QUESTION = "Interface\\Icons\\INV_Misc_QuestionMark"

local floor, min, max = math.floor, math.min, math.max

local function Clamp(v, lo, hi) return max(lo, min(hi, v)) end

local function SafeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f = pcall(fn, ...)
  if ok then return a, b, c, d, e, f end
  return nil
end

-- the grid spot (1-28) of a tier and column, nil when off the grid
local function Cell(tier, col)
  tier, col = tonumber(tier), tonumber(col)
  if not (tier and col) or tier % 1 ~= 0 or col % 1 ~= 0 then return nil end
  if tier < 1 or tier > TV.TIERS or col < 1 or col > TV.COLUMNS then return nil end
  return (tier - 1) * TV.COLUMNS + col
end
TV.Cell = Cell

local function MyClass()
  local _, classFile = SafeCall(UnitClass, "player")
  return classFile
end

local function SpellName(id)
  if not id then return nil end
  if C_Spell and C_Spell.GetSpellName then return SafeCall(C_Spell.GetSpellName, id) end
  if GetSpellInfo then return (SafeCall(GetSpellInfo, id)) end
end

local function SpellIcon(id)
  if not id then return nil end
  return SafeCall((C_Spell and C_Spell.GetSpellTexture) or GetSpellTexture, id)
end

------------------------------------------------------------------------
-- The trees: from the data (guildmates) or the game (ourselves)
------------------------------------------------------------------------
-- rank digits per tree, checked: { "0532...", ... } -> { { [cell] = rank }, ... }
-- (only spots with points), nil when anything is off
function TV.ParseRanks(list)
  if type(list) ~= "table" then return nil end
  local n = 0
  for k in pairs(list) do
    if type(k) ~= "number" or k < 1 or k > TV.MAX_TREES or k % 1 ~= 0 then return nil end
    if k > n then n = k end
  end
  local out = {}
  for i = 1, n do
    local s = list[i]
    if type(s) ~= "string" or #s > TV.MAX_CELLS or not s:find("^[0-5]*$") then return nil end
    local ranks = {}
    for c = 1, #s do
      local v = s:byte(c) - 48
      if v > 0 then ranks[c] = v end
    end
    out[i] = ranks
  end
  return out
end

-- our own class's trees as the game has them: { [tab] = { [cell] = max } },
-- nil when the game doesn't say (yet); and per tree, how many talents the
-- game has in it (placed or not) and which cells Talents.lua found by spell
-- ({ [tab] = { [cell] = true } }, Forever only: nil on older clients)
local function LiveLayout()
  local all = ns.Talents and ns.Talents.Read()
  if not all then return nil end
  local n = min(#all, TV.MAX_TREES)
  local out, total, bySpell, any = {}, {}, nil, false
  for tab = 1, n do
    local cells, spelled = {}, {}
    local list = all[tab].talents
    local count = 0
    for i = 1, min(#list, 60) do
      local t = list[i]
      local cell = Cell(t.tier, t.col)
      local most = tonumber(t.max)
      if cell and most then cells[cell] = most; any = true; count = count + 1 end
      if t.how then
        bySpell = bySpell or {}
        if t.how == "spell" and cell then spelled[cell] = true end
      end
    end
    out[tab] = cells
    total[tab] = count + (tonumber(all[tab].unplaced) or 0)
    if bySpell then bySpell[tab] = spelled end
  end
  if not any then return nil end
  if bySpell then for tab = 1, n do bySpell[tab] = bySpell[tab] or {} end end
  return out, total, bySpell
end

local checked, checkText -- nil = not checked yet; true = the data matches; false = it doesn't
TV._ResetCheck = function() -- (for the tests)
  checked, checkText = nil, nil
  if ns.Talents then ns.Talents.Invalidate() end
end

-- Does Data/Talents.lua match the game for our own class? true / false, or
-- nil when the game can't say yet. Worked out once; a difference is told once.
function TV.SelfCheck()
  if checked ~= nil then return checked end
  local cls = MyClass()
  local live, total, bySpell
  if cls then live, total, bySpell = LiveLayout() end
  if not live then return nil end
  local data = ns.TalentData and ns.TalentData[cls]
  local diff
  if type(data) ~= "table" then
    diff = "no layout for " .. cls
  elseif #data ~= #live then
    diff = ("%d trees in the data, %d in the game"):format(#data, #live)
  else
    for tab = 1, #live do
      local want, wanted = {}, 0
      for _, d in ipairs(data[tab].talents or {}) do
        local cell = Cell(d.tier, d.col)
        if cell then want[cell] = d.max; wanted = wanted + 1 end
      end
      for cell = 1, TV.MAX_CELLS do
        local a, b = want[cell], live[tab][cell]
        -- (Forever: only talents found by spell say anything about a spot)
        if a ~= b and (not bySpell or bySpell[tab][cell]) then
          local tier, col = floor((cell - 1) / TV.COLUMNS) + 1, (cell - 1) % TV.COLUMNS + 1
          diff = ("tree %d, tier %d column %d: %s in the data, %s in the game"):format(tab, tier, col,
            a and (a .. " ranks") or "nothing", b and (b .. " ranks") or "nothing")
          break
        end
      end
      if diff then break end
      if bySpell and total[tab] ~= wanted then
        diff = ("tree %d: %d talents in the data, %d in the game"):format(tab, wanted, total[tab])
        break
      end
    end
  end
  checked = diff == nil
  if diff then
    checkText = ("differs from the game for %s (%s)"):format(cls, diff)
    ns.Debug("talent data " .. checkText)
  else
    checkText = "matches the game for " .. cls
  end
  return checked
end

-- for /fhub bug
function TV.CheckText()
  local ok = SafeCall(TV.SelfCheck)
  if ok == nil then return "not checked yet (the game hasn't said your talents)" end
  return checkText or "?"
end

ns.On("LOGIN", function()
  C_Timer.After(15, function()
    local ok, err = pcall(TV.SelfCheck)
    if not ok then ns.ReportError("talent check: " .. tostring(err)) end
  end)
end)

-- A guildmate's trees, drawn from the data and the rank digits their sheet
-- carries; nil, why when they can't be (see the header)
function TV.FromData(classFile, talents)
  local data = type(classFile) == "string" and ns.TalentData and ns.TalentData[classFile]
  if type(data) ~= "table" then return nil, "class" end
  if classFile == MyClass() and TV.SelfCheck() == false then return nil, "mismatch" end
  local ranks = TV.ParseRanks(talents)
  if not ranks then return nil, "invalid" end
  for i = #data + 1, #ranks do
    if next(ranks[i]) then return nil, "fit" end
  end
  local trees = {}
  for t = 1, min(#data, TV.MAX_TREES) do
    local tree = data[t]
    local r = ranks[t] or {}
    local out = { name = tree.name, points = 0, talents = {} }
    local used = {}
    for _, d in ipairs(tree.talents or {}) do
      local cell = Cell(d.tier, d.col)
      if cell and not used[cell] and type(d.max) == "number" then
        local rank = r[cell] or 0
        if rank > d.max then return nil, "fit" end
        used[cell] = true
        out.points = out.points + rank
        local spells = type(d.spells) == "table" and d.spells or {}
        out.talents[#out.talents + 1] = {
          tier = d.tier, col = d.col, max = d.max, rank = rank,
          spell = spells[max(1, rank)] or spells[1],
          req = type(d.req) == "table" and Cell(d.req[1], d.req[2]) and { d.req[1], d.req[2] } or nil,
        }
      end
    end
    for cell in pairs(r) do
      if not used[cell] then return nil, "fit" end
    end
    trees[t] = out
  end
  return trees
end

-- Our own trees, exact, from the game (Features/Talents.lua); nil when it
-- can't say. The line to the talent it needs comes from the data, where the
-- data has the same talent in that spot; so does the spell, when the game
-- didn't give one.
function TV.Live()
  local all = ns.Talents and ns.Talents.Read()
  if not all then return nil end
  local n = min(#all, TV.MAX_TREES)
  if n == 0 then return nil end
  local forever = ns.Talents.Source() == "forever"
  local data = ns.TalentData and ns.TalentData[MyClass() or ""]
  local trees, any = {}, false
  for tab = 1, n do
    local dtree = data and data[tab]
    local out = { name = all[tab].name or (dtree and dtree.name) or ("Tree " .. tab),
                  points = 0, talents = {} }
    local byCell = {}
    for _, d in ipairs(dtree and dtree.talents or {}) do
      local cell = Cell(d.tier, d.col)
      if cell then byCell[cell] = d end
    end
    local used = {}
    local list = all[tab].talents
    for i = 1, min(#list, 60) do
      local t = list[i]
      local tier, col = t.tier, t.col
      local cell = Cell(tier, col)
      local most = tonumber(t.max)
      if cell and not used[cell] and most and most >= 1 then
        used[cell] = true
        any = true
        local rank = Clamp(floor(tonumber(t.rank) or 0), 0, most)
        local d = byCell[cell]
        local same = d and d.max == most
        local spells = same and type(d.spells) == "table" and d.spells or nil
        out.points = out.points + rank
        out.talents[#out.talents + 1] = {
          tier = tonumber(tier), col = tonumber(col), max = most, rank = rank, tab = t.tab, index = t.index,
          name = type(t.name) == "string" and t.name or nil,
          icon = t.icon,
          spell = t.spell or (spells and (spells[max(1, rank)] or spells[1])) or nil,
          req = same and type(d.req) == "table" and Cell(d.req[1], d.req[2]) and { d.req[1], d.req[2] } or nil,
        }
      end
    end
    -- (Forever: the game's own count, which includes talents we couldn't place)
    if forever then out.points = max(out.points, tonumber(all[tab].points) or 0) end
    trees[tab] = out
  end
  return any and trees or nil
end

------------------------------------------------------------------------
-- Zoom and pan maths (st = { z = zoom, x, y = where the trees' top-left
-- corner sits in the view, in the view's own units })
------------------------------------------------------------------------
-- the whole of a cw x ch canvas in a vw x vh view, centred (at most fitMax)
function TV.FitState(cw, ch, vw, vh, fitMax)
  local z = min(vw / cw, vh / ch, fitMax or 1) * 0.96
  z = Clamp(z, TV.MIN_ZOOM, TV.MAX_ZOOM)
  return { z = z, x = (vw - cw * z) / 2, y = (vh - ch * z) / 2 }
end

-- zoom by factor, keeping the point under (cx, cy) where it is
function TV.ZoomAt(st, factor, cx, cy)
  local nz = Clamp(st.z * factor, TV.MIN_ZOOM, TV.MAX_ZOOM)
  local k = nz / st.z
  st.x = cx - (cx - st.x) * k
  st.y = cy - (cy - st.y) * k
  st.z = nz
  return st
end

-- keep at least KEEP pixels of the canvas in view
function TV.ClampState(st, cw, ch, vw, vh)
  local kw, kh = min(TV.KEEP, cw * st.z), min(TV.KEEP, ch * st.z)
  st.x = Clamp(st.x, kw - cw * st.z, max(kw - cw * st.z, vw - kw))
  st.y = Clamp(st.y, kh - ch * st.z, max(kh - ch * st.z, vh - kh))
  return st
end

-- where a talent's icon sits in its tree (top-left corner)
function TV.IconPos(tier, col)
  return MARGIN + (col - 1) * CELL_X, MARGIN + (tier - 1) * CELL_Y
end

-- the straight pieces of the line from the talent at (rt, rc) to the one at
-- (t, c): { { x, y, w, h }, ... } in tree units
function TV.LinePieces(rt, rc, t, c)
  local ax, ay = TV.IconPos(rt, rc)
  local bx, by = TV.IconPos(t, c)
  local half = ICON / 2 - LINE / 2
  if rt == t then
    -- sideways within a tier
    local left, right = min(ax, bx) + ICON + 1, max(ax, bx) - 1
    return { { left, ay + half, max(1, right - left), LINE } }
  end
  if rc == c then
    -- straight down
    return { { ax + half, ay + ICON + 1, LINE, max(1, by - 1 - (ay + ICON + 1)) } }
  end
  -- across at the needed talent's height, then down
  local x1 = bx > ax and ax + ICON + 1 or bx + half
  local x2 = bx > ax and bx + half + LINE or ax - 1
  return {
    { x1, ay + half, max(1, x2 - x1), LINE },
    { bx + half, ay + half, LINE, max(1, by - 1 - (ay + half)) },
  }
end

------------------------------------------------------------------------
-- The canvas
------------------------------------------------------------------------
local function Tooltip(btn)
  local tal, tree = btn.tal, btn.tree
  if not tal then return end
  local tt = GameTooltip
  tt:SetOwner(btn, "ANCHOR_RIGHT")
  local shown = false
  -- (our own: the game's tooltip for the talent itself)
  if tal.tab and tal.index and tt.SetTalent then
    shown = pcall(tt.SetTalent, tt, tal.tab, tal.index) and true or false
    if shown and tt.NumLines and (SafeCall(tt.NumLines, tt) or 1) == 0 then shown = false end
  end
  if not shown and tal.spell and tt.SetSpellByID then
    shown = pcall(tt.SetSpellByID, tt, tal.spell) and true or false
    if shown and tt.NumLines and (SafeCall(tt.NumLines, tt) or 1) == 0 then shown = false end
  end
  if not shown then tt:AddLine(tal.name or SpellName(tal.spell) or "Talent", 1, 1, 1) end
  tt:AddLine(("Rank %d/%d"):format(tal.rank, tal.max), 1, 1, 1)
  local need = (tal.tier - 1) * 5
  if (tree.points or 0) < need then
    tt:AddLine(("Requires %d points in %s Talents"):format(need, tostring(tree.name or "")), 1, 0.25, 0.25)
  end
  local req = tal.req and tree.byCell and tree.byCell[Cell(tal.req[1], tal.req[2])]
  if req and req.rank < req.max then
    local name = req.name or SpellName(req.spell) or "the talent above"
    tt:AddLine(("Requires %d point%s in %s"):format(req.max, req.max == 1 and "" or "s", name), 1, 0.25, 0.25)
  end
  tt:Show()
end
TV._Tooltip = Tooltip -- (for the tests)

function UI.TalentView(parent, opts)
  opts = opts or {}
  local view = CreateFrame("Frame", nil, parent)
  if view.SetClipsChildren then view:SetClipsChildren(true) end
  view:EnableMouse(true)
  view:EnableMouseWheel(true)
  T.Fill(view, { 0, 0, 0, 0.35 })
  local ar, ag, ab = T.Accent()
  view.tint = T.Fill(view, { ar, ag, ab, 0.05 })
  T.Border(view, T.border)

  local canvas = CreateFrame("Frame", nil, view)
  canvas:SetPoint("TOPLEFT")
  canvas:SetSize(TV.TREE_W, TV.TREE_H)
  view.canvas = canvas
  view.st = { z = 1, x = 0, y = 0 }
  view.cw, view.ch = TV.TREE_W, TV.TREE_H

  -- the hint sits above the trees
  if opts.hint then
    local over = CreateFrame("Frame", nil, view)
    over:SetAllPoints()
    over:SetFrameLevel((canvas:GetFrameLevel() or 1) + 20)
    view.hint = T.Text(over, 10, 0.3)
    view.hint:SetPoint("BOTTOMLEFT", 6, 4)
    view.hint:SetText(opts.hint)
  end

  local buttons, lines, titles = {}, {}, {}
  view.buttons, view.lines, view.titles = buttons, lines, titles -- (for the tests)

  local function Size()
    local w, h = view:GetWidth() or 0, view:GetHeight() or 0
    return w, h
  end

  -- hide talents fully outside the view (with room for the badge), show the
  -- rest; only the ones that change are touched
  local function Cull()
    local w, h = Size()
    if w <= 0 or h <= 0 then return end
    local st = view.st
    local z = st.z
    local lo, hi = -(ICON + 8) * z, 8 * z
    for i = 1, view.nb or 0 do
      local b = buttons[i]
      local x, y = st.x + b.cx * z, st.y + b.cy * z
      local out = x <= lo or y <= lo or x >= w + hi or y >= h + hi
      if out ~= b.out then
        b.out = out
        b:SetShown(not out)
      end
    end
  end

  local function Apply()
    local st = view.st
    canvas:SetScale(st.z)
    canvas:ClearAllPoints()
    -- (a scaled frame's offsets are in its own, scaled, units)
    canvas:SetPoint("TOPLEFT", view, "TOPLEFT", st.x / st.z, -st.y / st.z)
    Cull()
  end
  view.Apply = Apply

  function view:Fit()
    local w, h = Size()
    if w <= 0 or h <= 0 then self.pendingFit = true; return end
    self.pendingFit = nil
    self.st = TV.FitState(self.cw, self.ch, w, h, opts.fitMax)
    Apply()
  end

  function view:ZoomAt(factor, cx, cy)
    local w, h = Size()
    TV.ZoomAt(self.st, factor, cx, cy)
    TV.ClampState(self.st, self.cw, self.ch, w, h)
    Apply()
  end

  function view:ZoomBy(factor)
    local w, h = Size()
    self:ZoomAt(factor, w / 2, h / 2)
  end

  function view:PanTo(x, y)
    local w, h = Size()
    self.st.x, self.st.y = x, y
    TV.ClampState(self.st, self.cw, self.ch, w, h)
    Apply()
  end

  -- the cursor in the view's units (from its top-left), nil when unknown
  local function Cursor()
    local x, y = GetCursorPosition()
    local s = view:GetEffectiveScale() or 1
    local left, top = view:GetLeft(), view:GetTop()
    if not (x and y and left and top and s > 0) then return nil end
    return x / s - left, top - y / s
  end

  view:SetScript("OnMouseWheel", function(self, delta)
    local cx, cy = Cursor()
    if not cx then
      local w, h = Size()
      cx, cy = w / 2, h / 2
    end
    self:ZoomAt(delta > 0 and TV.WHEEL_STEP or 1 / TV.WHEEL_STEP, cx, cy)
  end)

  -- dragging: OnUpdate only while the button is held
  local drag, lastClick
  -- the trees follow the cursor
  local function Follow()
    if not drag then return end
    local x, y = GetCursorPosition()
    local s = view:GetEffectiveScale() or 1
    if not (x and y) or s <= 0 then return end
    local dx, dy = (x - drag.cx) / s, (drag.cy - y) / s
    if math.abs(dx) + math.abs(dy) > 3 then drag.moved = true end
    view:PanTo(drag.x + dx, drag.y + dy)
  end
  local function OnUpdate()
    if not drag then return end
    -- (the button came up where the game didn't see it, e.g. alt-tab)
    if IsMouseButtonDown and not IsMouseButtonDown("LeftButton") then view:StopDrag(true) return end
    Follow()
  end
  function view:StartDrag()
    local x, y = GetCursorPosition()
    drag = { cx = x or 0, cy = y or 0, x = self.st.x, y = self.st.y }
    self:SetScript("OnUpdate", OnUpdate)
  end
  function view:StopDrag(cancel)
    if not drag then return end
    if not cancel then Follow() end
    local moved = drag.moved
    drag = nil
    self:SetScript("OnUpdate", nil)
    if cancel or moved then
      lastClick = nil
    else
      -- (a click without moving: the second within DOUBLE_CLICK fits it again)
      local now = GetTime()
      if lastClick and now - lastClick <= TV.DOUBLE_CLICK then
        lastClick = nil
        self:Fit()
      else
        lastClick = now
      end
    end
    if opts.onDragEnd then
      local ok, err = pcall(opts.onDragEnd)
      if not ok then ns.ReportError("talent view: " .. tostring(err)) end
    end
  end
  function view:Dragging() return drag ~= nil end
  view:SetScript("OnMouseDown", function(self, button) if button == "LeftButton" then self:StartDrag() end end)
  view:SetScript("OnMouseUp", function(self, button) if button == "LeftButton" then self:StopDrag() end end)
  view:SetScript("OnHide", function(self) self:StopDrag(true) end)
  view:SetScript("OnSizeChanged", function(self)
    if self.pendingFit then self:Fit() end
  end)

  -- pooled pieces
  local function Button(i)
    local b = buttons[i]
    if b then return b end
    b = CreateFrame("Button", nil, canvas)
    b:SetSize(ICON, ICON)
    T.Fill(b, { 0.07, 0.07, 0.07, 1 })
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetPoint("TOPLEFT", 1, -1)
    b.icon:SetPoint("BOTTOMRIGHT", -1, 1)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    T.Border(b, GREY[4], "OVERLAY")
    local badge = CreateFrame("Frame", nil, b)
    badge:SetSize(20, 12)
    badge:SetPoint("BOTTOMRIGHT", 6, -6)
    T.Fill(badge, { 0, 0, 0, 1 })
    T.Border(badge, 0.2)
    badge.text = T.Text(badge, 9, 1)
    badge.text:SetPoint("CENTER", 0, 0)
    b.badge = badge
    -- (only while the view itself is under the mouse: a talent clipped out of
    -- sight may still get the mouse)
    b:SetScript("OnEnter", function(self) if UI.IsMouseOver(view) then Tooltip(self) end end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- (a drag that starts on a talent still moves the trees)
    b:SetScript("OnMouseDown", function(_, button)
      if button == "LeftButton" and UI.IsMouseOver(view) then view:StartDrag() end
    end)
    b:SetScript("OnMouseUp", function(_, button) if button == "LeftButton" then view:StopDrag() end end)
    buttons[i] = b
    return b
  end

  local function Line(i)
    local l = lines[i]
    if l then return l end
    l = canvas:CreateTexture(nil, "ARTWORK")
    lines[i] = l
    return l
  end

  local function Title(i)
    local t = titles[i]
    if t then return t end
    t = T.Text(canvas, 12, T.section)
    t:SetJustifyH("CENTER")
    t:SetWordWrap(false)
    titles[i] = t
    return t
  end

  local function Paint(b, tal)
    local tex = tal.icon or SpellIcon(tal.spell)
    b.icon:SetTexture(tex or QUESTION)
    local c, bc
    if tal.rank <= 0 then c, bc = GREY, BADGE_DIM
    elseif tal.rank >= tal.max then c, bc = GOLD, BADGE_GOLD
    else c, bc = GREEN, BADGE_GREEN end
    b:SetBorderColor(c[1], c[2], c[3], c[4])
    b.state = (c == GREY and "none") or (c == GOLD and "full") or "some"
    if b.icon.SetDesaturated then b.icon:SetDesaturated(tal.rank <= 0) end
    local v = tal.rank <= 0 and 0.55 or 1
    b.icon:SetVertexColor(v, v, v, 1)
    b.badge.text:SetText(("%d/%d"):format(tal.rank, tal.max))
    b.badge.text:SetTextColor(bc[1], bc[2], bc[3], bc[4])
  end

  -- draw these trees side by side; id: refit when it changes
  function view:SetTrees(trees, id)
    trees = trees or {}
    self.trees = trees
    local n = math.max(1, #trees)
    local titleH = opts.titles and TITLE_H or 0
    self.cw = 2 * PAD + n * TV.TREE_W + (n - 1) * TREE_GAP
    self.ch = 2 * PAD + titleH + TV.TREE_H
    canvas:SetSize(self.cw, self.ch)
    local nb, nl, nt = 0, 0, 0
    for t, tree in ipairs(trees) do
      local ox, oy = PAD + (t - 1) * (TV.TREE_W + TREE_GAP), PAD + titleH
      tree.byCell = {}
      for _, tal in ipairs(tree.talents or {}) do
        local cell = Cell(tal.tier, tal.col)
        if cell then tree.byCell[cell] = tal end
      end
      if opts.titles then
        nt = nt + 1
        local fs = Title(nt)
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", canvas, "TOPLEFT", ox, -PAD)
        fs:SetWidth(TV.TREE_W)
        fs:SetText(tostring(tree.name or ""):upper() .. "  |cffffffff" .. tostring(tree.points or 0) .. "|r")
        fs:Show()
      end
      -- lines first (under the icons)
      for _, tal in ipairs(tree.talents or {}) do
        local from = tal.req and tree.byCell[Cell(tal.req[1], tal.req[2])]
        if from then
          local c = (from.rank >= from.max) and LINE_ON or LINE_OFF
          for _, p in ipairs(TV.LinePieces(from.tier, from.col, tal.tier, tal.col)) do
            nl = nl + 1
            local l = Line(nl)
            l:ClearAllPoints()
            l:SetPoint("TOPLEFT", canvas, "TOPLEFT", ox + p[1], -(oy + p[2]))
            l:SetSize(p[3], p[4])
            l:SetColorTexture(c[1], c[2], c[3], c[4])
            l.geo, l.on = { tree = t, x = p[1], y = p[2], w = p[3], h = p[4] }, c == LINE_ON
            l:Show()
          end
        end
      end
      for _, tal in ipairs(tree.talents or {}) do
        nb = nb + 1
        local b = Button(nb)
        local x, y = TV.IconPos(tal.tier, tal.col)
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", canvas, "TOPLEFT", ox + x, -(oy + y))
        b.cx, b.cy = ox + x, oy + y
        b.tal, b.tree = tal, tree
        Paint(b, tal)
        b:Show()
        b.out = false
      end
    end
    self.nb = nb
    for i = nb + 1, #buttons do buttons[i]:Hide(); buttons[i].tal, buttons[i].tree = nil, nil end
    for i = nl + 1, #lines do lines[i]:Hide(); lines[i].geo = nil end
    for i = nt + 1, #titles do titles[i]:Hide() end
    if id ~= self.id or self.pendingFit then
      self.id = id
      self:Fit()
    else
      local w, h = Size()
      TV.ClampState(self.st, self.cw, self.ch, w, h)
      Apply()
    end
  end

  Apply()
  return view
end
