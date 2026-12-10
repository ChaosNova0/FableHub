-- Talents: the one place that reads our own character's talents from the game.
-- Scan.lua (spec and points in the guild record), Sheet.lua (the talents in
-- the character sheet), UI/TalentView.lua (our own tree, and the check of
-- Data/Talents.lua) and UI/Inspect.lua (tree names) all go through here.
--
--   ns.Talents.Read()   our talents now (the active spec), or nil while the
--                       game can't say yet. Don't change the tables it returns
--                       (they're kept and handed out again).
--   ns.Talents.Source() "forever", "old" or nil (no talent functions answer)
--   ns.Talents.Info()   how the last read went (for /fhub bug, Status())
--   ns.Talents.Status() the /fhub bug line
--
-- What Read() gives:
--   trees[tab] = { name, points, unplaced, talents = { talent, ... }, spells }
--     tab       1-3 (at most 4), in the game's order (orderIndex on Forever,
--               GetTalentTabInfo's order on older clients; Data/Talents.lua
--               uses the same order)
--     points    points spent in the tree
--     unplaced  (Forever only) talents of this tree we couldn't put on the
--               grid: their ranks count in points, but not in the talents list
--     spells    (Forever only) the spell ids of every talent learnt in this
--               tree, placed or not (Scan.lua: raid buffs from talents)
--   talent = { tier, col, rank, max, spell, name, icon, node, how, tab, index }
--     tier 1-10 and col 1-4 on the tree's grid, rank (what's learnt) of max
--     spell     the talent's spell id (Forever), else nil
--     name, icon, tab, index   the old talent functions only (GetTalentInfo)
--     node      the Forever trait node id
--     how       "spell" (found in Data/Talents.lua) or "position" (worked
--               out from where the game puts it), Forever only
--
-- Two ways to read, tried in this order:
-- 1. Forever (confirmed in game): the old talent functions (GetNumTalentTabs,
--    GetTalentTabInfo, GetNumTalents, GetTalentInfo) don't exist. Talents live
--    in the retail "traits" system: C_ClassTalents.GetActiveConfigID() gives a
--    config, C_Traits.GetConfigInfo(config).treeIDs holds ONE tree, and that
--    one tree holds all three classic trees (C_Traits.GetTreeNodes gave 50
--    nodes for one character). C_Traits.GetNodeInfo(config, node) gives posX,
--    posY, maxRanks, ranksPurchased, activeRank, currentRank and isVisible
--    (all confirmed). Also confirmed in game (a level 60 shaman, 32/11/8),
--    but still guarded, see the fallbacks:
--      - C_Traits.GetGroupDisplayInfoByTreeID(tree): one group per classic
--        tree, { groupID, displayName, orderIndex }, orderIndex counting from
--        0 in the game's tree order (Elemental 0, Enhancement 1, Restoration
--        2). A node's groupIDs lists its tree's group among others (one gave
--        "11364,11362", 11362 being Restoration): we take the display group.
--      - C_Traits.GetEntryInfo(config, node.entryIDs[1]).definitionID, then
--        C_Traits.GetDefinitionInfo(definition).spellID: the talent's spell
--        (408521, in Data/Talents.lua's Restoration tree, as its group said).
--      - C_Traits.GetGroupCurrencyInfo(config, { groupIDs }): points spent
--        per group (entries { traitNodeGroupID, currencyInfos = { { spent } } }).
--        A group with nothing spent may be missing (not seen yet).
--    Assumed from other Forever addons, not yet confirmed by us:
--      - C_Traits.ConfigHasStagedChanges(config): picks made in the talent
--        window but not learnt yet.
--      - node.entryIDsWithCommittedRanks: the entries with learnt ranks.
--    Rules:
--      - Not ready (no config, no tree, no nodes, no visible node) = nil, never
--        "no talents". The game may only fill this in a while after login.
--        Also nil when the game shows learnt ranks but none of them landed in
--        a tree (so a read can't go out as "no talents" by mistake).
--      - Nodes that aren't visible, or have fewer than 1 rank, are skipped.
--      - Rank = what's learnt: the largest of RANK_FIELDS (ranksPurchased,
--        activeRank: ranks the game grants), at most maxRanks.
--      - Picks not learnt yet. Forever's talent window holds picks until its
--        Confirm button is pressed (confirmed by the user), and those picks
--        must never go out. NOT yet confirmed in game: which of ranksPurchased,
--        currentRank and activeRank already count a waiting pick (on retail
--        they do), and which of the signals below Forever has. Picks count as
--        waiting when any of these says so:
--          a. ConfigHasStagedChanges(config) is true;
--          b. a node lists no entries with learnt ranks
--             (entryIDsWithCommittedRanks is there and empty) but has
--             ranksPurchased: that pick isn't learnt (such a node's rank is
--             only what the game grants, activeRank above ranksPurchased).
--             This can't see an extra rank waiting on a talent that already
--             has one, so (a) or (c) is still needed for that;
--          c. STAGED_WHEN, once the probe says which field moves first (off
--             until then);
--          d. only when ConfigHasStagedChanges doesn't exist: a talent window
--             is open (TALENT_WINDOWS, only whether it's shown is read). A pick
--             confirmed with the window still open goes out once it closes.
--        While picks wait, the last read of that config made without any is
--        handed out (Info().staged / .held), or nil (not ready) when there's
--        none yet; checked again every HELD_RECHECK seconds (at most HELD_MAX in a row) until they're
--        gone. To adjust after the probe: RANK_FIELDS, STAGED_WHEN.
--      - Which tree: the node's groupIDs that's a display group, else its
--        spell's tree in Data/Talents.lua. Without display groups, the rest
--        go to the tree whose talents sit nearest across (posX), or with no
--        talent found by spell, split by posX at the widest gaps (the trees
--        sit about 4000 apart). With display groups, a node in none of them
--        and not in the data is left out (/fhub bug: "in no tree"). Display
--        groups that fewer than half the visible nodes are in (groupIDs
--        missing or other ids) aren't used: read as if there were none
--        (/fhub bug: "tree groups don't match").
--      - Tier and column: first by spell id, from Data/Talents.lua for our
--        class and that tree (exact). The rest by position, on that tree's own
--        grid: the step between rows and columns comes from pairs of talents
--        found by spell (else from the gaps between positions, else 600), and
--        each tree's first row and column are lined up with its talents found
--        by spell (else its lowest position is row/column 1). Positions a few
--        units off their line still round to it. Some nodes have an extra zero
--        on one axis (hunter, priest, paladin, warlock trees, reported): a value
--        far beyond the tree's others (over 2.5 times their middle value) is
--        read a tenth as big when that lands inside the tree, and a position
--        that's off the grid is tried a tenth as big. A talent that still
--        can't be put on the grid (off the grid, more than a third of a step
--        between lines, or a spot already taken, also by a second talent
--        found by spell on one spot) counts as unplaced.
--      - Points per tree: the sum of its ranks (placed or not), or what
--        GetGroupCurrencyInfo says was spent in it when that's more. That
--        answer is only used when at least one of its entries names one of
--        our display groups.
--      - Kept for CACHE_TTL seconds, and read again after any talent event.
-- 2. Older clients: GetNumTalentTabs / GetTalentTabInfo / GetNumTalents /
--    GetTalentInfo, exactly as FableHub always read them (points from
--    GetTalentTabInfo: its first plain string is the name, its first small
--    number after the first value the points). Read fresh every time.
--
-- "TALENTS_CHANGED" (ns.Fire) goes out when what we'd share changes: a
-- talent learnt or unlearnt, a respec, or talents the game only gave us after
-- login. Checked SETTLE seconds after the last of a burst of talent events
-- (SETTLE_MAX at most after the first), every 2 seconds after login until the
-- game answers (2 minutes at most), and, on Forever, once a minute out of
-- combat in case an event we rely on doesn't come. Sheet.lua and Scan.lua read
-- again on it; the character panel redraws.

