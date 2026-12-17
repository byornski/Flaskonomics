-- Your consumables, in the order the /fko window lists them. Recipes are
-- Forever's, from in-game tooltips or the Warcraft Wiki.
--
-- This is the starting list: after the first load, the lists are saved and
-- edited in game (X on the window, + in search; /fko reset goes back
-- to this file).
--
-- Reagents are read from the game when it has the recipe, so an entry only
-- needs name and product. Reagents listed here are a fallback, and mark
-- vendor items. alt = true shows the entry as an alternative to the one
-- above it ("or ...").
--
-- vendor = true marks reagents bought from a vendor. Their price is the one
-- recorded when you last opened a merchant selling them, else price (in
-- copper, per item) if set, e.g. { id = 8925, count = 1, vendor = true,
-- price = 2000 }, else a guess of 4x the vendor sell price.
--
-- group is optional: /fko <group> lists every recipe in it.
--
-- tab picks which tab of the /fko window an entry is on (see
-- Flaskonomics_Tabs at the bottom). Entries without one are on the first tab.

Flaskonomics_Recipes = {
	{
		name = "Major Mana Potion",
		product = 13444,
		yield = 1,
		reagents = {
			{ id = 13463, count = 2 },               -- Dreamfoil
			{ id = 13467, count = 1 },               -- Icecap
			{ id = 8925,  count = 1, vendor = true }, -- Crystal Vial
		},
	},
	{
		name = "Flask of Distilled Wisdom",
		product = 13511,
		yield = 1,
		reagents = {
			{ id = 13463, count = 20 },              -- Dreamfoil
			{ id = 13467, count = 6 },               -- Icecap
			{ id = 13468, count = 1 },               -- Black Lotus
			{ id = 8925,  count = 1, vendor = true }, -- Crystal Vial
		},
	},
	{
		name = "Greater Mageblood Elixir",
		product = 250341,
		yield = 1,
		reagents = {
			{ id = 8839, count = 2 },                -- Blindweed
			{ id = 8836, count = 1 },                -- Arthas' Tears
			{ id = 8925, count = 1, vendor = true }, -- Crystal Vial
		},
	},
	{
		-- Enchanting; also needs a Runed Truesilver Rod (not consumed)
		name = "Lesser Mana Oil",
		product = 20747,
		yield = 1,
		reagents = {
			{ id = 11176, count = 1 },               -- Dream Dust
			{ id = 8831,  count = 1 },               -- Purple Lotus
			{ id = 8925,  count = 1, vendor = true }, -- Crystal Vial
		},
	},
	{
		name = "Sage's Tea",
		product = 249870,
		yield = 1,
		reagents = {
			{ id = 8766,  count = 1, vendor = true, price = 800 }, -- Morning Glory Dew (40s per 5)
			{ id = 13465, count = 2 },                              -- Mountain Silversage
		},
	},
	{
		name = "Wicked Smoothie",
		product = 249876,
		alt = true,
		yield = 1,
		reagents = {
			{ id = 8766, count = 1, vendor = true, price = 800 }, -- Morning Glory Dew (40s per 5)
			{ id = 3713, count = 4, vendor = true },              -- Soothing Spices
			{ id = 8146, count = 1 },                             -- Wicked Claw
		},
	},
	{
		-- From the Warcraft Wiki (after the 2026-12-11 hotfix)
		name = "Greater Cleric's Elixir",
		product = 250333,
		yield = 1,
		reagents = {
			{ id = 8836, count = 2 },                -- Arthas' Tears
			{ id = 8831, count = 1 },                -- Purple Lotus
			{ id = 8925, count = 1, vendor = true }, -- Crystal Vial
		},
	},
	{
		name = "Elixir of Sages",
		product = 250338,
		yield = 1,
		reagents = {
			{ id = 13463, count = 3 },               -- Dreamfoil
			{ id = 13464, count = 2 },               -- Golden Sansam
			{ id = 8925,  count = 1, vendor = true }, -- Crystal Vial
		},
	},
	{
		name = "Elixir of the Whale",
		product = 250348,
		alt = true,
		yield = 1,
		reagents = {
			{ id = 13463, count = 2 },               -- Dreamfoil
			{ id = 8846,  count = 1 },               -- Gromsblood
			{ id = 8925,  count = 1, vendor = true }, -- Crystal Vial
		},
	},
	{
		-- From the Warcraft Wiki (after the 2026-12-11 hotfix)
		name = "Elixir of the Phalanx",
		product = 250329,
		yield = 1,
		reagents = {
			{ id = 13464, count = 2 },               -- Golden Sansam
			{ id = 8838,  count = 2 },               -- Sungrass
			{ id = 8925,  count = 1, vendor = true }, -- Crystal Vial
		},
	},
	{
		name = "Troll's Blood Elixir",
		product = 3826,
		yield = 1,
		reagents = {
			{ id = 3357, count = 1 },                -- Liferoot
			{ id = 2453, count = 1 },                -- Bruiseweed
			{ id = 3372, count = 1, vendor = true }, -- Leaded Vial
		},
	},

	-- Leatherworking tab. No reagents listed: they're read from the game.
	{ name = "Rugged Armor Kit",        tab = "lw", product = 15564 },
	{ name = "Mystic Rugged Armor Kit", tab = "lw", product = 252487 },
	{ name = "Living Crown",            tab = "lw", product = 252561 },
	{ name = "Dawn Armor",              tab = "lw", product = 252483 },
}

