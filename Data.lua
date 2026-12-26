local _, ns = ...

-- The big tiles until the player chooses others, in order.
ns.DEFAULT_PINS = {
    10620,   -- Thorium Ore
    12363,   -- Arcane Crystal
    12365,   -- Dense Stone
    249426,  -- Pitchblende
}

-- Ores, stones and scarce materials: finding one identifies a mining node.
-- Highest tier first; this is also the display order.
local MATERIALS = {
    248815,  -- Heavy Thorium Ore (Heavy Thorium Vein)
    10620,   -- Thorium Ore
    249426,  -- Pitchblende (Truesilver, Dark Iron and all Thorium nodes)
    12365,   -- Dense Stone
    11370,   -- Dark Iron Ore
    11099,   -- Dark Iron Ore (sources disagree on which ID Forever uses)
    7911,    -- Truesilver Ore
    3858,    -- Mithril Ore
    249425,  -- Bauxite (Mithril)
    7912,    -- Solid Stone
    2776,    -- Gold Ore
    2772,    -- Iron Ore
    2838,    -- Heavy Stone
    249391,  -- Pyrite (Copper, Tin, Silver, Iron)
    2775,    -- Silver Ore
    2771,    -- Tin Ore
    2836,    -- Coarse Stone
    2770,    -- Copper Ore
    2835,    -- Rough Stone
    5833,    -- Indurium Ore
    4278,    -- Lesser Bloodstone Ore
    3340,    -- Incendicite Ore
    22203,   -- Large Obsidian Shard
    22202,   -- Small Obsidian Shard
}

-- Gems. They also drop from chests and mobs, so they do not identify a node.
-- Anything missing here (Torbernite, Fel Crystal) is still tracked when mined.
local GEMS = {
    12363,   -- Arcane Crystal
    12800,   -- Azerothian Diamond
    12361,   -- Blue Sapphire
    12364,   -- Huge Emerald
    12799,   -- Large Opal
    11382,   -- Blood of the Mountain
    11754,   -- Black Diamond
    19774,   -- Souldarite
    9262,    -- Black Vitriol
    7910,    -- Star Ruby
    7909,    -- Aquamarine
    3864,    -- Citrine
    1529,    -- Jade
    1705,    -- Lesser Moonstone
    1206,    -- Moss Agate
    1210,    -- Shadowgem
    818,     -- Tigerseye
    774,     -- Malachite
}

ns.NODE_ITEMS, ns.RANK, ns.KNOWN = {}, {}, {}
for i, id in ipairs(MATERIALS) do ns.NODE_ITEMS[id] = true; ns.RANK[id] = i; ns.KNOWN[i] = id end
for i, id in ipairs(GEMS) do ns.RANK[id] = #MATERIALS + i; ns.KNOWN[#MATERIALS + i] = id end

-- Smelting, highest first. Reagents are what comes out of the ground (Bronze and
-- Steel are given in ore, not in the bars smelted on the way); coal is bought.
local COPPER, TIN, IRON, PITCHBLENDE = 2770, 2771, 2772, 249426
ns.SMELTS = {
    { bar = 251291, skill = 300, ore = { [248815] = 1 }, forge = "Molten Foundry" },       -- Heavy Thorium
    { bar = 249726, skill = 275, ore = { [PITCHBLENDE] = 2 }, coal = 1 },                  -- Azerothium
    { bar = 12359, skill = 250, ore = { [10620] = 1 } },                                   -- Thorium
    { bar = 11371, skill = 230, ore = { [11370] = 8 }, forge = "Black Forge" },            -- Dark Iron
    { bar = 11371, skill = 230, ore = { [11099] = 8 }, forge = "Black Forge" },
    { bar = 6037, skill = 230, ore = { [7911] = 1 } },                                     -- Truesilver
    { bar = 3860, skill = 175, ore = { [3858] = 1 } },                                     -- Mithril
    { bar = 3859, skill = 165, ore = { [IRON] = 1 }, coal = 1 },                           -- Steel
    { bar = 3577, skill = 155, ore = { [2776] = 1 } },                                     -- Gold
    { bar = 3575, skill = 125, ore = { [IRON] = 1 } },                                     -- Iron
    { bar = 2842, skill = 75, ore = { [2775] = 1 } },                                      -- Silver
    { bar = 2841, skill = 65, ore = { [COPPER] = 1, [TIN] = 1 }, makes = 2 },              -- Bronze
    { bar = 3576, skill = 65, ore = { [TIN] = 1 } },                                       -- Tin
    { bar = 2840, skill = 1, ore = { [COPPER] = 1 } },                                     -- Copper
}