local _, ns = ...
local T = {}
ns.Talents = T

T.MAX_TREES = 4
T.MAX_TIERS = 10        -- 40 spots a tree on the wire (Sheet.lua) = 10 rows of 4
T.COLUMNS = 4
T.DEFAULT_STEP = 600    -- game units between rows / columns, when nothing else says
T.STRAY = 2.5           -- a value over this many times the tree's middle value may have an extra zero
T.SNAP = 0.34           -- at most this far (in steps) from a line still counts as on it
T.CACHE_TTL = 30        -- seconds a Forever read is kept
T.SETTLE = 0.5          -- seconds after the last of a burst of talent events before we check
T.SETTLE_MAX = 3        -- ... but no later than this after the burst began
T.MAX_NODES = 400       -- nodes read from one tree, at most
T.HELD_RECHECK = 5      -- seconds between checks while picks wait (or the talent window is open)
T.HELD_MAX = 120        -- ... at most this many in a row (10 minutes); then only events and the minute check
-- Picks not learnt yet (see the header). Easy to change once a probe in game
-- shows which fields move on a staged pick:
T.RANK_FIELDS = { "ranksPurchased", "activeRank" } -- a node's rank: the largest of these
T.STAGED_WHEN = nil     -- { a, b }: a pick waits when field a is above field b (e.g. { "ranksPurchased", "currentRank" })
T.TALENT_WINDOWS = { "PlayerSpellsFrame", "ClassTalentFrame", "PlayerTalentFrame" } -- frame names, retail and classic

local floor, min, max, abs = math.floor, math.min, math.max, math.abs

local function SafeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f = pcall(fn, ...)
  if ok then return a, b, c, d, e, f end
  return nil
end

local function MyClass()
  local _, classFile = SafeCall(UnitClass, "player")
  return classFile
end

