-- Profession cooldowns FableHub tracks. This is a plain data file: edit it as
-- Forever adds or changes cooldowns.
--
-- A cooldown is one of:
--   spells  recipes that share one cooldown (knowing any of them counts)
--   item    a tool whose use has a cooldown (owning it counts)
-- prefix   recipe names starting with this also join the cooldown, in case
--          Forever adds recipes with new IDs (English clients only)
-- Spell and item IDs were checked against Wowhead's Forever database in
-- December 2026.

local _, ns = ...

ns.COOLDOWNS = {
  -- Forever splits transmutes in two (Wowhead Forever, December 2026): the
  -- greater ones (about 2 days) and the elemental ones (23 hours). Iron to
  -- Gold, Mithril to Truesilver (1 hour) and Elemental Fire (10 minutes) are
  -- too short to be worth tracking. Whether the transmutes in one group share
  -- a timer isn't known yet: the first one of a group you know is the one read.
  {
    id = "tgreater", name = "Transmute: Arcanite / Legionite", skillLine = 171, -- Alchemy
    spells = {
      17187,   -- Transmute: Arcanite
      1317279, -- Transmute: Legionite (new in Forever)
    },
  },
  {
    id = "telem", name = "Transmute: elementals", skillLine = 171, -- Alchemy
    spells = {
      17559, 17560, 17561, 17562, -- Air to Fire, Fire to Earth, Earth to Water, Water to Air
      17563, 17564, 17565, 17566, -- Undeath to Water, Water to Undeath, Life to Earth, Earth to Life
    },
  },
  {
    id = "mooncloth", name = "Mooncloth", skillLine = 197, -- Tailoring
    spells = { 18560 },
  },
  {
    id = "saltshaker", name = "Salt Shaker", skillLine = 165, -- Leatherworking
    item = 15846, makes = "Refined Deeprock Salt",
  },
}

-- lookups: by id, and which cooldown a recipe belongs to
ns.COOLDOWN_BY_ID, ns.COOLDOWN_OF_RECIPE = {}, {}
for _, cd in ipairs(ns.COOLDOWNS) do
  ns.COOLDOWN_BY_ID[cd.id] = cd
  for _, spell in ipairs(cd.spells or {}) do ns.COOLDOWN_OF_RECIPE[spell] = cd.id end
end