-- Tabs of the /fko window, in order. The first is open by default.
Flaskonomics_Tabs = {
	{ key = "consumes", title = "Consumes" },
	{ key = "lw",       title = "Leatherworking" },
}

-- Presets for the Consumes tab, picked with the List: button. Each starts
-- with these items and is then yours to edit (X / + in search); Reset this
-- list in the menu puts it back. Reagents come from the game, so an item only
-- needs product (item ID) and name. alt = true shows an item as an
-- alternative to the one above it ("or ...").
-- Name of the starting Consumes list (the Flaskonomics_Recipes entries above).
Flaskonomics_DefaultListTitle = "Resto Druid"

-- Combat and Subtlety rogues use the same consumables.
local ROGUE = {
	-- Agility
	{ product = 13452,  name = "Elixir of the Mongoose" },
	{ product = 9187,   name = "Elixir of Greater Agility", alt = true },
	-- Strength, attack power
	{ product = 9206,   name = "Elixir of Greater Strength" },
	{ product = 246948, name = "Distilled Firewater" },
	-- Flasks
	{ product = 274275, name = "Flask of Natural Precision" },
	{ product = 274274, name = "Flask of Natural Aggression", alt = true },
	{ product = 274273, name = "Flask of Natural Accuracy", alt = true },
	{ product = 274276, name = "Flask of Natural Swiftness", alt = true },
	{ product = 13510,  name = "Flask of the Titans", alt = true },
	-- Food
	{ product = 13932,  name = "Poached Sunscale Salmon" },
	{ product = 13934,  name = "Mightfish Steak", alt = true },
	{ product = 250069, name = "Flank au Poivre", alt = true },
	{ product = 250072, name = "Swiftstrike Steak", alt = true },
	{ product = 12217,  name = "Dragonbreath Chili" },
	-- Poisons: main hand, off hand
	{ product = 8928,   name = "Instant Poison VI" },
	{ product = 8985,   name = "Deadly Poison IV" },
	-- Potions: single target, AoE
	{ product = 250943, name = "Major Frenzy Potion" },
	{ product = 250953, name = "Dragonfire Potion" },
	{ product = 250951, name = "Caustic Smog Potion", alt = true },
	-- Situational potions
	{ product = 250955, name = "Potion of Beast Slaying" },
	{ product = 9224,   name = "Potion of Demon Slaying" },
	{ product = 13458,  name = "Greater Nature Protection Potion" },
	{ product = 13459,  name = "Greater Shadow Protection Potion" },
	{ product = 5634,   name = "Free Action Potion" },
	-- Explosives
	{ product = 260814, name = "SAF-T Clever Dynamite" },
	{ product = 18641,  name = "Dense Dynamite" },
	{ product = 10646,  name = "Goblin Sapper Charge" },
	-- Stamina, energy
	{ product = 250335, name = "Elixir of Greater Fortitude" },
	{ product = 250329, name = "Elixir of the Phalanx" },
	{ product = 7676,   name = "Thistle Tea" },
	}