-- middle value of a list (sorts it)
local function Median(list)
  local n = #list
  if n == 0 then return nil end
  table.sort(list)
  if n % 2 == 1 then return list[(n + 1) / 2] end
  return (list[n / 2] + list[n / 2 + 1]) / 2
end

------------------------------------------------------------------------
-- Older clients: the classic talent functions
------------------------------------------------------------------------
local function HasOld()
  return type(GetNumTalentTabs) == "function" and type(GetTalentTabInfo) == "function"
end

local function ReadOld()
  local n = SafeCall(GetNumTalentTabs) or 0
  if n < 1 then return nil end
  local trees = {}
  for tab = 1, min(n, 10) do
    -- (GetTalentTabInfo's values differ between client versions: the first
    -- plain string is the name, the first small number after the first value
    -- the points)
    local r = { SafeCall(GetTalentTabInfo, tab) }
    local name, points
    for i = 1, 10 do
      local v = r[i]
      if not name and type(v) == "string" and not v:find("\\", 1, true) and not v:find("/", 1, true) then name = v end
      if points == nil and type(v) == "number" and v >= 0 and v <= 71 and i > 1 then points = v end
    end
    local talents = {}
    if type(GetNumTalents) == "function" and type(GetTalentInfo) == "function" then
      for i = 1, min(SafeCall(GetNumTalents, tab) or 0, 100) do
        local tname, icon, tier, col, rank, most = SafeCall(GetTalentInfo, tab, i)
        talents[#talents + 1] = {
          tier = tonumber(tier), col = tonumber(col), rank = tonumber(rank), max = tonumber(most),
          name = type(tname) == "string" and tname or nil,
          icon = (type(icon) == "string" or type(icon) == "number") and icon or nil,
          tab = tab, index = i,
        }
      end
    end
    trees[tab] = { name = name or ("Tree " .. tab), points = points or 0, talents = talents }
  end
  return trees
end

------------------------------------------------------------------------
-- Forever: the traits system
------------------------------------------------------------------------
local function HasForever()
  return type(C_ClassTalents) == "table" and type(C_ClassTalents.GetActiveConfigID) == "function"
    and type(C_Traits) == "table" and type(C_Traits.GetConfigInfo) == "function"
    and type(C_Traits.GetTreeNodes) == "function" and type(C_Traits.GetNodeInfo) == "function"
end

-- the classic trees as display groups, in order: { { id, name }, ... }, or nil
local function DisplayGroups(treeID)
  local list = SafeCall(C_Traits.GetGroupDisplayInfoByTreeID, treeID)
  if type(list) ~= "table" then return nil end
  local out = {}
  for _, g in ipairs(list) do
    if type(g) == "table" and type(g.groupID) == "number" then
      out[#out + 1] = { id = g.groupID, name = type(g.displayName) == "string" and g.displayName or nil,
                        order = tonumber(g.orderIndex) or 0 }
    end
  end
  if #out == 0 then return nil end
  table.sort(out, function(a, b)
    if a.order ~= b.order then return a.order < b.order end
    return a.id < b.id
  end)
  for i = #out, T.MAX_TREES + 1, -1 do out[i] = nil end
  return out
end

-- a node's spell id (entry -> definition -> spell), nil when the game doesn't say
local function NodeSpell(configID, info)
  local entry = type(info.activeEntry) == "table" and info.activeEntry.entryID or nil
  if type(entry) ~= "number" and type(info.entryIDs) == "table" then entry = info.entryIDs[1] end
  if type(entry) ~= "number" then return nil end
  local e = SafeCall(C_Traits.GetEntryInfo, configID, entry)
  local def = type(e) == "table" and e.definitionID or nil
  if type(def) ~= "number" then return nil end
  local d = SafeCall(C_Traits.GetDefinitionInfo, def)
  local spell = type(d) == "table" and d.spellID or nil
  if type(spell) == "number" and spell > 0 then return spell end
  return nil
end

-- What's learnt in a node, and whether it shows a pick still waiting in the
-- talent window (see the header: "Picks not learnt yet").
local function Rank(info, most)
  local r = 0
  for _, field in ipairs(T.RANK_FIELDS) do
    local v = tonumber(info[field])
    if v and v == v and v > r then r = v end -- (v == v: not NaN)
  end
  local staged = false
  local cmp = T.STAGED_WHEN
  if cmp then
    local a, b = tonumber(info[cmp[1]]), tonumber(info[cmp[2]])
    if a and b and a > b then staged = true end
  end
  -- the entries the game says have learnt (committed) ranks: none listed
  -- means nothing in this node is learnt, apart from ranks the game grants
  -- (activeRank above ranksPurchased), which can't be picks
  local list = info.entryIDsWithCommittedRanks
  if type(list) == "table" and #list == 0 then
    local bought = tonumber(info.ranksPurchased) or 0
    local active = tonumber(info.activeRank) or 0
    if bought ~= bought then bought = 0 end
    if active ~= active then active = 0 end
    if bought > 0 then staged = true end
    r = active > bought and active - bought or 0
  end
  return max(0, min(most, floor(r))), staged
