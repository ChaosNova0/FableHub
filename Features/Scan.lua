-- Scan: reads your own character (class, level, professions, known recipes).
-- Skill levels are read any time; the recipe list can only be read while a
-- profession window is open, so open each profession once to share recipes.
-- An open window only counts if it's one of our own professions at our own
-- skill level: looking at someone else's (a link in chat, a guild member's)
-- must never add their profession, skill or recipes to our record. Records
-- from before 1.0.3 could have picked one up that way (marked fromWindow);
-- those are dropped like any profession we no longer have, even on a
-- character with no professions. While any profession window is open, the
-- game's per-profession lookup may answer for that window, so only the
-- profession slots are read then, and nothing is dropped until it closes.
-- Talents (the spec and points per tree in the record) come from
-- Features/Talents.lua (ns.Talents), which loads after this file. While the
-- game hasn't said our talents yet, the spec we had and the raid buffs we
-- could bring are kept (buffs found now are added, none are dropped); a read
-- with no points in any tree keeps the spec too (it's only replaced, never
-- removed, by a read). We read again when Talents.lua fires TALENTS_CHANGED.
-- Raid buffs from talents: every talent learnt, placed on the grid or not
-- (on Forever by its spell, on older clients by the game's talent name).

local _, ns = ...

local function SafeCall(fn, ...)
  if type(fn) ~= "function" then return nil end
  local ok, a, b, c, d, e, f, g, h, i, j = pcall(fn, ...)
  if ok then return a, b, c, d, e, f, g, h, i, j end
  return nil
end

local function SetsEqual(a, b)
  for k in pairs(a) do if not b[k] then return false end end
  for k in pairs(b) do if not a[k] then return false end end
  return true
end

local function Changed(rec)
  -- time played is only refreshed (or removed) here, so the record's time
  -- moves with it (Played.lua loads after this file)
  if ns.Played then
    local ok, err = pcall(ns.Played.BeforeChange, rec)
    if not ok then ns.ReportError("played: " .. tostring(err)) end
  end
  -- never backwards (ReassertMine may have pushed it past the clock)
  rec.ts = math.max(ns.Now(), (rec.ts or 0) + 1)
  ns.MirrorMyRecord()
  if ns.Activity then pcall(ns.Activity.CheckOwn) end
  ns.Fire("DATA_CHANGED")
  ns.QueueOwnBroadcast()
end
ns.RecordChanged = Changed

------------------------------------------------------------------------
-- Class + level
------------------------------------------------------------------------
local function ScanBasics(rec)
  local _, classFile = UnitClass("player")
  local level = UnitLevel("player")
  local changed = rec.class ~= classFile or rec.level ~= level
  rec.class, rec.level = classFile, level
  return changed
end

------------------------------------------------------------------------
-- Profession skill levels
------------------------------------------------------------------------
-- Is a profession window open (ours or anyone's)? While one is, the game's
-- per-profession lookup below can answer with that window's profession, so
-- only the profession slots are read, and nothing is dropped.
local windowShown = false
local function WindowOpen()
  return windowShown and C_TradeSkillUI and SafeCall(C_TradeSkillUI.IsTradeSkillReady) and true or false
end
ns.RegisterEvent("TRADE_SKILL_SHOW", function() windowShown = true end)
ns.RegisterEvent("TRADE_SKILL_CLOSE", function() windowShown = false end)

-- slotsOnly: just the profession slots (see WindowOpen)
local function CollectProfessions(slotsOnly)
  local found = {} -- [skillLine] = { name, rank, max }

  -- standard profession slots (primary x2, plus secondary ones)
  local slots = { SafeCall(GetProfessions) }
  for i = 1, 6 do
    local idx = slots[i]
    if idx then
      local name, _, rank, max, _, _, skillLine = SafeCall(GetProfessionInfo, idx)
      if name and skillLine then
        found[skillLine] = { name = name, rank = rank or 0, max = max or 0 }
      end
    end
  end

  -- anything the slots miss (e.g. First Aid, a secondary profession on Forever)
  if not slotsOnly and C_TradeSkillUI and C_TradeSkillUI.GetAllProfessionTradeSkillLines then
    local lines = SafeCall(C_TradeSkillUI.GetAllProfessionTradeSkillLines) or {}
    for _, skillLine in ipairs(lines) do
      if not found[skillLine] then
        local info = SafeCall(C_TradeSkillUI.GetProfessionInfoBySkillLineID, skillLine)
        if info and (info.skillLevel or 0) > 0
          and (not info.parentProfessionID or info.parentProfessionID == 0 or info.parentProfessionID == skillLine) then
          found[skillLine] = {
            name = info.professionName or ("Profession " .. skillLine),
            rank = info.skillLevel or 0, max = info.maxSkillLevel or 0,
          }
        end
      end
    end
  end
  return found
end

-- When a profession seems to vanish, wait before believing it: during loading
-- screens the game can briefly report fewer professions than you have.
local missingSince = {}
local MISSING_GRACE = 30 -- seconds a profession must stay missing before we drop it

local function ScanSkills(rec, allowRemove)
  local windowOpen = WindowOpen()
  local found = CollectProfessions(windowOpen)
  if windowOpen then allowRemove = false end -- (the slots alone may miss some; check again once it's closed)
  local changed = false
  rec.profs = rec.profs or {}
  rec.stash = rec.stash or {} -- recipes of professions we dropped, in case they come back
  for skillLine, p in pairs(found) do
    missingSince[skillLine] = nil
    local cur = rec.profs[skillLine]
    if not cur then
      local saved = rec.stash[skillLine]
      rec.profs[skillLine] = { name = p.name, rank = p.rank, max = p.max, recipes = saved or {} }
      rec.stash[skillLine] = nil
      changed = true
    else
      if cur.fromWindow then
        -- learnt for real since an older version took it from someone else's
        -- window: the recipes were theirs, ours come when we open it
        cur.fromWindow, cur.recipes, cur.scanned = nil, {}, nil
        changed = true
      end
      if cur.rank ~= p.rank or cur.max ~= p.max or cur.name ~= p.name then
        cur.rank, cur.max, cur.name = p.rank, p.max, p.name
        changed = true
      end
    end
  end
  -- drop professions you've unlearned, but only after they've stayed gone a
  -- while (and only when the game reports some: during a loading screen it can
  -- report none). One taken from someone else's window was never in the
  -- game's list, so it goes even when the list is empty.
  if allowRemove then
    local now = GetTime()
    local recheck = false
    local anyFound = next(found) ~= nil
    for skillLine, prof in pairs(rec.profs) do
      if not found[skillLine] and (anyFound or prof.fromWindow) then
        if not missingSince[skillLine] then
          missingSince[skillLine] = now
          recheck = true
        elseif now - missingSince[skillLine] >= MISSING_GRACE then
          -- (one picked up from someone else's window: its recipes were never ours)
          if prof.recipes and next(prof.recipes) and not prof.fromWindow then rec.stash[skillLine] = prof.recipes end
          rec.profs[skillLine] = nil
          missingSince[skillLine] = nil
          changed = true
        else
          recheck = true
        end
      end
    end
    if recheck and not ns._recheckQueued then
      ns._recheckQueued = true
      C_Timer.After(MISSING_GRACE + 1, function()
        ns._recheckQueued = false
        if ns.ScanAll then ns.ScanAll() end
      end)
    end
  end
  return changed
end

------------------------------------------------------------------------
-- Known recipes (profession window open)
------------------------------------------------------------------------
local function ProfessionWindowIsOurs()
  local T = C_TradeSkillUI
  if not T or not T.IsTradeSkillReady or not SafeCall(T.IsTradeSkillReady) then return false end
  if SafeCall(T.IsTradeSkillLinked) then return false end
  if SafeCall(T.IsTradeSkillGuild) then return false end
  if SafeCall(T.IsTradeSkillGuildMember) then return false end -- (not on every client)
  if SafeCall(T.IsNPCCrafting) then return false end
  if SafeCall(T.IsRuneforging) then return false end
  return true
end

-- The item a recipe makes. Clients differ, so try every source we know.
local function LinkItem(link)
  return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end
function ns.RecipeOutputItem(recipeID)
  local T = C_TradeSkillUI
  if not T then return nil end
  local schem = SafeCall(T.GetRecipeSchematic, recipeID, false)
  if type(schem) == "table" and type(schem.outputItemID) == "number" and schem.outputItemID > 0 then
    return schem.outputItemID
  end
  local out = SafeCall(T.GetRecipeOutputItemData, recipeID)
  if type(out) == "table" then
    if type(out.itemID) == "number" and out.itemID > 0 then return out.itemID end
    local fromLink = LinkItem(out.hyperlink)
    if fromLink then return fromLink end
  end
  local link = SafeCall(T.GetRecipeItemLink, recipeID)
  if LinkItem(link) then return LinkItem(link) end
  local info = SafeCall(T.GetRecipeInfo, recipeID)
  if type(info) == "table" and LinkItem(info.hyperlink) then return LinkItem(info.hyperlink) end
  return nil
end

function ns.ScanRecipes()
  if not ProfessionWindowIsOurs() then return end
  local T = C_TradeSkillUI
  local base = SafeCall(T.GetBaseProfessionInfo)
  if not base then return end
  local skillLine = base.professionID
  if base.parentProfessionID and base.parentProfessionID > 0 then skillLine = base.parentProfessionID end
  if not skillLine or skillLine == 0 then return end
  -- only one of our own professions, at our own skill level: anything else is
  -- someone else's window the checks above missed (a skill-up the game hasn't
  -- shown everywhere yet just waits for the next update). With a window open,
  -- only the profession slots are trusted (see WindowOpen), or a profession
  -- we already had from a reading with no window open.
  local mine = CollectProfessions(true)[skillLine]
  if not mine then
    local cur = ns.MyRecord().profs[skillLine]
    if cur and not cur.fromWindow then mine = { name = cur.name, rank = cur.rank, max = cur.max } end
  end
  if not mine then
    ns.Debug(("recipes: window for %s (%s) isn't one of our professions, skipped"):format(tostring(base.professionName), tostring(skillLine)))
    return
  end
  if base.skillLevel and base.skillLevel > 0 and base.skillLevel ~= mine.rank then
    ns.Debug(("recipes: %s window says skill %s, ours is %s, skipped"):format(tostring(mine.name), tostring(base.skillLevel), tostring(mine.rank)))
    return
  end

  local ids = SafeCall(T.GetAllRecipeIDs) or {}
  local learned = {}
  for _, id in ipairs(ids) do
    local info = SafeCall(T.GetRecipeInfo, id)
    if info and info.learned then learned[id] = true end
  end

  -- what each recipe makes (enchants make no item)
  local rec0 = ns.MyRecord()
  rec0.outputs = rec0.outputs or {}
  local outputsChanged = false
  for id in pairs(learned) do
    if not rec0.outputs[id] then -- already known ones don't change
      local itemID = ns.RecipeOutputItem(id)
      if itemID then rec0.outputs[id] = itemID; outputsChanged = true end
    end
  end

  local rec = ns.MyRecord()
  local p = rec.profs[skillLine]
  local changed = false
  if not p then
    -- (the skill scan hasn't added it yet)
    p = { name = mine.name, rank = mine.rank, max = mine.max, recipes = {} }
    rec.profs[skillLine] = p
    changed = true
  end
  if p.fromWindow then p.fromWindow = nil; changed = true end -- (it is ours after all)
  if p.rank ~= mine.rank or p.max ~= mine.max then
    p.rank, p.max = mine.rank, mine.max
    changed = true
  end
  if next(learned) ~= nil and not SetsEqual(p.recipes or {}, learned) then
    p.recipes = learned
    p.scanned = ns.Now()
    changed = true
  end
  if outputsChanged then changed = true end
  if changed then Changed(rec) end
end

------------------------------------------------------------------------
-- Talents, spec and the raid buffs you can bring
------------------------------------------------------------------------
local function SpellName(id)
  if not id then return nil end
  if C_Spell and C_Spell.GetSpellName then return SafeCall(C_Spell.GetSpellName, id) end
  return (SafeCall(GetSpellInfo, id))
end

local function KnownNames()
  local out = {}
  local function Add(name) if type(name) == "string" and name ~= "" then out[name:lower()] = true end end

  -- spellbook (modern API, then classic API)
  local SB = C_SpellBook
  if SB and SB.GetNumSpellBookSkillLines then
    local bank = (Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player) or 0
    for i = 1, SafeCall(SB.GetNumSpellBookSkillLines) or 0 do
      local info = SafeCall(SB.GetSpellBookSkillLineInfo, i)
      if info and info.itemIndexOffset and info.numSpellBookItems then
        for slot = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
          Add(SafeCall(SB.GetSpellBookItemName, slot, bank))
        end
      end
    end
  elseif GetNumSpellTabs then
    for t = 1, SafeCall(GetNumSpellTabs) or 0 do
      local _, _, offset, num = SafeCall(GetSpellTabInfo, t)
      for slot = (offset or 0) + 1, (offset or 0) + (num or 0) do
        Add(SafeCall(GetSpellBookItemName or GetSpellName, slot, BOOKTYPE_SPELL or "spell"))
      end
    end
  end

  -- talents with at least one point (Talents.lua: the game's name on older
  -- clients; on Forever the spell's name, also for talents it couldn't put
  -- on the grid)
  local all = ns.Talents and ns.Talents.Read()
  for _, tree in ipairs(all or {}) do
    for _, t in ipairs(tree.talents) do
      if type(t.rank) == "number" and t.rank > 0 then Add(t.name or SpellName(t.spell)) end
    end
    for _, spell in ipairs(type(tree.spells) == "table" and tree.spells or {}) do Add(SpellName(spell)) end
  end
  return out, all ~= nil
end

-- Name and points spent in each tree, { { name, points }, ... } (Talents.lua);
-- empty while the game can't say. Also ns.TreePoints, for the character sheet
-- and the character panel.
local function TreePoints()
  local trees = {}
  local all = ns.Talents and ns.Talents.Read()
  for tab, t in ipairs(all or {}) do
    trees[tab] = { name = t.name or ("Tree " .. tab), points = tonumber(t.points) or 0 }
  end
  return trees
end
ns.TreePoints = TreePoints -- (Sheet.lua: points per tree in the character sheet)

local function ScanTalents(rec)
  local classFile = rec.class
  if not classFile then return false end

  -- spec (nothing known yet: keep the one we had)
  local ready = ns.Talents and ns.Talents.Read() ~= nil
  local trees = TreePoints()
  local best, bestPts, pts = nil, 0, {}
  for i, t in ipairs(trees) do
    pts[i] = t.points
    if t.points > bestPts then best, bestPts = i, t.points end
  end
  local spec
  if not ready then
    spec = rec.spec
  elseif best then
    spec = { tree = best, name = trees[best].name, points = table.concat(pts, "/") }
  elseif rec.spec then
    -- (no points in any tree: keep the spec we had rather than drop it)
    spec = rec.spec
  elseif GetSpecialization and GetSpecializationInfo then
    local idx = SafeCall(GetSpecialization)
    if idx and idx > 0 then
      local _, name = SafeCall(GetSpecializationInfo, idx)
      spec = { tree = idx, name = name or "?", points = "" }
    end
  end

  -- buffs
  local known, talentsKnown = KnownNames()
  local buffs = {}
  -- (talents not known yet: keep the buffs we had, some may come from them)
  if not talentsKnown then
    for id, v in pairs(rec.buffs or {}) do buffs[id] = v end
  end
  for _, b in ipairs(ns.BUFFS) do
    if b.classes[classFile] then
      local has = false
      for _, n in ipairs(b.detect or {}) do if known[n:lower()] then has = true break end end
      if not has and b.ids and IsPlayerSpell then
        for _, id in ipairs(b.ids) do if SafeCall(IsPlayerSpell, id) then has = true break end end
      end
      if has then buffs[b.id] = true end
    end
  end

  local changed = false
  local old = rec.spec
  if (spec and (not old or old.tree ~= spec.tree or old.points ~= spec.points or old.name ~= spec.name))
    or (old and not spec) then
    rec.spec = spec
    changed = true
  end
  if not SetsEqual(rec.buffs or {}, buffs) then
    rec.buffs = buffs
    changed = true
  end
  return changed
end
ns.ScanTalents = ScanTalents

------------------------------------------------------------------------
function ns.ScanAll(force)
  local rec = ns.MyRecord()
  if not rec then return end
  local a = ScanBasics(rec)
  local b = ScanSkills(rec, true)
  local c = ScanTalents(rec)
  if a or b or c or force or rec.ts == 0 then Changed(rec) end
end

-- recipe list fills in over a few events; wait for it to settle
local recipePending = false
local function QueueRecipeScan()
  if recipePending then return end
  recipePending = true
  C_Timer.After(1.5, function()
    recipePending = false
    ns.ScanRecipes()
  end)
end

ns.RegisterEvent("TRADE_SKILL_SHOW", QueueRecipeScan)
ns.RegisterEvent("TRADE_SKILL_LIST_UPDATE", QueueRecipeScan)
ns.RegisterEvent("NEW_RECIPE_LEARNED", QueueRecipeScan)

local skillPending = false
local function QueueSkillScan()
  if skillPending then return end
  skillPending = true
  C_Timer.After(2, function()
    skillPending = false
    ns.ScanAll()
  end)
end
ns.RegisterEvent("SKILL_LINES_CHANGED", QueueSkillScan)
ns.RegisterEvent("PLAYER_LEVEL_UP", QueueSkillScan)
-- (Talents.lua: our talents changed, or the game has only now said them)
ns.On("TALENTS_CHANGED", QueueSkillScan)
for _, e in ipairs({ "SPELLS_CHANGED", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE",
                     "ACTIVE_TALENT_GROUP_CHANGED", "LEARNED_SPELL_IN_TAB",
                     "LEARNED_SPELL_IN_SKILL_LINE" }) do
  ns.RegisterEvent(e, QueueSkillScan)
end