Flaskonomics_Presets = {
	{
	key = "mmhunter", title = "Marksman Hunter",
	items = {
		{ product = 274274, name = "Flask of Natural Aggression" },
		{ product = 13511,  name = "Flask of Distilled Wisdom", alt = true },
		{ product = 13452,  name = "Elixir of the Mongoose" },
		{ product = 250341, name = "Greater Mageblood Elixir" },
		{ product = 250335, name = "Elixir of Greater Fortitude" },
		{ product = 9179,   name = "Elixir of Greater Intellect" }, -- no mage buff
		{ product = 250338, name = "Elixir of Sages" },             -- no priest buff
		{ product = 250943, name = "Major Frenzy Potion" },
		{ product = 13444,  name = "Major Mana Potion" },
		{ product = 20747,  name = "Lesser Mana Oil" },
		{ product = 250072, name = "Swiftstrike Steak" },
		{ product = 12217,  name = "Dragonbreath Chili" },
		{ product = 18588,  name = "Ez-Thro Dynamite II" },
		{ product = 10646,  name = "Goblin Sapper Charge" },
	},
	},
	{ key = "combatrogue", title = "Combat Rogue", items = ROGUE },
	{ key = "subrogue",    title = "Subtlety Rogue", items = ROGUE },
	{
		key = "furywarrior", title = "Fury Warrior",
		items = {
			-- Food
			{ product = 20452,  name = "Smoked Desert Dumplings" },
			{ product = 250070, name = "Bear Bruscitti", alt = true },
			{ product = 250071, name = "Steaming Stag Steak", alt = true },
			{ product = 250065, name = "Savory Stag Sliders", alt = true },
			-- Weapon buffs (one per weapon)
			{ product = 12643,  name = "Dense Weightstone" },
			{ product = 12404,  name = "Dense Sharpening Stone", alt = true },
			{ product = 3829,   name = "Frost Oil", alt = true },
			{ product = 3824,   name = "Shadow Oil", alt = true },
			-- Flask
			{ product = 13510,  name = "Flask of the Titans" },
			-- Elixirs: strength, agility, attack power, physical damage
			{ product = 9206,   name = "Elixir of Greater Strength" },
			{ product = 250351, name = "Elixir of the Grizzly", alt = true },
			{ product = 13452,  name = "Elixir of the Mongoose" },
			{ product = 9187,   name = "Elixir of Greater Agility", alt = true },
			{ product = 246948, name = "Distilled Firewater" },
			{ product = 247755, name = "Elixir of Minor Force" },
			-- Armor and health (Phalanx covers both)
			{ product = 250329, name = "Elixir of the Phalanx" },
			{ product = 13445,  name = "Elixir of Greater Defense", alt = true },
			{ product = 250335, name = "Elixir of Greater Fortitude", alt = true },
			-- Health regeneration
			{ product = 3826,   name = "Troll's Blood Elixir" },
			-- Fire damage proc and its amplifiers
			{ product = 12217,  name = "Dragonbreath Chili" },
			{ product = 13454,  name = "Greater Arcane Elixir" },
			{ product = 9155,   name = "Arcane Elixir", alt = true },
			{ product = 6373,   name = "Elixir of Fire Power" },
		},
	},
}