end

-- Is a talent window open? (only asked when the game can't tell us about
-- picks waiting in it; only reads whether the frame is shown)
local function TalentWindowOpen()
  for _, name in ipairs(T.TALENT_WINDOWS) do
    local f = _G[name]
    if type(f) == "table" and type(f.IsShown) == "function" then
      local ok, shown = pcall(f.IsShown, f)
      if ok and shown then return true end
    end
  end
  return false
end

-- Values far beyond the rest of the tree on one axis: read a tenth as big
-- when that lands inside the tree (an extra zero in the game's data).
local function FixStrays(nodes, key)
  local vals = {}
  for _, n in ipairs(nodes) do if n[key] then vals[#vals + 1] = n[key] end end
  local m = Median(vals)
  if not m or m <= 0 then return end
  local lo, hi
  for _, v in ipairs(vals) do
    if v <= T.STRAY * m then lo = lo and min(lo, v) or v; hi = hi and max(hi, v) or v end
  end
  if not lo then return end
  local span = hi - lo
  for _, n in ipairs(nodes) do
    local v = n[key]
    if v and v > T.STRAY * m then
      local t = v / 10
      if t >= lo - span - 1 and t <= hi + span + 1 then n[key] = t end
    end
  end
end

-- the values of a tree on one axis, without any still far beyond the rest
local function Normal(nodes, key)
  local vals = {}
  for _, n in ipairs(nodes) do if n[key] then vals[#vals + 1] = n[key] end end
  local m = Median(vals)
  if m and m > 0 then
    local out = {}
    for _, v in ipairs(vals) do if v <= T.STRAY * m then out[#out + 1] = v end end
    vals = out
  end
  table.sort(vals)
  return vals
end

-- The step between lines from the gaps between positions: positions closer
-- than an eighth of the widest gap sit on one line; the step is the smallest
-- distance between two neighbouring lines. nil with fewer than 2 lines.
local function GapStep(vals)
  if #vals < 2 then return nil end
  local widest = 0
  for i = 2, #vals do widest = max(widest, vals[i] - vals[i - 1]) end
  if widest <= 0 then return nil end
  local cut = widest / 8
  local step, lineStart = nil, vals[1]
  for i = 2, #vals do
    if vals[i] - vals[i - 1] > cut then
      local d = vals[i] - lineStart
      if not step or d < step then step = d end
      lineStart = vals[i]
    end
  end
  return step
end

-- The step between lines from talents found by spell: every pair in a tree
-- on different lines says (position difference) / (line difference). The
-- middle answer wins, so a stray position or two can't skew it.
local function AnchorStep(groups, key, line)
  local ratios = {}
  for _, nodes in ipairs(groups) do
    local anchored = {}
    for _, n in ipairs(nodes) do if n.how == "spell" and n[key] then anchored[#anchored + 1] = n end end
    for i = 1, #anchored do
      for j = i + 1, #anchored do
        local a, b = anchored[i], anchored[j]
        if a[line] ~= b[line] and #ratios < 4000 then
          ratios[#ratios + 1] = (a[key] - b[key]) / (a[line] - b[line])
        end
      end
    end
  end
  local s = Median(ratios)
  if s and abs(s) >= 1 then return s end
  return nil
end

-- a position's line (1-based) on an axis, nil when it's off the grid
local function LineOf(v, origin, step, limit)
  if not v then return nil end
  local f = (v - origin) / step
  local r = floor(f + 0.5)
  if abs(f - r) > T.SNAP or r < 0 or r >= limit then return nil end
  return r + 1
end

-- Put a tree's nodes on its grid (see the header). xStep / yStep are shared
-- by every tree; the origins are this tree's own.
local function PlaceTree(nodes, xStep, yStep)
  local function Origin(key, line, step)
    local list = {}
    for _, n in ipairs(nodes) do
      if n.how == "spell" and n[key] then list[#list + 1] = n[key] - (n[line] - 1) * step end
    end
    local o = Median(list)
    if o then return o end
    local vals = Normal(nodes, key)
    if #vals == 0 then return nil end
    return step > 0 and vals[1] or vals[#vals]
  end
  local x0, y0 = Origin("x", "col", xStep), Origin("y", "tier", yStep)
  local taken = {}
  local placed, unplaced = 0, 0
  for _, n in ipairs(nodes) do
    if n.how == "spell" then
      local cell = (n.tier - 1) * T.COLUMNS + n.col
      if taken[cell] then
        -- (two talents found by spell on one spot: the first keeps it)
        n.how = nil
        n.dup = true
        unplaced = unplaced + 1
      else
        taken[cell] = true
      end
    end
  end
  for _, n in ipairs(nodes) do
    if n.how ~= "spell" and not n.dup then
      local tier, col
      if x0 and y0 then
        tier = LineOf(n.y, y0, yStep, T.MAX_TIERS) or LineOf(n.y and n.y / 10, y0, yStep, T.MAX_TIERS)
        col = LineOf(n.x, x0, xStep, T.COLUMNS) or LineOf(n.x and n.x / 10, x0, xStep, T.COLUMNS)
      end
      local cell = tier and col and (tier - 1) * T.COLUMNS + col
      if cell and not taken[cell] then
        taken[cell] = true
        n.tier, n.col, n.how = tier, col, "position"
        placed = placed + 1
      else
        n.how = nil
        unplaced = unplaced + 1
      end
    end
  end
  return placed, unplaced
end

-- Without display groups: nodes found by spell keep their tree from the
-- data, and the rest go to the tree whose talents sit nearest across (by
-- posX). With none found by spell, split by posX at the widest gaps, left to
-- right.
local function SplitByX(nodes, loose, want, groups)
  if #loose == 0 then return end
  local xs = {}
  for _, n in ipairs(nodes) do if n.x then xs[#xs + 1] = n.x end end
  local m = Median(xs)
  local function X(n)
    if n.x and m and m > 0 and n.x > T.STRAY * m then return n.x / 10 end
    return n.x
  end
  -- the middle of each tree found by spell
  local centres, any = {}, false
  for tab = 1, T.MAX_TREES do
    local list = {}
    for _, n in ipairs(groups[tab] or {}) do list[#list + 1] = X(n) end
    centres[tab] = Median(list)
    if centres[tab] then any = true end
  end
  if any then
    for _, n in ipairs(loose) do
      local x, best, bestD = X(n), nil, nil
      for tab = 1, T.MAX_TREES do
        local c = centres[tab]
        if x and c and (not bestD or abs(x - c) < bestD) then best, bestD = tab, abs(x - c) end
      end
      if best then table.insert(groups[best], n) end
    end
    return
  end
  local vals = {}
  for _, n in ipairs(loose) do
    if n.x and not (m and m > 0 and n.x > T.STRAY * m) then vals[#vals + 1] = n.x end
  end
  table.sort(vals)
  -- the (want - 1) widest gaps, when they're clearly wider than the rest
  local gaps = {}
  for i = 2, #vals do gaps[#gaps + 1] = { d = vals[i] - vals[i - 1], at = vals[i] } end
  local ds = {}
  for i, g in ipairs(gaps) do ds[i] = g.d end
  local mid = Median(ds) or 0
  table.sort(gaps, function(a, b) return a.d > b.d end)
  local cuts = {}
  for i = 1, min(want - 1, #gaps) do
    if gaps[i].d > max(2 * mid, 1) then cuts[#cuts + 1] = gaps[i].at end
  end
  table.sort(cuts)
  for _, n in ipairs(loose) do
    local tab
    if n.x and #vals > 0 then
      local x = n.x
      if m and m > 0 and x > T.STRAY * m then x = x / 10 end
      tab = 1
      for _, c in ipairs(cuts) do if x >= c then tab = tab + 1 end end
    end
    if tab and tab <= T.MAX_TREES then
      groups[tab] = groups[tab] or {}
      table.insert(groups[tab], n)
    end
  end
end

local info = { source = nil }     -- how the last read went
local committed, committedConfig, committedInfo  -- the last Forever read made with no picks waiting: trees, config, how it went

-- Picks are waiting (or may be): the last read made without any, marked as
-- such; or nil (not ready) when there's none for this config yet.
local function KeepCommitted(configID, staged, held)
  if committed and committedConfig == configID then
    local i = {}
    for k, v in pairs(committedInfo) do i[k] = v end
    i.staged, i.held = staged, held
    info = i
    return committed
  end
  return nil, staged and "picks waiting in the talent window" or "the talent window is open", true
end

-- our talents from the traits system: trees, or nil, why, waiting (picks may be waiting)
local function ReadForever()
  local configID = SafeCall(C_ClassTalents.GetActiveConfigID)
  if type(configID) ~= "number" then return nil end
  local cfg = SafeCall(C_Traits.GetConfigInfo, configID)
  local treeID = type(cfg) == "table" and type(cfg.treeIDs) == "table" and cfg.treeIDs[1] or nil
  if type(treeID) ~= "number" then return nil end
  local ids = SafeCall(C_Traits.GetTreeNodes, treeID)
  if type(ids) ~= "table" or #ids == 0 then return nil end

  -- picks waiting in the talent window: keep what's learnt. The game's own
  -- answer when it has one; without it, an open talent window counts as maybe.
  local hasStagedFn = type(C_Traits.ConfigHasStagedChanges) == "function"
  local staged = hasStagedFn and SafeCall(C_Traits.ConfigHasStagedChanges, configID) == true or false
  local held = not hasStagedFn and TalentWindowOpen()
  if staged or held then return KeepCommitted(configID, staged, held) end

  local display = DisplayGroups(treeID)
  local groupTab = {}
  for i, g in ipairs(display or {}) do groupTab[g.id] = i end

  -- our class's talents in Data/Talents.lua, by spell: [tab][spell] = talent, and any tree
  local data = ns.TalentData and ns.TalentData[MyClass() or ""]
  if type(data) ~= "table" then data = nil end
  local bySpell, anyTree = {}, {}
  for tab, tree in ipairs(data or {}) do
    bySpell[tab] = {}
    for _, d in ipairs(type(tree) == "table" and tree.talents or {}) do
      for _, s in ipairs(type(d.spells) == "table" and d.spells or {}) do
        if type(s) == "number" then
          bySpell[tab][s] = bySpell[tab][s] or d
          if not anyTree[s] then anyTree[s] = tab end
        end
      end
    end
  end

  -- the visible nodes
  local nodes, gameRanks, inGroup = {}, 0, 0
  for i = 1, min(#ids, T.MAX_NODES) do
    local id = ids[i]
    local ni = SafeCall(C_Traits.GetNodeInfo, configID, id)
    local most = type(ni) == "table" and tonumber(ni.maxRanks) or nil
    if most and most >= 1 and ni.isVisible ~= false then
      most = floor(most)
      local rank, pick = Rank(ni, most)
      if pick then return KeepCommitted(configID, true, false) end
      local n = { node = id, x = tonumber(ni.posX), y = tonumber(ni.posY), max = most, rank = rank,
                  spell = NodeSpell(configID, ni) }
      for _, g in ipairs(type(ni.groupIDs) == "table" and ni.groupIDs or {}) do
        if groupTab[g] then n.tab = groupTab[g]; break end
      end
      if n.tab then inGroup = inGroup + 1 end
      gameRanks = gameRanks + rank
      nodes[#nodes + 1] = n
    end
  end
  if #nodes == 0 then return nil end

  -- display groups that most talents aren't in (their groupIDs missing, or
  -- other ids): not trusted, the trees are split by position instead
  local groupNames = display
  if display and inGroup * 2 < #nodes then
    display = nil
    for _, n in ipairs(nodes) do n.tab = nil end
  end

  -- which tree, and the talents the data knows by spell
  local groups, loose = {}, {}
  for _, n in ipairs(nodes) do
    if not n.tab and n.spell and anyTree[n.spell] then n.tab = anyTree[n.spell] end
    local d = n.tab and n.spell and bySpell[n.tab] and bySpell[n.tab][n.spell]
    if d and type(d.tier) == "number" and type(d.col) == "number" and d.col >= 1 and d.col <= T.COLUMNS
      and d.tier >= 1 and d.tier <= T.MAX_TIERS then
      n.tier, n.col, n.how = d.tier, d.col, "spell"
    end
    if n.tab then
      groups[n.tab] = groups[n.tab] or {}
      table.insert(groups[n.tab], n)
    else
      loose[#loose + 1] = n
    end
  end
  -- (with display groups, a node in none of them and not in the data: its
  -- tree isn't known, it's left out)
  if not display then
    SplitByX(nodes, loose, (data and #data) or (groupNames and #groupNames) or 3, groups)
  end
  local count = display and #display or 0
  for tab in pairs(groups) do count = max(count, tab) end
  count = min(count, T.MAX_TREES)
  local inTree = 0
  for tab = 1, count do
    groups[tab] = groups[tab] or {}
    inTree = inTree + #groups[tab]
  end
  if count == 0 then return nil end

  -- the grid: the steps shared by all trees, then each tree's own lines
  local list = {}
  for tab = 1, count do
    FixStrays(groups[tab], "x")
    FixStrays(groups[tab], "y")
    list[tab] = groups[tab]
  end
  local function Step(key, line)
    local s = AnchorStep(list, key, line)
    if s then return s end
    local per = {}
    for tab = 1, count do
      local g = GapStep(Normal(groups[tab], key))
      if g then per[#per + 1] = g end
    end
    return Median(per)
  end
  local xStep, yStep = Step("x", "col"), Step("y", "tier")
  xStep = xStep or (yStep and abs(yStep)) or T.DEFAULT_STEP
  yStep = yStep or abs(xStep) or T.DEFAULT_STEP

  -- the game's own count of points spent per tree, when it answers for at
  -- least one of our display groups (else it isn't trusted at all)
  local spent, matched = {}, false
  if display and type(C_Traits.GetGroupCurrencyInfo) == "function" then
    local ask = {}
    for i, g in ipairs(display) do ask[i] = g.id end
    local got = SafeCall(C_Traits.GetGroupCurrencyInfo, configID, ask)
    if type(got) == "table" then
      for i = 1, min(#got, 20) do
        local e = got[i]
        local tab = type(e) == "table" and groupTab[e.traitNodeGroupID]
        if tab then
          matched = true
          local sum = 0
          local infos = type(e.currencyInfos) == "table" and e.currencyInfos or {}
          for j = 1, min(#infos, 10) do
            local c = infos[j]
            local v = type(c) == "table" and tonumber(c.spent) or nil
            if v and v == v and v > 0 and v < 1000 then sum = sum + v end
          end
          spent[tab] = (spent[tab] or 0) + sum
        end
      end
    end
  end

  local trees = {}
  local stats = { source = "forever", ranks = 0, talents = 0, byPosition = 0, unplaced = 0, lost = #nodes - inTree,
                  groups = display ~= nil, badGroups = groupNames ~= nil and display == nil, currency = matched }
  for tab = 1, count do
    local nodesOf = groups[tab]
    local placed, unplaced = PlaceTree(nodesOf, xStep, yStep)
    local out = { name = (display and display[tab] and display[tab].name) or (data and data[tab] and data[tab].name)
                  or (groupNames and groupNames[tab] and groupNames[tab].name) or ("Tree " .. tab),
                  points = 0, unplaced = unplaced, talents = {}, spells = {} }
    local sum = 0
    for _, n in ipairs(nodesOf) do
      sum = sum + n.rank
      if n.how then
        out.talents[#out.talents + 1] = { tier = n.tier, col = n.col, rank = n.rank, max = n.max, spell = n.spell,
                                          node = n.node, how = n.how }
      end
      if n.rank > 0 and n.spell then out.spells[#out.spells + 1] = n.spell end
    end
    table.sort(out.talents, function(a, b)
      if a.tier ~= b.tier then return a.tier < b.tier end
      return a.col < b.col
    end)
    -- (the larger of the two: points the game counts in a tree can't be fewer
    -- than the ranks we see in it)
    local p = sum
    if matched then p = max(p, floor(spent[tab] or 0)) end
    out.points = max(0, p)
    trees[tab] = out
    stats.ranks = stats.ranks + sum
    stats.talents = stats.talents + #out.talents
    stats.byPosition = stats.byPosition + placed
    stats.unplaced = stats.unplaced + unplaced
  end
  -- the game shows learnt ranks but none of them landed in a tree: not ready,
  -- never "no talents" (even when the game's count of points answers)
  if gameRanks > 0 and stats.ranks == 0 then return nil, "talents learnt, but none could be put in a tree" end
  stats.trees = count
  info = stats
  committed, committedConfig, committedInfo = trees, configID, stats
  return trees
end

------------------------------------------------------------------------
-- Reading, with the cache
------------------------------------------------------------------------
local cache, cacheAt

function T.Invalidate() cache, cacheAt = nil, nil end
T._ForgetLearnt = function() committed, committedConfig, committedInfo = nil, nil, nil end -- (for the tests)

-- our talents now (see the header); fresh = skip the cache
function T.Read(fresh)
  if HasForever() then
    if not fresh and cache and cacheAt and GetTime() - cacheAt < T.CACHE_TTL then return cache end
    local ok, trees, why, waiting = pcall(ReadForever)
    if not ok then
      ns.ReportError("talents: " .. tostring(trees))
      trees, why, waiting = nil, nil, nil
    end
    if trees then
      cache, cacheAt = trees, GetTime()
      return trees
    end
    cache, cacheAt = nil, nil
    if not HasOld() then
      info = { source = "forever", notReady = true, why = why, waiting = waiting }
      return nil
    end
  end
  if HasOld() then
    local trees = ReadOld()
    if trees then
      local ranks, talents = 0, 0
      for _, t in ipairs(trees) do
        for _, tal in ipairs(t.talents) do
          local r = tonumber(tal.rank) or 0
          if r > 0 then ranks = ranks + r; talents = talents + 1 end
        end
      end
      info = { source = "old", trees = #trees, ranks = ranks, talents = talents }
    else
      info = { source = "old", notReady = true }
    end
    return trees
  end
  info = { source = nil, notReady = true }
  return nil
end

function T.Source()
  if HasForever() then return "forever" end
  if HasOld() then return "old" end
  return nil
end

function T.Info() return info end

-- "31/20/0", nil when not known
local function PointsText(trees)
  local out = {}
  for i, t in ipairs(trees) do out[i] = tostring(t.points or 0) end
  return table.concat(out, "/")
end

-- for /fhub bug
function T.Status()
  local trees = T.Read()
  local i = info or {}
  if not trees then
    if i.source == "forever" then
      return ("Forever traits, not ready yet (%s)"):format(i.why or "the game hasn't said your talents")
    end
    if i.source == "old" then return "old talent API, not ready yet" end
    return "not readable on this client"
  end
  if i.source == "forever" then
    local talents, learnt = 0, 0
    for _, t in ipairs(trees) do
      for _, tal in ipairs(t.talents) do if tal.rank > 0 then learnt = learnt + 1 end end
      talents = talents + #t.talents
    end
    local notes = { ("%d placed by position"):format(i.byPosition or 0) }
    if (i.unplaced or 0) > 0 then notes[#notes + 1] = ("%d couldn't be placed"):format(i.unplaced) end
    if (i.lost or 0) > 0 then notes[#notes + 1] = ("%d in no tree"):format(i.lost) end
    if i.badGroups then notes[#notes + 1] = "tree groups don't match the talents, split by position"
    elseif not i.groups then notes[#notes + 1] = "no tree groups, split by position" end
    if not i.currency then notes[#notes + 1] = "points counted from ranks" end
    if i.staged then notes[#notes + 1] = "picks waiting in the talent window, showing what's learnt"
    elseif i.held then notes[#notes + 1] = "talent window open, showing what was learnt before it opened" end
    return ("Forever traits, %s, %d ranks over %d of %d talents (%s)"):format(PointsText(trees), i.ranks or 0,
      learnt, talents, table.concat(notes, ", "))
  end
  return ("old talent API, %s, %d ranks over %d talents"):format(PointsText(trees), i.ranks or 0, i.talents or 0)
end

------------------------------------------------------------------------
-- Noticing changes
------------------------------------------------------------------------
local lastSig, sawNotReady = nil, false

-- what we'd share, as one string
local function Signature(trees)
  local parts = {}
  for _, t in ipairs(trees) do
    parts[#parts + 1] = tostring(t.name) .. ":" .. tostring(t.points)
    for _, tal in ipairs(t.talents) do
      parts[#parts + 1] = ("%s,%s,%s,%s"):format(tostring(tal.tier), tostring(tal.col), tostring(tal.rank), tostring(tal.max))
    end
  end
  return table.concat(parts, ";")
end

local QueueCheck, checkPending

-- read now; TALENTS_CHANGED when what we'd share changed. true when ready.
-- While picks wait (or may: the talent window is open), checked again every
-- HELD_RECHECK seconds, so what's learnt goes out once they're confirmed
-- (at most HELD_MAX times in a row, so a game that always looks like it has
-- picks waiting doesn't keep us reading every few seconds for good).
local heldChecks = 0
function T.Check()
  local trees = T.Read(true)
  local i = info or {}
  if i.staged or i.held or i.waiting then
    heldChecks = heldChecks + 1
    if heldChecks <= T.HELD_MAX and not checkPending then QueueCheck(T.HELD_RECHECK) end
  else
    heldChecks = 0
  end
  if not trees then
    if lastSig == nil then sawNotReady = true end
    return false
  end
  local sig = Signature(trees)
  if sig ~= lastSig then
    local tell = lastSig ~= nil or sawNotReady
    lastSig = sig
    if tell then ns.Fire("TALENTS_CHANGED") end
  end
  return true
end

-- Check once, `delay` seconds from now. Each call starts the wait again, so a
-- burst of talent events gives one check after it ends (but no later than
-- SETTLE_MAX after the burst began).
local checkGen, burstAt = 0, nil
QueueCheck = function(delay)
  checkGen = checkGen + 1
  local gen = checkGen
  checkPending = true
  local now = GetTime()
  burstAt = burstAt or now
  local wait = delay or T.SETTLE
  if now + wait > burstAt + max(T.SETTLE_MAX, wait) then wait = max(0, burstAt + max(T.SETTLE_MAX, wait) - now) end
  C_Timer.After(wait, function()
    if gen ~= checkGen then return end
    burstAt, checkPending = nil, nil
    local ok, err = pcall(T.Check)
    if not ok then ns.ReportError("talents: " .. tostring(err)) end
  end)
end
T._QueueCheck = QueueCheck
T._Checks = function() return checkGen end -- (for the tests)

-- a talent event: what's kept is out of date
local function OnTalentEvent()
  T.Invalidate()
  QueueCheck(T.SETTLE)
end

for _, e in ipairs({ "TRAIT_CONFIG_UPDATED", "TRAIT_CONFIG_LIST_UPDATED", "TRAIT_TREE_CURRENCY_INFO_UPDATED",
                     "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "ACTIVE_COMBAT_CONFIG_CHANGED",
                     "CHARACTER_POINTS_CHANGED", "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD" }) do
  -- (ns.RegisterEvent skips events this client doesn't have)
  ns.RegisterEvent(e, OnTalentEvent)
end

-- after login: every 2 seconds until the game answers (2 minutes at most);
-- then, on Forever, once a minute in case an event doesn't come
local ticking = false
local function LoginPoll(attempt)
  local ok, ready = pcall(T.Check)
  if not ok then ns.ReportError("talents: " .. tostring(ready)); ready = false end
  if not ready and attempt < 60 then
    C_Timer.After(2, function() LoginPoll(attempt + 1) end)
  end
end
ns.On("LOGIN", function()
  C_Timer.After(2, function() LoginPoll(1) end)
  if not ticking then
    ticking = true
    C_Timer.NewTicker(60, function()
      if T.Source() ~= "forever" or InCombatLockdown() then return end
      local ok, err = pcall(T.Check)
      if not ok then ns.ReportError("talents: " .. tostring(err)) end
    end)
  end
end)
