-- Flaskonomics: prices recipes from your last auction house scan, read from
-- Auctioneer or Auctionator. Reagents are costed by buying the cheapest
-- listings first; anything the scan can't cover falls back to a market value.

local AH_CUT = 0.05

local abs, floor, min, max = math.abs, math.floor, math.min, math.max
local format, sort = string.format, table.sort

-- Forever moved these into C_Item.
local RawGetItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
-- Item details don't change, but the game can briefly return nothing for
-- items it knows while it's busy loading lots of others (e.g. during a
-- search). Keep what we've been given so prices and names don't flicker.
local itemInfoCache = {}
local function GetItemInfo(item)
	local cached = itemInfoCache[item]
	if cached then return unpack(cached, 1, cached.n) end
	local n = select("#", RawGetItemInfo(item))
	local info = { n = n, RawGetItemInfo(item) }
	if info[1] then itemInfoCache[item] = info end
	return unpack(info, 1, n)
end
local GetItemCount = (C_Item and C_Item.GetItemCount) or GetItemCount
local GetItemIcon = (C_Item and C_Item.GetItemIconByID) or GetItemIcon

local function ItemName(id)
	local name = GetItemInfo(id)
	return name or ("item " .. id)
end

local GOLD_ICON = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER_ICON = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"

local function Coins(copper)
	copper = floor(copper + 0.5)
	local sign = copper < 0 and "-" or ""
	copper = abs(copper)
	-- Gold to 2dp with the coin icon, e.g. 22g 03s 96c -> 22.04 gold; under
	-- 1g, silver to 2dp instead, e.g. 52s 37c -> 52.37 silver.
	if copper < 10000 then
		return format("%s%.2f%s", sign, copper / 100, SILVER_ICON)
	end
	return format("%s%.2f%s", sign, copper / 10000, GOLD_ICON)
end

-- Price sources. Each gives Listings(id): current auctions as
-- { unit, count }, cheapest first; MarketValue(id): a price to fall back on;
-- and optionally FindItemID(name).

-- Auctioneer: every listing from the last scan, so bulk buys are costed
-- listing by listing.
local Auctioneer = { key = "auctioneer", title = "Auctioneer" }

function Auctioneer.Available()
	return AucAdvanced and AucAdvanced.API and true or false
end

-- Use the same auction data Auctioneer's own tooltip shows. In a neutral
-- zone the current key can point at an empty neutral scan, while the display
-- key follows Auctioneer's "always show home faction" setting.
local function ServerKey()
	local res = AucAdvanced and AucAdvanced.Resources
	return res and res.ServerKeyDisplay
end

-- Querying Auctioneer's scan makes it load and unpack the whole scan if it
-- hasn't yet, which can take long enough for the game to abort it ("script
-- ran too long") and leave the scan half loaded. So only query once
-- Auctioneer has loaded it itself (it does when you open the auction house).
local function ScanReady()
	if not Auctioneer.Available() then return false end
	if not (C_AddOns and C_AddOns.IsAddOnLoaded("Auc-ScanData")) then return false end
	local util = AucAdvanced.Modules and AucAdvanced.Modules.Util
	local scan = util and util.ScanData
	return scan and scan.GetAddOnInfo and scan.GetAddOnInfo() and true or false
end

function Auctioneer.MarketValue(id)
	-- Pass Auctioneer the link: given a bare ID it looks the item up itself
	-- and gives up if the game doesn't answer.
	local _, link = GetItemInfo(id)
	return AucAdvanced.API.GetMarketValue(link or id, ServerKey())
end

function Auctioneer.Listings(id)
	local out = {}
	if not ScanReady() then return out end
	local Const = AucAdvanced.Const
	local results = AucAdvanced.API.QueryImage({ itemId = id }, ServerKey())
	for _, auc in ipairs(results or {}) do
		local buyout, count = auc[Const.BUYOUT], auc[Const.COUNT] or 1
		if buyout and buyout > 0 and count > 0 then
			out[#out + 1] = { unit = buyout / count, count = count }
		end
	end
	sort(out, function(a, b) return a.unit < b.unit end)
	return out
end

function Auctioneer.FindItemID(name)
	if not ScanReady() then return end
	local Const, key = AucAdvanced.Const, name:lower()
	for _, auc in ipairs(AucAdvanced.API.QueryImage({ name = name }, ServerKey()) or {}) do
		if auc[Const.NAME] and auc[Const.NAME]:lower() == key then return auc[Const.ITEMID] end
	end
end

-- Auctionator: only the lowest buyout per item, so a bulk buy is costed at
-- that price throughout. A price not seen in today's scans is treated as an
-- estimate.
local Auctionator_ = { key = "auctionator", title = "Auctionator" }
local CALLER = "Flaskonomics"

local function AuctionatorAPI()
	return Auctionator and Auctionator.API and Auctionator.API.v1
end

function Auctionator_.Available()
	return AuctionatorAPI() and AuctionatorAPI().GetAuctionPriceByItemID and true or false
end

local function AuctionatorPrice(id)
	local api = AuctionatorAPI()
	local ok, price = pcall(api.GetAuctionPriceByItemID, CALLER, id)
	if not ok or not price or price <= 0 then return end
	local age
	if api.GetAuctionAgeByItemID then
		local okAge, days = pcall(api.GetAuctionAgeByItemID, CALLER, id)
		if okAge then age = days end
	end
	return price, age
end

function Auctionator_.Listings(id)
	local price, age = AuctionatorPrice(id)
	-- Seen today (age 0): a current listing. Unknown age counts as current.
	if price and (not age or age == 0) then
		return { { unit = price, count = math.huge } }
	end
	return {}
end

function Auctionator_.MarketValue(id)
	return (AuctionatorPrice(id))
end

local SOURCES = { Auctioneer, Auctionator_ }

-- The source in use: the one chosen with /fko source if it's installed,
-- else the first installed one.
local function Source()
	local chosen = FlaskonomicsSettings and FlaskonomicsSettings.priceSource
	for _, src in ipairs(SOURCES) do
		if src.key == chosen and src.Available() then return src end
	end
	for _, src in ipairs(SOURCES) do
		if src.Available() then return src end
	end
end

local function MarketValue(id)
	local src = Source()
	return src and src.MarketValue(id)
end

-- Current auctions for an item as { unit, count }, cheapest first.
local function Listings(id)
	local src = Source()
	return src and src.Listings(id) or {}
end

-- Cost of buying qty of an item. Second return is true if any of it had to
-- be estimated rather than taken from scanned listings.
local function BuyCost(reagent, qty)
	if reagent.vendor then
		-- Price seen at a merchant, then the recipe's price, then a guess.
		local price = FlaskonomicsVendorPrices[reagent.id] or reagent.price
		if price then return price * qty, false end
		local sell = select(11, GetItemInfo(reagent.id))
		return (sell or 0) * 4 * qty, true
	end

	local vendor = FlaskonomicsVendorPrices[reagent.id]
	if vendor then return vendor * qty, false end

	local total, left = 0, qty
	for _, l in ipairs(Listings(reagent.id)) do
		local take = min(left, l.count)
		total = total + take * l.unit
		left = left - take
		if left == 0 then return total, false end
	end
	local market = MarketValue(reagent.id)
	if not market then
		-- Probably a vendor item not seen at a merchant yet; guess its price.
		local sell = select(11, GetItemInfo(reagent.id))
		if not sell or sell == 0 then return nil end
		market = sell * 4
	end
	return total + left * market, true
end

-- Price to list one product at: undercut the cheapest auction by 1c.
local function SellPrice(id)
	if not id then return end
	local listings = Listings(id)
	if listings[1] then
		return max(listings[1].unit - 1, 1), false
	end
	return MarketValue(id), true
end

-- An entry with no reagents (no recipe in the game or Recipes.lua) has no
-- cost, and shows as missing prices.
local function Evaluate(recipe, crafts)
	recipe = Flaskonomics_LiveRecipe(recipe)
	local lines, cost, estimated = {}, recipe.reagents and 0, false
	for _, r in ipairs(recipe.reagents or {}) do
		local c, est
		if r.id then c, est = BuyCost(r, r.count * crafts) end
		if not c then
			lines[#lines + 1] = { r, nil }
			cost = nil
		else
			lines[#lines + 1] = { r, c, est }
			if cost then cost = cost + c end
			estimated = estimated or est
		end
	end
	local made = crafts * (recipe.yield or 1)
	local sell, sellEst = SellPrice(recipe.product)
	return {
		lines = lines,
		each = cost and cost / made,
		estimated = estimated,
		sell = sell,
		sellEst = sellEst,
		net = sell and sell * (1 - AH_CUT),
		made = made,
	}
end

local function Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage(msg)
end

local function Report(recipe, crafts)
	local e = Evaluate(recipe, crafts)
	Print(format("|cff33ff99Flaskonomics|r %s x%d", recipe.name, e.made))
	for _, l in ipairs(e.lines) do
		local r, c, est = l[1], l[2], l[3]
		local name = format("%s x%d", ItemName(r.id), r.count * crafts)
		if c then
			Print(format("   %s: %s%s", name, Coins(c), est and " |cffffff00(est)|r" or ""))
		else
			Print(format("   %s: |cffff4040no price data|r", name))
		end
	end
	if not e.each then
		Print("   Can't price this recipe. Run an auction house scan first.")
		return
	end
	Print(format("   Cost: %s each%s", Coins(e.each), e.estimated and " |cffffff00(includes estimates)|r" or ""))
	if not e.sell then
		Print("   No sale price data for " .. ItemName(recipe.product) .. ".")
		return
	end
	Print(format("   Sell at %s%s, %s after AH cut", Coins(e.sell),
		e.sellEst and " |cffffff00(market value)|r" or "", Coins(e.net)))
	local profit = e.net - e.each
	local colour = profit >= 0 and "|cff40ff40" or "|cffff4040"
	Print(format("   Profit: %s%s|r each, %s%s|r total", colour, Coins(profit), colour, Coins(profit * e.made)))
	if not e.sellEst then
		Print(format("   Buying instead of crafting would cost %s each", Coins(e.sell + 1)))
	end
end

local function Summary(recipe, crafts)
	local e = Evaluate(recipe, crafts)
	Print(format("|cff33ff99%s|r x%d", recipe.name, e.made))
	if not e.each then
		Print("   |cffff4040no price data|r")
		return
	end
	local est = "|cffffff00*|r"
	local line = format("   cost %s%s", Coins(e.each), e.estimated and est or "")
	if e.sell then
		local profit = e.net - e.each
		local colour = profit >= 0 and "|cff40ff40" or "|cffff4040"
		line = format("%s, sells %s%s, profit %s%s|r each", line, Coins(e.sell),
			e.sellEst and est or "", colour, Coins(profit))
	end
	Print(line)
end

-- /fko source [auctioneer|auctionator]: show or choose the price source.
function Flaskonomics_SetSource(key)
	local installed = {}
	for _, src in ipairs(SOURCES) do
		if src.Available() then installed[#installed + 1] = src.title end
		if key ~= "" and src.key == key then
			if not src.Available() then
				Print(format("|cff33ff99Flaskonomics|r %s isn't loaded.", src.title))
				return
			end
			FlaskonomicsSettings.priceSource = key
			if Flaskonomics_RefreshWindow then Flaskonomics_RefreshWindow() end
		end
	end
	local src = Source()
	Print(format("|cff33ff99Flaskonomics|r Prices from: %s. Installed: %s. Change with /fko source auctioneer or /fko source auctionator.",
		src and src.title or "none", #installed > 0 and table.concat(installed, ", ") or "neither"))
end

SLASH_FLASKONOMICS1 = "/flaskonomics"
SLASH_FLASKONOMICS2 = "/fko"
SLASH_FLASKONOMICS3 = "/craftcost" -- the old name
SlashCmdList.FLASKONOMICS = function(msg)
	local source = msg:match("^%s*source%s*(%a*)%s*$")
	if source then
		Flaskonomics_SetSource(source:lower())
		return
	end
	if not Source() then
		Print("|cff33ff99Flaskonomics|r Needs Auctioneer or Auctionator for prices; neither is loaded.")
		return
	end
	if msg:match("^%s*$") then
		Flaskonomics_ToggleWindow()
		return
	end
	local searchText = msg:match("^%s*search%s*(.-)%s*$")
	if searchText then
		Flaskonomics_OpenSearch(searchText)
		return
	end
	if msg:match("^%s*reset%s*$") then
		Flaskonomics_ResetList()
		Print("|cff33ff99Flaskonomics|r Lists reset to Recipes.lua.")
		return
	end
	if msg:match("^%s*sync%s*$") then
		Flaskonomics_FindRecipes(true)
		return
	end
	if msg:match("^%s*ui%s*$") then
		Flaskonomics_DebugUI()
		return
	end
	local lookup = msg:match("^%s*id%s+(.-)%s*$")
	if lookup then
		Flaskonomics_DebugLookup(lookup)
		return
	end
	local rest = msg:match("^%s*detail%s+(.*)$") or msg:match("^%s*detail%s*$") and ""
	local detail = rest ~= nil
	msg = rest or msg
	local crafts, filter = msg:match("^%s*(%d+)%s*(.-)%s*$")
	crafts = tonumber(crafts)
	if not crafts then
		crafts, filter = 1, msg:match("^%s*(.-)%s*$")
	end
	crafts = max(crafts, 1)
	filter = filter:lower()

	-- An item link, or a name that isn't in Recipes.lua: look it up in the game.
	local linked = tonumber(filter:match("item:(%d+)"))
	if linked then
		local recipe
		for _, r in ipairs(Flaskonomics_Recipes) do
			if r.product == linked and r.reagents then recipe = r end
		end
		recipe = recipe or Flaskonomics_GameRecipe(linked)
		if recipe then
			Report(recipe, crafts)
		else
			Print("|cff33ff99Flaskonomics|r No recipe found for " .. ItemName(linked) .. ".")
		end
		return
	end

	local found = false
	for _, recipe in ipairs(Flaskonomics_Recipes) do
		if filter == "" or recipe.group == filter or recipe.tab == filter or recipe.name:lower():find(filter, 1, true) then
			found = true
			if detail then
				Report(recipe, crafts)
			else
				Summary(recipe, crafts)
			end
		end
	end
	if not found and filter ~= "" then
		found = Flaskonomics_ReportByName(filter, crafts)
	end
	if not found then
		Print("|cff33ff99Flaskonomics|r No recipe matches \"" .. filter .. "\". Usage: /fko (window), /fko [detail] [crafts] [name]")
	end
end

local function DefaultTab()
	return Flaskonomics_Tabs and Flaskonomics_Tabs[1] and Flaskonomics_Tabs[1].key or "consumes"
end

-- Tooltip: show craft cost and profit on products, and on the recipe items
-- that teach them (matched by name, e.g. "Pattern: Dawn Armor").
local byProduct, byName = {}, {}
local function RebuildIndex()
	wipe(byProduct)
	wipe(byName)
	for _, recipe in ipairs(Flaskonomics_Recipes) do
		if recipe.reagents then
			byProduct[recipe.product] = recipe
			byName[recipe.name:lower()] = recipe
		end
	end
end
RebuildIndex()

-- Your lists: which items are on which tab, in order. Saved in
-- FlaskonomicsSettings.list as { product, name, tab, alt } and edited with the
-- X on the window and + in search. Recipes.lua is the starting list, and
-- still supplies fallback reagents and vendor markings for its items.
local fileRecipes = {}
for _, recipe in ipairs(Flaskonomics_Recipes) do fileRecipes[#fileRecipes + 1] = recipe end
local fileByProduct = {}
for _, recipe in ipairs(fileRecipes) do fileByProduct[recipe.product] = recipe end

local function DefaultList()
	local list = {}
	for _, r in ipairs(fileRecipes) do
		list[#list + 1] = { product = r.product, name = r.name, tab = r.tab, alt = r.alt }
	end
	return list
end

-- Rebuild Flaskonomics_Recipes (in place: other code holds the table) from the
-- saved list.
local function ApplyList()
	wipe(Flaskonomics_Recipes)
	for _, e in ipairs(FlaskonomicsSettings.list) do
		local base = fileByProduct[e.product]
		Flaskonomics_Recipes[#Flaskonomics_Recipes + 1] = {
			name = e.name or (base and base.name) or ItemName(e.product),
			product = e.product,
			tab = e.tab,
			alt = e.alt,
			group = base and base.group,
			yield = base and base.yield,
			reagents = base and base.reagents,
		}
	end
	RebuildIndex()
	if Flaskonomics_RefreshWindow then Flaskonomics_RefreshWindow() end
end

function Flaskonomics_LoadList()
	FlaskonomicsSettings.list = FlaskonomicsSettings.list or DefaultList()
	ApplyList()
end

function Flaskonomics_ResetList()
	FlaskonomicsSettings.list = DefaultList()
	FlaskonomicsSettings.seeded = nil
	FlaskonomicsSettings.consumeSet = nil
	ApplyList()
end

local function SameTab(a, b) return (a or DefaultTab()) == (b or DefaultTab()) end

function Flaskonomics_InList(product, tab)
	for _, e in ipairs(FlaskonomicsSettings.list or {}) do
		if e.product == product and SameTab(e.tab, tab) then return true end
	end
	return false
end

function Flaskonomics_AddEntry(product, name, tab)
	if not product or Flaskonomics_InList(product, tab) then return end
	if tab == DefaultTab() then tab = nil end
	tinsert(FlaskonomicsSettings.list, { product = product, name = name, tab = tab })
	ApplyList()
end

-- Presets: the Consumes tab shows one of several lists: the starting one
-- (Flaskonomics_DefaultListTitle, e.g. Resto Druid) or a class preset. A preset's entries are saved with tab "consumes:<preset key>".
function Flaskonomics_ListKey(tabKey)
	local set = FlaskonomicsSettings and FlaskonomicsSettings.consumeSet
	if tabKey == DefaultTab() and set then return DefaultTab() .. ":" .. set end
	return tabKey
end

local function PresetByKey(key)
	for _, p in ipairs(Flaskonomics_Presets or {}) do
		if p.key == key then return p end
	end
end

local function SeedPreset(key)
	local list, listKey = FlaskonomicsSettings.list, DefaultTab() .. ":" .. key
	for _, item in ipairs(PresetByKey(key).items) do
		tinsert(list, { product = item.product, name = item.name, tab = listKey, alt = item.alt })
	end
	-- An empty preset (items not filled in yet) seeds again next time.
	FlaskonomicsSettings.seeded = FlaskonomicsSettings.seeded or {}
	FlaskonomicsSettings.seeded[key] = #PresetByKey(key).items > 0 or nil
end

-- key nil = the starting list.
function Flaskonomics_SelectPreset(key)
	if key and not PresetByKey(key) then return end
	FlaskonomicsSettings.seeded = FlaskonomicsSettings.seeded or {}
	if key and not FlaskonomicsSettings.seeded[key] then SeedPreset(key) end
	FlaskonomicsSettings.consumeSet = key
	ApplyList()
end

-- Put the Consumes list on show back how it started.
function Flaskonomics_ResetPreset()
	local key = FlaskonomicsSettings.consumeSet
	local listKey = Flaskonomics_ListKey(DefaultTab())
	local list = FlaskonomicsSettings.list
	for i = #list, 1, -1 do
		if SameTab(list[i].tab, listKey) then table.remove(list, i) end
	end
	if key then
		SeedPreset(key)
	else
		for _, e in ipairs(DefaultList()) do
			if SameTab(e.tab, DefaultTab()) then tinsert(list, e) end
		end
	end
	ApplyList()
end

function Flaskonomics_PresetTitle()
	local p = PresetByKey(FlaskonomicsSettings and FlaskonomicsSettings.consumeSet)
	return p and p.title or Flaskonomics_DefaultListTitle or "My list"
end

function Flaskonomics_RemoveEntry(product, tab)
	local list = FlaskonomicsSettings.list
	for i, e in ipairs(list) do
		if e.product == product and SameTab(e.tab, tab) then
			-- If this headed an "or" group, the next item takes its place.
			if not e.alt and list[i + 1] and list[i + 1].alt then list[i + 1].alt = nil end
			table.remove(list, i)
			break
		end
	end
	-- Forget counts for items no longer on any list.
	local stillListed = false
	for _, e in ipairs(list) do
		if e.product == product then stillListed = true end
	end
	if not stillListed then
		FlaskonomicsWanted[product] = nil
		FlaskonomicsShopping.buy[product] = nil
		FlaskonomicsShopping.craft[product] = nil
	end
	ApplyList()
end

local RECIPE_PREFIXES = { "Recipe", "Pattern", "Formula", "Plans", "Schematic", "Manual" }

local function RecipeForItem(id)
	if byProduct[id] then return byProduct[id] end
	local name = GetItemInfo(id)
	if not name then return end
	for _, prefix in ipairs(RECIPE_PREFIXES) do
		local taught = name:match("^" .. prefix .. ": (.+)$")
		if taught then return byName[taught:lower()] end
	end
end

-- Item names to IDs, from the item cache, merchants, or Auctioneer's scan.
local function ItemIDByName(name)
	local key = name:lower()
	if FlaskonomicsItemIDs[key] then return FlaskonomicsItemIDs[key] end
	local _, link = GetItemInfo(name)
	local id = link and tonumber(link:match("item:(%d+)"))
	local src = Source()
	if not id and src and src.FindItemID then id = src.FindItemID(name) end
	FlaskonomicsItemIDs[key] = id
	return id
end

-- Handles both |cffRRGGBB and Forever's named |cnNAME: colour codes.
local function StripColour(text)
	return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", ""))
end

local lastReagentText

function Flaskonomics_DebugLookup(name)
	local function P(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Flaskonomics|r " .. msg) end
	local src = Source()
	P("Price source: " .. (src and src.title or "none") .. (src == Auctioneer and (", data " .. tostring(ServerKey())) or ""))
	P("Last reagent line read: " .. (lastReagentText and lastReagentText:gsub("|", "||") or "none"))
	P("Saved ID for \"" .. name .. "\": " .. tostring(FlaskonomicsItemIDs[name:lower()]))
	local _, link = GetItemInfo(name)
	P("Item cache: " .. (link and link:gsub("|", "||") or "not cached"))
	if src == Auctioneer then
		P("Scan loaded: " .. tostring(ScanReady()))
		local results = ScanReady() and AucAdvanced.API.QueryImage({ name = name }, ServerKey()) or {}
		local Const = AucAdvanced.Const
		P("Scan name matches: " .. #results)
		for i = 1, min(#results, 3) do
			P(format("   %s = item %s", tostring(results[i][Const.NAME]), tostring(results[i][Const.ITEMID])))
		end
	end
	local id = ItemIDByName(name)
	P("Resolved ID: " .. tostring(id))
	if id then
		local cost = BuyCost({ id = id }, 1)
		P("Price for 1: " .. (cost and Coins(cost) or "none"))
	end
end

-- Build a recipe from a recipe item's tooltip: the line after "Teaches you
-- how to craft X." lists the reagents, e.g. "Rugged Leather (20), Rune Thread".
local function RecipeFromTooltip(tooltip)
	local tipName = tooltip:GetName()
	if not tipName then return end
	local product, reagentText
	for i = 2, tooltip:NumLines() do
		local line = _G[tipName .. "TextLeft" .. i]
		local text = line and line:GetText()
		if text then
			if product then
				lastReagentText = text
				reagentText = StripColour(text)
				break
			end
			text = StripColour(text)
			product = text:match("Teaches you how to %a+ (.-)%.%s*$")
		end
	end
	if not reagentText then return end

	local reagents = {}
	for piece in (reagentText .. ", "):gmatch("(.-), ") do
		piece = piece:match("^%s*(.-)%s*$")
		local name, count = piece:match("^(.-)%s*%((%d+)%)$")
		name = name or piece
		reagents[#reagents + 1] = { id = ItemIDByName(name), count = tonumber(count) or 1, label = name }
	end
	return { name = product, product = ItemIDByName(product), yield = 1, reagents = reagents }
end

-- /fko <name> for an item not in Recipes.lua: an exact name, else up
-- to 5 craftable items whose names contain it.
function Flaskonomics_ReportByName(filter, crafts)
	local recipe = Flaskonomics_GameRecipe(ItemIDByName(filter))
	if recipe then
		Report(recipe, crafts)
		return true
	end
	local matches, uncached = {}, 0
	for item in pairs(FlaskonomicsSettings.recipeMap or {}) do
		local name = GetItemInfo(item)
		if not name then
			uncached = uncached + 1
		elseif name:lower():find(filter, 1, true) then
			matches[#matches + 1] = { item = item, name = name }
		end
	end
	sort(matches, function(a, b) return a.name < b.name end)
	for i = 1, min(#matches, 5) do
		recipe = Flaskonomics_GameRecipe(matches[i].item)
		if recipe then Report(recipe, crafts) end
	end
	if #matches > 5 then
		Print(format("|cff33ff99Flaskonomics|r ...and %d more. Be more specific, or shift-click the item.", #matches - 5))
	end
	if #matches == 0 and uncached > 0 then
		Print("|cff33ff99Flaskonomics|r Not found yet: the game is still loading item names. Try again in a moment, or shift-click the item.")
		return true
	end
	return #matches > 0
end

-- "Pattern: Truesilver Breastplate" -> the game's recipe for the breastplate.
local function TaughtGameRecipe(id)
	local name = GetItemInfo(id)
	if not name then return end
	for _, prefix in ipairs(RECIPE_PREFIXES) do
		local taught = name:match("^" .. prefix .. ": (.+)$")
		if taught then
			local item = ItemIDByName(taught)
			if not item then
				-- Not in the item cache: look among craftable items by name.
				local key = taught:lower()
				for craftable in pairs(FlaskonomicsSettings.recipeMap or {}) do
					local n = GetItemInfo(craftable)
					if n and n:lower() == key then
						item = craftable
						FlaskonomicsItemIDs[key] = craftable
						break
					end
				end
			end
			return Flaskonomics_GameRecipe(item)
		end
	end
end

-- Tooltips get redrawn often; reuse an evaluation for a couple of seconds.
local tipCache = {}

local function AddTooltip(tooltip, id)
	if not id or not Source() then return end
	local cached = tipCache[id]
	local e
	if cached and GetTime() - cached.time < 2 then
		e = cached.e
	else
		local recipe = RecipeForItem(id) or Flaskonomics_GameRecipe(id) or TaughtGameRecipe(id) or RecipeFromTooltip(tooltip)
		e = recipe and Evaluate(recipe, 1) or false
		tipCache[id] = { time = GetTime(), e = e }
	end
	if not e then return end
	tooltip:AddLine(" ")
	tooltip:AddLine("|cff33ff99Flaskonomics|r")
	if not e.each then
		local missing = {}
		for _, l in ipairs(e.lines) do
			if not l[2] then missing[#missing + 1] = l[1].label or ItemName(l[1].id) end
		end
		tooltip:AddLine("No price for " .. table.concat(missing, ", "), 1, 0.25, 0.25, true)
		tooltip:Show()
		return
	end
	tooltip:AddDoubleLine("|cff33ff99Craft cost|r", Coins(e.each), 1, 1, 1, 1, 1, 1)
	if e.net then
		local profit = e.net - e.each
		local g = profit >= 0 and 1 or 0.25
		tooltip:AddDoubleLine("|cff33ff99Craft profit|r", Coins(profit), 1, 1, 1, 1 - g + 0.25, g, 0.25)
	end
	tooltip:Show()
end

if TooltipDataProcessor and Enum and Enum.TooltipDataType then
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
		if tooltip == GameTooltip or tooltip == ItemRefTooltip then
			AddTooltip(tooltip, data and data.id)
		end
	end)
else
	local function OnSetItem(tooltip)
		local _, link = tooltip:GetItem()
		AddTooltip(tooltip, link and tonumber(link:match("item:(%d+)")))
	end
	GameTooltip:HookScript("OnTooltipSetItem", OnSetItem)
	ItemRefTooltip:HookScript("OnTooltipSetItem", OnSetItem)
end

-- Profession window: a panel showing cost, sale price and profit for the
-- selected recipe. Forever uses the modern ProfessionsFrame and C_TradeSkillUI;
-- Classic uses TradeSkillFrame (and CraftFrame for enchanting) with the
-- GetTradeSkill*/GetCraft* functions.

local function ItemIDFromLink(link)
	return link and tonumber(link:match("item:(%d+)"))
end

-- Classic: recipes are indexes into the open trade skill list.
local function ClassicRecipe(fns, index)
	if not index or index <= 0 then return end
	local numReagents = fns.numReagents(index)
	if not numReagents or numReagents == 0 then return end -- a category header
	local reagents = {}
	for r = 1, numReagents do
		local name, _, count = fns.reagentInfo(index, r)
		local id = ItemIDFromLink(fns.reagentLink(index, r)) or (name and ItemIDByName(name))
		reagents[#reagents + 1] = { id = id, count = count or 1, label = name }
	end
	local low, high = fns.numMade(index)
	return {
		product = ItemIDFromLink(fns.itemLink(index)), -- nil for enchants
		yield = ((low or 1) + (high or low or 1)) / 2,
		reagents = reagents,
	}
end

local tradeSkillFns = {
	numReagents = function(i) return GetTradeSkillNumReagents(i) end,
	reagentInfo = function(i, r) return GetTradeSkillReagentInfo(i, r) end,
	reagentLink = function(i, r) return GetTradeSkillReagentItemLink(i, r) end,
	itemLink = function(i) return GetTradeSkillItemLink(i) end,
	numMade = function(i) return GetTradeSkillNumMade(i) end,
}

local craftFns = {
	numReagents = function(i) return GetCraftNumReagents(i) end,
	reagentInfo = function(i, r) return GetCraftReagentInfo(i, r) end,
	reagentLink = function(i, r) return GetCraftReagentItemLink(i, r) end,
	itemLink = function(i) return GetCraftItemLink(i) end,
	numMade = function() return 1, 1 end,
}

-- Modern: recipes are recipe IDs.
local selectedRecipeID -- set by the recipe list's selection event, if it fires

local function SchematicForm()
	local page = ProfessionsFrame and ProfessionsFrame.CraftingPage
	return page and page.SchematicForm
end

local function SelectedRecipeID()
	local form = SchematicForm()
	if form then
		if form.GetRecipeInfo then
			local ok, info = pcall(form.GetRecipeInfo, form)
			if ok and type(info) == "table" and info.recipeID then return info.recipeID end
		end
		local info = form.currentRecipeInfo or form.recipeInfo
		if type(info) == "table" and info.recipeID then return info.recipeID end
	end
	return selectedRecipeID
end

local function ModernRecipe(recipeID)
	local ts = C_TradeSkillUI
	if not recipeID or not ts then return end
	local reagents, product, low, high = {}, nil, 1, 1

	local ok, schematic = false, nil
	if ts.GetRecipeSchematic then ok, schematic = pcall(ts.GetRecipeSchematic, recipeID, false) end
	if ok and type(schematic) == "table" then
		for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
			-- Skip optional and finishing reagent slots.
			local basic = slot.required ~= false
				and (not slot.reagentType or not Enum.CraftingReagentType
					or slot.reagentType == Enum.CraftingReagentType.Basic)
			local reagent = slot.reagents and slot.reagents[1]
			if basic and reagent then
				local id = reagent.itemID
				reagents[#reagents + 1] = { id = id, count = slot.quantityRequired or 1, label = id and GetItemInfo(id) }
			end
		end
		product = schematic.outputItemID
		low, high = schematic.quantityMin or 1, schematic.quantityMax or schematic.quantityMin or 1
	elseif ts.GetRecipeNumReagents then
		for r = 1, ts.GetRecipeNumReagents(recipeID) or 0 do
			local name, _, count = ts.GetRecipeReagentInfo(recipeID, r)
			local id = ItemIDFromLink(ts.GetRecipeReagentItemLink(recipeID, r)) or (name and ItemIDByName(name))
			reagents[#reagents + 1] = { id = id, count = count or 1, label = name }
		end
		product = ts.GetRecipeItemLink and ItemIDFromLink(ts.GetRecipeItemLink(recipeID))
		if ts.GetRecipeNumItemsProduced then
			low, high = ts.GetRecipeNumItemsProduced(recipeID)
		end
	end
	if #reagents == 0 then return end
	return { product = product, yield = ((low or 1) + (high or low or 1)) / 2, reagents = reagents }
end

-- Live recipes: once we know which recipe makes an item, its reagents and
-- yield are read from the game each time prices are worked out. Recipes.lua
-- is only used until then. There's no item -> recipe lookup in the API, so
-- once (and on /fko sync) every recipe ID in the ranges crafting recipes
-- live in is checked, a little each frame, and the item each one makes is
-- remembered in FlaskonomicsSettings.recipeMap (item ID -> recipe ID).
local VENDOR_ITEMS = { [3371] = true, [3372] = true, [8925] = true, [18256] = true, [14341] = true }
local SEARCH_RANGES = { { 1, 32000 }, { 1200000, 1400000 } }
local MAP_VERSION = 4 -- bump to rebuild everyone's map

local function RecipeMap()
	FlaskonomicsSettings = FlaskonomicsSettings or {}
	FlaskonomicsSettings.recipeMap = FlaskonomicsSettings.recipeMap or {}
	return FlaskonomicsSettings.recipeMap
end

-- Swap in the game's reagents, keeping vendor markings from Recipes.lua.
-- Entries without reagents get them this way too, if the game has a recipe.
function Flaskonomics_LiveRecipe(recipe)
	if not recipe.product then return recipe end
	local recipeID = recipe.recipeID or RecipeMap()[recipe.product]
	if not recipeID then return recipe end
	local live = ModernRecipe(recipeID)
	if not live or live.product ~= recipe.product then return recipe end
	recipe.fileReagents = recipe.fileReagents or recipe.reagents or {}
	local fromFile = {}
	for _, r in ipairs(recipe.fileReagents) do
		if r.id then fromFile[r.id] = r end
	end
	for _, r in ipairs(live.reagents) do
		local f = r.id and fromFile[r.id]
		r.vendor = (f and f.vendor) or VENDOR_ITEMS[r.id] or nil
		r.price = f and f.price
	end
	recipe.reagents = live.reagents
	recipe.yield = live.yield
	recipe.fromGame = true
	return recipe
end

-- A recipe for any craftable item (gear, bags, ...), read from the game.
function Flaskonomics_GameRecipe(itemID)
	if not itemID or not RecipeMap()[itemID] then return end
	local recipe = Flaskonomics_LiveRecipe({ name = ItemName(itemID), product = itemID, reagents = {} })
	return recipe.fromGame and recipe or nil
end

-- Remember a recipe seen in the profession window, in case it's outside the
-- searched ranges.
function Flaskonomics_NoteRecipe(recipeID, itemID)
	if recipeID and itemID and not RecipeMap()[itemID] then
		RecipeMap()[itemID] = recipeID
		FlaskonomicsSettings.notedRecipes = FlaskonomicsSettings.notedRecipes or {}
		FlaskonomicsSettings.notedRecipes[itemID] = recipeID
	end
end

-- Spells that hand out an item (quest and reputation rewards, ...) also have
-- schematics, but no reagents.
local function IsCraftingRecipe(ts, id, schematic)
	local hasReagents = false
	for _, slot in ipairs(schematic.reagentSlotSchematics or {}) do
		if slot.reagents and slot.reagents[1] then
			hasReagents = true
			break
		end
	end
	return hasReagents
end

local search
local function SearchStep()
	local ts = C_TradeSkillUI
	local map = search.map
	local deadline = debugprofilestop() + 8
	while search.range <= #SEARCH_RANGES do
		local range = SEARCH_RANGES[search.range]
		local id = search.next or range[1]
		while id <= range[2] do
			local ok, schematic = pcall(ts.GetRecipeSchematic, id, false)
			local out = ok and type(schematic) == "table" and schematic.outputItemID
			if out and out > 0 and not map[out] and IsCraftingRecipe(ts, id, schematic) then
				map[out] = id
				search.found = search.found + 1
			end
			id = id + 1
			if debugprofilestop() > deadline then
				search.next = id
				C_Timer.After(0, SearchStep)
				return
			end
		end
		search.range, search.next = search.range + 1, nil
	end

	-- Keep recipes noted from the profession window that the search missed.
	for item, recipeID in pairs(FlaskonomicsSettings.notedRecipes or {}) do
		if not map[item] then map[item] = recipeID end
	end
	FlaskonomicsSettings.recipeMap = map
	FlaskonomicsSettings.mapVersion = MAP_VERSION
	local missing = {}
	for _, recipe in ipairs(Flaskonomics_Recipes) do
		if recipe.reagents and recipe.product and not map[recipe.product] then
			missing[#missing + 1] = recipe.name
		end
	end
	print(format("|cff33ff99Flaskonomics|r: found %d craftable items in the game.", search.found))
	if #missing > 0 then
		print("|cff33ff99Flaskonomics|r: no recipe found for " .. table.concat(missing, ", ") .. "; using Recipes.lua.")
	end
	search = nil
	if Flaskonomics_RefreshWindow then Flaskonomics_RefreshWindow() end
end

-- Build the item -> recipe map if it hasn't been built yet, or on force
-- (/fko sync).
function Flaskonomics_FindRecipes(force)
	local ts = C_TradeSkillUI
	if search or not (ts and ts.GetRecipeSchematic) then return end
	if not force and FlaskonomicsSettings.mapVersion == MAP_VERSION then return end
	print("|cff33ff99Flaskonomics|r: reading recipes from the game, this takes a few seconds...")
	search = { map = {}, found = 0, range = 1 }
	C_Timer.After(0, SearchStep)
end

local PROFESSION_UIS = {
	{
		frame = "ProfessionsFrame",
		selected = SelectedRecipeID,
		recipe = ModernRecipe,
		anchor = function(panel, parent)
			-- Inside the recipe details, bottom left, above the Create buttons.
			local form = SchematicForm()
			if form then
				panel:SetPoint("BOTTOMLEFT", form, "BOTTOMLEFT", 12, 12)
			else
				panel:SetPoint("TOPLEFT", parent, "TOPRIGHT", 52, -60)
			end
		end,
	},
	{
		frame = "TradeSkillFrame",
		selected = function() return GetTradeSkillSelectionIndex and GetTradeSkillSelectionIndex() end,
		recipe = function(i) return ClassicRecipe(tradeSkillFns, i) end,
		anchor = function(panel, parent) panel:SetPoint("TOPLEFT", parent, "TOPRIGHT", -34, -14) end,
	},
	{
		frame = "CraftFrame",
		selected = function() return GetCraftSelectionIndex and GetCraftSelectionIndex() end,
		recipe = function(i) return ClassicRecipe(craftFns, i) end,
		anchor = function(panel, parent) panel:SetPoint("TOPLEFT", parent, "TOPRIGHT", -34, -14) end,
	},
}

local function MissingNames(e)
	local missing = {}
	for _, l in ipairs(e.lines) do
		if not l[2] then missing[#missing + 1] = l[1].label or ItemName(l[1].id or 0) end
	end
	return table.concat(missing, ", ")
end

local function ProfessionText(recipe)
	local e = Evaluate(recipe, 1)
	if not e.each then
		return "|cffff4040No price for " .. MissingNames(e) .. "|r"
	end
	local est = "|cffffff00*|r"
	local lines = { format("Cost: %s%s", Coins(e.each), e.estimated and est or "") }
	if e.sell then
		local profit = e.net - e.each
		local colour = profit >= 0 and "|cff40ff40" or "|cffff4040"
		lines[#lines + 1] = format("Sells: %s%s", Coins(e.sell), e.sellEst and est or "")
		lines[#lines + 1] = format("Profit: %s%s|r", colour, Coins(profit))
	elseif recipe.product then
		lines[#lines + 1] = "No sale price"
	end
	return table.concat(lines, "\n")
end

local function AttachPanel(ui)
	local parent = _G[ui.frame]
	if not parent or ui.panel then return end
	local panel = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate")
	panel:SetSize(170, 74)
	panel:SetFrameStrata("HIGH")
	ui.anchor(panel, parent)
	if panel.SetBackdrop then
		panel:SetBackdrop({
			bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 16,
			insets = { left = 4, right = 4, top = 4, bottom = 4 },
		})
		panel:SetBackdropColor(0, 0, 0, 0.85)
	end
	local title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 10, -9)
	title:SetText("|cff33ff99Flaskonomics|r")
	local text = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4)
	text:SetWidth(150)
	text:SetJustifyH("LEFT")

	local shown, elapsed = nil, 0
	local function Refresh()
		local key = ui.selected()
		shown = key
		local ok, result = pcall(function()
			local recipe = key and Source() and ui.recipe(key)
			if recipe and ui.frame == "ProfessionsFrame" then Flaskonomics_NoteRecipe(key, recipe.product) end
			return recipe and ProfessionText(recipe) or "Select a recipe"
		end)
		text:SetText(ok and result or ("|cffff4040Error: " .. tostring(result) .. "|r"))
		panel:SetHeight(max(text:GetStringHeight() + 34, 40))
	end
	-- Poll the selection rather than relying on events or hooking Blizzard's
	-- UI functions, which differ between clients.
	panel:SetScript("OnUpdate", function(_, dt)
		elapsed = elapsed + dt
		if elapsed < 0.2 then return end
		elapsed = 0
		if ui.selected() ~= shown then Refresh() end
	end)
	panel:SetScript("OnShow", Refresh)
	ui.panel = panel
	Refresh()
end

-- The profession UIs load on demand, so keep checking until each one exists.
local function AttachAll()
	local pending = false
	for _, ui in ipairs(PROFESSION_UIS) do
		AttachPanel(ui)
		pending = pending or not ui.panel
	end
	return pending
end
local attachTicker
attachTicker = C_Timer.NewTicker(1, function()
	if not AttachAll() then attachTicker:Cancel() end
end)

if EventRegistry and EventRegistry.RegisterCallback then
	pcall(EventRegistry.RegisterCallback, EventRegistry, "ProfessionsRecipeListMixin.Event.OnRecipeSelected",
		function(_, recipeInfo)
			selectedRecipeID = type(recipeInfo) == "table" and recipeInfo.recipeID or selectedRecipeID
		end, "Flaskonomics")
end

-- /fko window: each recipe with its craft cost, the price to buy one,
-- and whether crafting or buying is cheaper.
-- Columns with a stepper get -/+ buttons either side of their count.
local COLUMNS = {
	{ title = "Item", width = 190, justify = "LEFT" },
	{ title = "Have", width = 96, justify = "CENTER", stepper = "wanted" },
	{ title = "Craft", width = 70, justify = "RIGHT" },
	{ title = "Buy", width = 70, justify = "RIGHT" },
	{ title = "Verdict", width = 140, justify = "LEFT" },
	{ title = "Shop: buy", width = 80, justify = "CENTER", stepper = "buy" },
	{ title = "Shop: craft", width = 80, justify = "CENTER", stepper = "craft" },
}

-- Where each stepper's counts are kept: item ID -> count.
local function StepperCounts(kind)
	if kind == "wanted" then return FlaskonomicsWanted end
	return FlaskonomicsShopping[kind]
end
local ROW_HEIGHT = 20
local ICON_WIDTH = 22
local window

-- Price to buy one: the cheapest listing, else the market value (estimated).
local function BuyPrice(e)
	if not e.sell then return end
	if e.sellEst then return e.sell, true end
	return e.sell + 1, false
end

local function RowTooltip(row)
	local recipe, e = row.recipe, row.evaluation
	if not recipe or not e then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:AddLine(recipe.name)
	if recipe.fromGame then
		GameTooltip:AddLine("Recipe read from the game", 0.5, 0.8, 0.5)
	else
		GameTooltip:AddLine("Recipe from Recipes.lua (not found in game)", 0.7, 0.7, 0.7)
	end
	for _, l in ipairs(e.lines) do
		local r, c, est = l[1], l[2], l[3]
		local label = format("%s x%d", ItemName(r.id), r.count)
		if c then
			GameTooltip:AddDoubleLine(label, Coins(c) .. (est and "|cffffff00*|r" or ""), 1, 1, 1, 1, 1, 1)
		else
			GameTooltip:AddDoubleLine(label, "no price", 1, 1, 1, 1, 0.25, 0.25)
		end
	end
	if (recipe.yield or 1) ~= 1 then
		GameTooltip:AddLine(format("Makes %s per craft", tostring(recipe.yield)), 0.7, 0.7, 0.7)
	end
	GameTooltip:Show()
end

-- An entry and the "or" entries after it are one group. Returns each entry's
-- group key, and which groups are satisfied: any item in the group has
-- reached its wanted amount.
local function Groups()
	local groupKey, satisfied, key, tab = {}, {}, nil, nil
	for i, recipe in ipairs(Flaskonomics_Recipes) do
		if not recipe.alt or not key or recipe.tab ~= tab then key = recipe.product end
		tab = recipe.tab
		groupKey[i] = key
		local wanted = FlaskonomicsWanted[recipe.product]
		if wanted and wanted >= 0 and (GetItemCount(recipe.product) or 0) >= wanted then satisfied[key] = true end
	end
	return groupKey, satisfied
end

-- Shift-click works like shift-clicking the item in your bags: it searches
-- the auction house if that's open, or links the item in chat.
local function RowClick(row)
	local id = row.itemID or (row.recipe and row.recipe.product)
	if not (id and IsModifiedClick and IsModifiedClick()) then return end
	local _, link = GetItemInfo(id)
	if not link then return end
	if HandleModifiedItemClick then
		HandleModifiedItemClick(link)
	elseif ChatEdit_InsertLink then
		ChatEdit_InsertLink(link)
	end
end

-- Shopping list from the Shop: buy and Shop: craft counts. Items to buy are
-- listed as themselves; crafts are turned into their reagents, added up
-- across recipes, less what's already in your bags.
local function ShoppingList()
	local items, mats, byID = {}, {}, {}
	-- Savings against the alternative: buying what you craft, crafting what
	-- you buy. Items that can't be priced are left out and flagged.
	local saves = { buy = 0, craft = 0, est = false, has = {}, missing = {} }
	local function AddSaving(kind, recipe, count)
		saves.has[kind] = true
		local e = Evaluate(recipe, 1)
		local buy, buyEst = BuyPrice(e)
		if not (e.each and buy) then
			saves.missing[kind] = true
			return
		end
		local each = kind == "craft" and buy - e.each or e.each - buy
		saves[kind] = saves[kind] + each * count
		saves.est = saves.est or e.estimated or buyEst
	end
	-- Counts are per item, but an item can be on several lists (e.g. a
	-- flask on three class presets): count each item once.
	local seen = {}
	for _, recipe in ipairs(Flaskonomics_Recipes) do
		if not seen[recipe.product] then
			seen[recipe.product] = true
			local buy = FlaskonomicsShopping.buy[recipe.product]
			if buy then
				items[#items + 1] = { id = recipe.product, count = buy }
				AddSaving("buy", recipe, buy)
			end
			Flaskonomics_LiveRecipe(recipe)
			local craft = recipe.reagents and FlaskonomicsShopping.craft[recipe.product]
			if craft then
				AddSaving("craft", recipe, craft)
				local crafts = math.ceil(craft / (recipe.yield or 1))
				for _, r in ipairs(recipe.reagents) do
					if r.id then
						local m = byID[r.id]
						if not m then
							m = { id = r.id, count = 0, vendor = r.vendor, price = r.price }
							byID[r.id] = m
							mats[#mats + 1] = m
						end
						m.count = m.count + r.count * crafts
					end
				end
			end
		end
	end
	local function Price(list, fromBags)
		local priced, total, estimated = {}, 0, false
		for _, e in ipairs(list) do
			local have = fromBags and min(GetItemCount(e.id) or 0, e.count) or 0
			local count = e.count - have
			if count > 0 then
				local cost, est = BuyCost({ id = e.id, vendor = e.vendor, price = e.price }, count)
				priced[#priced + 1] = { id = e.id, count = count, have = have, cost = cost, est = est, vendor = e.vendor }
				if cost and total then total = total + cost else total = nil end
				estimated = estimated or est
			elseif have > 0 then
				-- Already in bags: still listed (greyed) so it doesn't vanish.
				priced[#priced + 1] = { id = e.id, count = have, covered = true, vendor = e.vendor }
			end
		end
		return priced, total, estimated
	end
	local itemList, itemTotal, itemEst = Price(items, false)
	local matList, matTotal, matEst = Price(mats, true)
	return itemList, itemTotal, itemEst, matList, matTotal, matEst, saves
end

-- Solid backing so windows behind don't show through. All Flaskonomics windows
-- use it, so they match.
local function SolidBackground(f)
	local bg = f:CreateTexture(nil, "BACKGROUND", nil, -8)
	bg:SetPoint("TOPLEFT", 4, -4)
	bg:SetPoint("BOTTOMRIGHT", -4, 4)
	bg:SetColorTexture(0.05, 0.05, 0.05, 0.92)
end

local function CreateShoppingFrame(parent)
	local f = CreateFrame("Frame", "FlaskonomicsShoppingList", parent, BackdropTemplateMixin and "BackdropTemplate")
	local width = 290
	f:SetSize(width, 100)
	f:SetPoint("TOPLEFT", parent, "TOPRIGHT", 4, 0)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 16,
			insets = { left = 4, right = 4, top = 4, bottom = 4 },
		})
	end
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	title:SetPoint("TOPLEFT", 14, -12)
	title:SetText("|cff33ff99Shopping list|r")
	SolidBackground(f)
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -2, -2)
	-- Hide directly: the template's default goes through HideUIPanel, which
	-- stops working once Blizzard's UI code is tainted (e.g. by a popup).
	close:SetScript("OnClick", function() f:Hide() end)
	local clear = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	clear:SetSize(60, 20)
	clear:SetPoint("TOPRIGHT", close, "TOPLEFT", -4, -6)
	clear:SetText("Clear")
	clear:SetScript("OnClick", function()
		wipe(FlaskonomicsShopping.buy)
		wipe(FlaskonomicsShopping.craft)
		parent:Refresh()
	end)
	f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.empty:SetPoint("TOPLEFT", 14, -40)
	f.empty:SetText("Empty. Use Shop: buy / Shop: craft -/+ on the rows.")

	-- Lines are items (icon, "N x name", cost), section headings or totals.
	f.rows = {}
	function f:Row(i)
		if self.rows[i] then return self.rows[i] end
		local row = CreateFrame("Frame", nil, self)
		row:SetSize(width - 28, ROW_HEIGHT)
		row:SetPoint("TOPLEFT", 14, -36 - (i - 1) * ROW_HEIGHT)
		row:EnableMouse(true)
		row:SetScript("OnMouseUp", RowClick)
		row:SetScript("OnEnter", function(self)
			if not self.itemID then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetItemByID(self.itemID)
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row.icon = row:CreateTexture(nil, "ARTWORK")
		row.icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
		row.icon:SetPoint("LEFT")
		row.name = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.name:SetWidth(width - 28 - ICON_WIDTH - 70)
		row.name:SetJustifyH("LEFT")
		row.name:SetWordWrap(false)
		row.cost = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.cost:SetPoint("RIGHT")
		row.cost:SetJustifyH("RIGHT")
		self.rows[i] = row
		return row
	end

	function f:Refresh()
		local est = "|cffffff00*|r"
		local function Money(cost, estimated)
			return cost and (Coins(cost) .. (estimated and est or "")) or "|cff808080?|r"
		end
		local itemList, itemTotal, itemEst, matList, matTotal, matEst, saves = ShoppingList()
		local lines = {}
		local function Section(heading, list, total, estimated)
			if #list == 0 then return end
			lines[#lines + 1] = { text = "|cffffd100" .. heading .. "|r" }
			for _, item in ipairs(list) do
				if item.covered then
					lines[#lines + 1] = {
						id = item.id, grey = true,
						text = format("|cff808080%d x %s|r", item.count, ItemName(item.id)),
						cost = "|cff808080in bags|r",
					}
				else
					lines[#lines + 1] = {
						id = item.id,
						text = format("%d x %s%s%s", item.count, ItemName(item.id),
							item.vendor and " |cff808080(vendor)|r" or "",
							(item.have or 0) > 0 and format(" |cff808080(+%d in bags)|r", item.have) or ""),
						cost = Money(item.cost, item.est),
					}
				end
			end
			lines[#lines + 1] = { text = "|cff808080" .. heading .. " total|r", cost = Money(total, estimated) }
		end
		-- Green if the choice saves money, red if the alternative was cheaper.
		-- "+?" when some items couldn't be priced and aren't included.
		local function Saving(amount, missing)
			local colour = amount >= 0 and "|cff40ff40" or "|cffff4040"
			return colour .. Coins(amount) .. "|r" .. (saves.est and est or "")
				.. (missing and " |cff808080+?|r" or "")
		end
		-- Per-section savings only when you're both buying and crafting;
		-- otherwise the total says it.
		local both = saves.has.buy and saves.has.craft
		Section("Items", itemList, itemTotal, itemEst)
		if both then
			lines[#lines + 1] = { text = "|cff808080Saves vs crafting|r", cost = Saving(saves.buy, saves.missing.buy) }
		end
		Section("Mats", matList, matTotal, matEst)
		if both then
			lines[#lines + 1] = { text = "|cff808080Saves vs buying|r", cost = Saving(saves.craft, saves.missing.craft) }
		end
		if #itemList > 0 and #matList > 0 then
			local total = itemTotal and matTotal and itemTotal + matTotal
			lines[#lines + 1] = { text = "|cffffd100Total|r", cost = Money(total, itemEst or matEst) }
		end
		if saves.has.buy or saves.has.craft then
			local saved = saves.buy + saves.craft
			local label = both and "Total saved" or saves.has.craft and "Saved vs buying" or "Saved vs crafting"
			lines[#lines + 1] = { text = "|cffffd100" .. label .. "|r",
				cost = Saving(saved, saves.missing.buy or saves.missing.craft) }
		end

		for i, line in ipairs(lines) do
			local row = self:Row(i)
			row.itemID = line.id
			row.icon:SetShown(line.id ~= nil)
			if line.id then
				row.icon:SetTexture(GetItemIcon(line.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
				row.icon:SetDesaturated(line.grey == true)
				row.icon:SetAlpha(line.grey and 0.5 or 1)
			end
			row.name:ClearAllPoints()
			row.name:SetPoint("LEFT", line.id and ICON_WIDTH or 0, 0)
			row.name:SetText(line.text)
			row.cost:SetText(line.cost or "")
			row:Show()
		end
		for i = #lines + 1, #self.rows do self.rows[i]:Hide() end
		self.empty:SetShown(#lines == 0)
		self:SetHeight(36 + max(#lines, 1) * ROW_HEIGHT + 16)
	end

	f:Hide()
	return f
end

-- Tabs along the bottom edge of the window, like Blizzard's panels. Falls
-- back to plain buttons if the tab template isn't there.
local function CreateTabs(f)
	f.tab = DefaultTab()
	f.tabButtons = {}
	local useTemplate = PanelTemplates_SetTab ~= nil
	for i, def in ipairs(Flaskonomics_Tabs or {}) do
		local b
		if useTemplate then
			local ok, made = pcall(CreateFrame, "Button", "FlaskonomicsWindowTab" .. i, f, "PanelTabButtonTemplate")
			if ok then b = made else useTemplate = false end
		end
		if not b then
			b = CreateFrame("Button", "FlaskonomicsWindowTab" .. i, f, "UIPanelButtonTemplate")
			b:SetSize(110, 22)
		end
		b:SetID(i)
		b:SetText(def.title)
		if i == 1 then
			b:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 12, useTemplate and 4 or -2)
		else
			b:SetPoint("LEFT", f.tabButtons[i - 1], "RIGHT", 2, 0)
		end
		if useTemplate and PanelTemplates_TabResize then PanelTemplates_TabResize(b, 0) end
		b:SetScript("OnClick", function()
			f.tab = def.key
			f:UpdateTabs()
			f:Refresh()
		end)
		f.tabButtons[i] = b
	end
	function f:UpdateTabs()
		for i, def in ipairs(Flaskonomics_Tabs or {}) do
			local b = self.tabButtons[i]
			if useTemplate then
				if def.key == self.tab then PanelTemplates_SelectTab(b) else PanelTemplates_DeselectTab(b) end
			else
				-- Plain buttons: the open tab is the one you can't click.
				b:SetEnabled(def.key ~= self.tab)
			end
		end
	end
	f:UpdateTabs()
end

local REMOVE_WIDTH = 18

local function CreateWindow()
	local f = CreateFrame("Frame", "FlaskonomicsWindow", UIParent, BackdropTemplateMixin and "BackdropTemplate")
	local width = 30 + REMOVE_WIDTH + ICON_WIDTH
	for _, col in ipairs(COLUMNS) do width = width + col.width end
	f:SetSize(width, 100)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:SetToplevel(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:SetClampedToScreen(true)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 16,
			insets = { left = 4, right = 4, top = 4, bottom = 4 },
		})
	end
	tinsert(UISpecialFrames, "FlaskonomicsWindow") -- close with Escape
	SolidBackground(f)
	CreateTabs(f)

	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 14, -12)
	title:SetText("|cff33ff99Flaskonomics|r")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -2, -2)
	-- Hide directly: the template's default goes through HideUIPanel, which
	-- stops working once Blizzard's UI code is tainted (e.g. by a popup).
	close:SetScript("OnClick", function() f:Hide() end)
	local refresh = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	refresh:SetSize(80, 20)
	refresh:SetPoint("TOPRIGHT", close, "TOPLEFT", -4, -6)
	refresh:SetText("Refresh")

	-- Shopping list: toggled by its button, and opened when you add to it.
	local shopping
	local function Shopping()
		shopping = shopping or CreateShoppingFrame(f)
		return shopping
	end
	local list = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	list:SetSize(100, 20)
	list:SetPoint("RIGHT", refresh, "LEFT", -4, 0)
	list:SetText("Shopping list")
	list:SetScript("OnClick", function()
		local s = Shopping()
		s:SetShown(not s:IsShown())
		if s:IsShown() then s:Refresh() end
	end)
	f.OpenShopping = function() Shopping():Show() end

	-- List: picks which list the Consumes tab shows (My list or a preset).
	local listButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	listButton:SetSize(170, 20)
	listButton:SetPoint("LEFT", title, "RIGHT", 14, 0) -- after the title, whatever its length
	local menu = CreateFrame("Frame", nil, f, BackdropTemplateMixin and "BackdropTemplate")
	menu:SetPoint("TOPLEFT", listButton, "BOTTOMLEFT", 0, -2)
	menu:SetFrameLevel((f:GetFrameLevel() or 1) + 20)
	if menu.SetBackdrop then
		menu:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 16,
			insets = { left = 4, right = 4, top = 4, bottom = 4 },
		})
	end
	SolidBackground(menu)
	menu:EnableMouse(true)
	menu:Hide()
	local options = { { title = Flaskonomics_DefaultListTitle or "My list" } }
	for _, p in ipairs(Flaskonomics_Presets or {}) do options[#options + 1] = { key = p.key, title = p.title } end
	options[#options + 1] = { reset = true, title = "|cffff8080Reset this list|r" }
	for i, opt in ipairs(options) do
		local b = CreateFrame("Button", nil, menu)
		b:SetSize(160, 18)
		b:SetPoint("TOPLEFT", 6, -6 - (i - 1) * 18)
		b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
		local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		fs:SetPoint("LEFT", 6, 0)
		b.text = fs
		b:SetScript("OnClick", function()
			menu:Hide()
			if opt.reset then
				Flaskonomics_ResetPreset()
			else
				Flaskonomics_SelectPreset(opt.key)
			end
			f:UpdateListButton()
		end)
		opt.button = b
	end
	menu:SetSize(172, 12 + #options * 18)
	listButton:SetScript("OnClick", function() menu:SetShown(not menu:IsShown()) end)
	function f:UpdateListButton()
		listButton:SetShown(self.tab == DefaultTab() and #options > 2)
		if not listButton:IsShown() then menu:Hide() end
		listButton:SetText("List: " .. Flaskonomics_PresetTitle())
		local current = FlaskonomicsSettings.consumeSet
		for _, opt in ipairs(options) do
			if opt.reset then
				opt.button.text:SetText(opt.title)
			else
				opt.button.text:SetText((opt.key == current and "|cff40ff40> |r" or "   ") .. opt.title)
			end
		end
	end
	local searchButton = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	searchButton:SetSize(70, 20)
	searchButton:SetPoint("RIGHT", list, "LEFT", -4, 0)
	searchButton:SetText("Search")
	searchButton:SetScript("OnClick", function() Flaskonomics_OpenSearch() end)
	f.RefreshShopping = function() if shopping and shopping:IsShown() then shopping:Refresh() end end

	local x = 14 + REMOVE_WIDTH + ICON_WIDTH
	for _, col in ipairs(COLUMNS) do
		local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		h:SetPoint("TOPLEFT", x, -40)
		h:SetWidth(col.width - 8)
		h:SetJustifyH(col.justify)
		h:SetText(col.title)
		x = x + col.width
	end

	f.note = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.note:SetPoint("BOTTOMLEFT", 14, 10)
	f.note:SetText("Have = in bags / wanted. Shop: buy / Shop: craft add the item or its mats to the shopping list. -/+ change counts (shift for 5). Buy = cheapest listing. |cffffff00*|r = estimated from market value. Hover an icon for the item, or a row for its reagents. Shift-click a row to search the AH. X twice removes an item (shift-click: once); add items from Search.")
	f.note:SetJustifyH("LEFT")
	f.note:SetWidth(width - 28)
	f.emptyNote = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.emptyNote:SetPoint("TOPLEFT", 14 + REMOVE_WIDTH, -60)
	f.emptyNote:SetText("Nothing on this list. Click Search and use + to add items.")

	f.rows = {}
	function f:Row(i)
		if self.rows[i] then return self.rows[i] end
		local row = CreateFrame("Frame", nil, self)
		row:SetSize(width - 28, ROW_HEIGHT)
		row:SetPoint("TOPLEFT", 14, -56 - (i - 1) * ROW_HEIGHT)
		row:EnableMouse(true)
		row:SetScript("OnEnter", RowTooltip)
		row:SetScript("OnMouseUp", RowClick)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		local hl = row:CreateTexture(nil, "BACKGROUND")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0)
		-- Item icon; hovering it shows the item's own tooltip.
		local icon = CreateFrame("Frame", nil, row)
		icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
		icon:SetPoint("LEFT", REMOVE_WIDTH, 0)
		icon:EnableMouse(true)
		icon.texture = icon:CreateTexture(nil, "ARTWORK")
		icon.texture:SetAllPoints()
		icon:SetScript("OnEnter", function(self)
			if not row.recipe then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetItemByID(row.recipe.product)
			GameTooltip:Show()
		end)
		icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
		icon:SetScript("OnMouseUp", function() RowClick(row) end)
		row.icon = icon
		-- X: take the item off this tab's list (after confirming).
		local remove = CreateFrame("Button", nil, row)
		remove:SetSize(14, 14)
		remove:SetPoint("LEFT", 0, 0)
		remove:SetNormalTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Up")
		remove:SetHighlightTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Highlight")
		remove:SetPushedTexture("Interface\\Buttons\\UI-GroupLoot-Pass-Down")
		remove:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine("Remove from this list")
			GameTooltip:Show()
		end)
		remove:SetScript("OnLeave", function() GameTooltip:Hide() end)
		-- Confirm in the row itself: a Blizzard popup would taint their UI
		-- code (which broke the close buttons).
		remove:SetScript("OnClick", function()
			local recipe = row.recipe
			if not recipe then return end
			if IsShiftKeyDown() or row.confirming == recipe then
				row.confirming = nil
				Flaskonomics_RemoveEntry(recipe.product, recipe.tab)
				return
			end
			row.confirming = recipe
			row.cells[1]:SetText("|cffff4040Click X again to remove|r")
			C_Timer.After(3, function()
				if row.confirming == recipe then
					row.confirming = nil
					if f:IsShown() then f:Refresh() end
				end
			end)
		end)
		row.remove = remove
		row.cells = {}
		local cx = REMOVE_WIDTH + ICON_WIDTH
		for c, col in ipairs(COLUMNS) do
			local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("LEFT", cx, 0)
			fs:SetWidth(col.width - 8)
			fs:SetJustifyH(col.justify)
			fs:SetWordWrap(false)
			row.cells[c] = fs
			cx = cx + col.width
		end
		-- -/+ buttons either side of each stepper column's count.
		row.steppers = {}
		local sx = REMOVE_WIDTH + ICON_WIDTH -- same start as the cells
		for _, col in ipairs(COLUMNS) do
			if col.stepper then
				local buttons = {}
				for _, spec in ipairs({ { "-", -1, sx }, { "+", 1, sx + col.width - 8 - 16 } }) do
					local b = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
					b:SetSize(16, 16)
					b:SetPoint("LEFT", spec[3], 0)
					b:SetText(spec[1])
					b:SetScript("OnClick", function()
						local id = row.recipe and row.recipe.product
						if not id then return end
						local counts = StepperCounts(col.stepper)
						local step = IsShiftKeyDown() and 5 or 1
						-- Wanted can go down to -1: not wanted, row greyed out.
						local low = col.stepper == "wanted" and -1 or 0
						local count
						local yield = max(floor(row.recipe.yield or 1), 1)
						if col.stepper == "craft" and yield > 1 then
							-- Shop: craft counts items, but each click is a whole
							-- craft (e.g. +200 Thorium Shells), snapped to full crafts.
							local crafts = (counts[id] or 0) / yield
							crafts = spec[2] > 0 and floor(crafts) + step or math.ceil(crafts) - step
							count = max(crafts, 0) * yield
						else
							count = max((counts[id] or 0) + spec[2] * step, low)
						end
						counts[id] = count ~= 0 and count or nil
						if col.stepper ~= "wanted" and spec[2] > 0 then self.OpenShopping() end
						self:Refresh()
					end)
					if col.stepper == "craft" then
						b:SetScript("OnEnter", function(btn)
							local recipe = row.recipe
							if not recipe then return end
							local yield = max(floor(recipe.yield or 1), 1)
							GameTooltip:SetOwner(btn, "ANCHOR_RIGHT")
							GameTooltip:AddLine(format("%s one craft (%d %s)", spec[2] > 0 and "Add" or "Remove",
								yield, GetItemInfo(recipe.product) or recipe.name))
							GameTooltip:AddLine("Shift-click: 5 crafts", 0.7, 0.7, 0.7)
							GameTooltip:Show()
						end)
						b:SetScript("OnLeave", function() GameTooltip:Hide() end)
					end
					buttons[#buttons + 1] = b
				end
				row.steppers[col.stepper] = buttons
			end
			sx = sx + col.width
		end
		self.rows[i] = row
		return row
	end

	function f:Refresh()
		local est = "|cffffff00*|r"
		-- Once any item in an "or" group has enough, the whole group greys out.
		local groupKey, satisfied = Groups()
		wipe(self.shownItems)
		local n = 0
		for i, recipe in ipairs(Flaskonomics_Recipes) do
			if (recipe.tab or DefaultTab()) == Flaskonomics_ListKey(self.tab) then
				n = n + 1
				local row = self:Row(n)
				local e = Evaluate(recipe, 1)
				row.recipe, row.evaluation = recipe, e
				if row.confirming ~= recipe then row.confirming = nil end
				self.shownItems[recipe.product] = true
				for _, r in ipairs(recipe.reagents or {}) do
					if r.id then self.shownItems[r.id] = true end
				end
				local buy, buyEst = BuyPrice(e)
				local cells = row.cells
				local have = GetItemCount(recipe.product) or 0
				row.icon.texture:SetTexture(GetItemIcon(recipe.product) or "Interface\\Icons\\INV_Misc_QuestionMark")
				-- The game's name once it's loaded (lists may have placeholder names).
				local name = GetItemInfo(recipe.product) or recipe.name
				cells[1]:SetText(recipe.alt and ("|cff808080or|r " .. name) or name)
				local wanted = FlaskonomicsWanted[recipe.product]
				local skipped = wanted == -1
				row:SetAlpha((skipped or satisfied[groupKey[i]]) and 0.4 or 1)
				if skipped then
					cells[2]:SetText(format("%d/|cff808080skip|r", have))
				elseif wanted then
					local colour = have >= wanted and "|cff40ff40" or have > 0 and "|cffffd040" or "|cffff4040"
					cells[2]:SetText(format("%s%d|r/%d", colour, have, wanted))
				else
					cells[2]:SetText(have > 0 and tostring(have) or "|cff8080800|r")
				end
				cells[3]:SetText(e.each and (Coins(e.each) .. (e.estimated and est or "")) or "|cff808080?|r")
				cells[4]:SetText(buy and (Coins(buy) .. (buyEst and est or "")) or "|cff808080?|r")
				if e.each and buy then
					local diff = buy - e.each
					if diff >= 0 then
						cells[5]:SetText(format("|cff40ff40Craft|r  saves %s", Coins(diff)))
					else
						cells[5]:SetText(format("|cffffd040Buy|r  saves %s", Coins(-diff)))
					end
				elseif e.each then
					cells[5]:SetText("|cff808080None listed|r")
				else
					cells[5]:SetText("|cff808080Missing prices|r")
				end
				local buyCount = FlaskonomicsShopping.buy[recipe.product]
				cells[6]:SetText(buyCount and tostring(buyCount) or "|cff8080800|r")
				local craftCount = FlaskonomicsShopping.craft[recipe.product]
				cells[7]:SetText(craftCount and tostring(craftCount) or "|cff8080800|r")
				row:Show()
			end
		end
		for i = n + 1, #self.rows do self.rows[i]:Hide() end
		self.emptyNote:SetShown(n == 0)
		if self.UpdateListButton then self:UpdateListButton() end
		-- Room for the rows plus however many lines the footnote wraps to.
		self:SetHeight(56 + max(n, 1) * ROW_HEIGHT + 14 + (self.note:GetStringHeight() or 24) + 10)
		if self.RefreshShopping then self.RefreshShopping() end
	end

	refresh:SetScript("OnClick", function() f:Refresh() end)
	f:SetScript("OnShow", f.Refresh)
	-- Keep the "Have" counts current while the window is open, and fill in
	-- icons and names as the game loads item data. Events can come in bursts,
	-- so refresh at most once per moment.
	pcall(f.RegisterEvent, f, "BAG_UPDATE_DELAYED")
	pcall(f.RegisterEvent, f, "GET_ITEM_INFO_RECEIVED")
	f.shownItems = {}
	local pending = false
	f:SetScript("OnEvent", function(self, event, itemID)
		if not self:IsShown() or pending then return end
		if event == "GET_ITEM_INFO_RECEIVED" and not self.shownItems[itemID] then return end
		pending = true
		C_Timer.After(0.2, function()
			pending = false
			if self:IsShown() then self:Refresh() end
		end)
	end)
	f:Hide()
	return f
end

-- Search window: find any craftable item by name and see its craft cost,
-- sale price and profit. /fko search [text], or Search on the window.
local SEARCH_COLUMNS = {
	{ title = "Item",   width = 220, justify = "LEFT",  sort = "name" },
	{ title = "Cost",   width = 80,  justify = "RIGHT", sort = "cost" },
	{ title = "Sells",  width = 80,  justify = "RIGHT", sort = "sell" },
	{ title = "Profit", width = 80,  justify = "RIGHT", sort = "profit" },
	{ title = "",       width = 34,  justify = "CENTER" }, -- + (add to list)
}
local SEARCH_ROWS = 15
local MAX_SORTED = 150 -- sorting by price evaluates every match; cap it
local searchFrame

local function ListedRecipe(id)
	for _, r in ipairs(Flaskonomics_Recipes) do
		if r.product == id and r.reagents then return r end
	end
end

local function QualityName(id)
	local name, _, quality = GetItemInfo(id)
	local colour = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
	if name and colour and colour.hex then return colour.hex .. name .. "|r" end
	return name or ItemName(id)
end

-- The tab open in the main window: where + in search adds to.
local function CurrentTab()
	return Flaskonomics_ListKey(window and window.tab or DefaultTab())
end

local function TabTitle(key)
	local tab, preset = key:match("^(.-):(.+)$")
	tab = tab or key
	for _, t in ipairs(Flaskonomics_Tabs or {}) do
		if t.key == tab then
			if tab == DefaultTab() then return t.title .. " (" .. Flaskonomics_PresetTitle() .. ")" end
			return t.title
		end
	end
	return key
end

local function CreateSearchFrame()
	local f = CreateFrame("Frame", "FlaskonomicsSearch", UIParent, BackdropTemplateMixin and "BackdropTemplate")
	local width = 30 + ICON_WIDTH
	for _, col in ipairs(SEARCH_COLUMNS) do width = width + col.width end
	f:SetSize(width, 96 + SEARCH_ROWS * ROW_HEIGHT)
	f:SetPoint("CENTER", 0, 40)
	f:SetFrameStrata("DIALOG")
	f:SetToplevel(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:SetClampedToScreen(true)
	if f.SetBackdrop then
		f:SetBackdrop({
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 16,
			insets = { left = 4, right = 4, top = 4, bottom = 4 },
		})
	end
	tinsert(UISpecialFrames, "FlaskonomicsSearch")
	SolidBackground(f)

	local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 14, -12)
	title:SetText("|cff33ff99Flaskonomics search|r")
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -2, -2)
	-- Hide directly: the template's default goes through HideUIPanel, which
	-- stops working once Blizzard's UI code is tainted (e.g. by a popup).
	close:SetScript("OnClick", function() f:Hide() end)

	local box = CreateFrame("EditBox", nil, f, "InputBoxTemplate")
	box:SetSize(220, 20)
	box:SetPoint("LEFT", title, "RIGHT", 20, 0) -- after the title, whatever its length
	box:SetAutoFocus(false)
	box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
	f.box = box

	f.sortKey, f.sortDesc, f.offset, f.matches, f.hint, f.loading = "name", false, 0, {}, false, 0

	local x = 14 + ICON_WIDTH
	for _, col in ipairs(SEARCH_COLUMNS) do
		local h = CreateFrame("Button", nil, f)
		h:SetSize(col.width - 8, 16)
		h:SetPoint("TOPLEFT", x, -40)
		local fs = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		fs:SetAllPoints()
		fs:SetJustifyH(col.justify)
		fs:SetText(col.title)
		h:SetScript("OnClick", function()
			if not col.sort then return end
			if f.sortKey == col.sort then
				f.sortDesc = not f.sortDesc
			else
				-- Names A-Z; money columns biggest first.
				f.sortKey, f.sortDesc = col.sort, col.sort ~= "name"
			end
			f:Search()
		end)
		x = x + col.width
	end

	f.status = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.status:SetPoint("BOTTOMLEFT", 14, 12)
	f.status:SetWidth(width - 28)
	f.status:SetJustifyH("LEFT")

	f.rows = {}
	for i = 1, SEARCH_ROWS do
		local row = CreateFrame("Frame", nil, f)
		row:SetSize(width - 28, ROW_HEIGHT)
		row:SetPoint("TOPLEFT", 14, -58 - (i - 1) * ROW_HEIGHT)
		row:EnableMouse(true)
		row:SetScript("OnEnter", RowTooltip)
		row:SetScript("OnLeave", function() GameTooltip:Hide() end)
		row:SetScript("OnMouseUp", function(self)
			if IsModifiedClick and IsModifiedClick() then
				RowClick(self)
			elseif self.recipe then
				Report(self.recipe, 1)
			end
		end)
		local hl = row:CreateTexture(nil, "BACKGROUND")
		hl:SetAllPoints()
		hl:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.04 or 0)
		local icon = CreateFrame("Frame", nil, row)
		icon:SetSize(ROW_HEIGHT - 2, ROW_HEIGHT - 2)
		icon:SetPoint("LEFT", 0, 0)
		icon:EnableMouse(true)
		icon.texture = icon:CreateTexture(nil, "ARTWORK")
		icon.texture:SetAllPoints()
		icon:SetScript("OnEnter", function(self)
			if not row.itemID then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetItemByID(row.itemID)
			GameTooltip:Show()
		end)
		icon:SetScript("OnLeave", function() GameTooltip:Hide() end)
		icon:SetScript("OnMouseUp", function() RowClick(row) end)
		row.icon = icon
		-- +: add this item to the tab open in the main window.
		local add = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		add:SetSize(24, 18)
		add:SetPoint("RIGHT", -4, 0)
		add:SetText("+")
		add:SetScript("OnClick", function()
			if not row.itemID then return end
			Flaskonomics_AddEntry(row.itemID, GetItemInfo(row.itemID), CurrentTab())
			f:Show_()
		end)
		add:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine("Add to " .. TabTitle(CurrentTab()))
			if not self:IsEnabled() then GameTooltip:AddLine("Already on it", 0.7, 0.7, 0.7) end
			GameTooltip:Show()
		end)
		add:SetScript("OnLeave", function() GameTooltip:Hide() end)
		add:SetMotionScriptsWhileDisabled(true)
		row.add = add
		row.cells = {}
		local cx = ICON_WIDTH
		for c, col in ipairs(SEARCH_COLUMNS) do
			local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
			fs:SetPoint("LEFT", cx, 0)
			fs:SetWidth(col.width - 8)
			fs:SetJustifyH(col.justify)
			fs:SetWordWrap(false)
			row.cells[c] = fs
			cx = cx + col.width
		end
		row:Hide()
		f.rows[i] = row
	end

	-- Evaluations are cached for the life of one search.
	local evals = {}
	-- When we first asked for each unloaded item name. Some recipes make items
	-- that don't exist in Forever and never load; stop waiting after 10s.
	local askedAt = {}
	local function Eval(m)
		if evals[m.id] == nil then
			local recipe = ListedRecipe(m.id) or Flaskonomics_GameRecipe(m.id)
			local e = recipe and Evaluate(recipe, 1)
			evals[m.id] = e and { recipe = recipe, e = e } or false
		end
		return evals[m.id] or nil
	end
	local function SortValue(m)
		local v = Eval(m)
		local e = v and v.e
		if not e then return end
		if f.sortKey == "cost" then return e.each end
		if f.sortKey == "sell" then return e.sell end
		return e.each and e.net and e.net - e.each
	end

	function f:Show_()
		for i, row in ipairs(self.rows) do
			local m = self.matches[self.offset + i]
			if m then
				local v = Eval(m)
				row.itemID, row.recipe, row.evaluation = m.id, v and v.recipe, v and v.e
				row.icon.texture:SetTexture(GetItemIcon(m.id))
				row.cells[1]:SetText(QualityName(m.id))
				row.add:SetEnabled(not Flaskonomics_InList(m.id, CurrentTab()))
				local e = v and v.e
				if e then
					local star = "|cffffff00*|r"
					row.cells[2]:SetText(e.each and (Coins(e.each) .. (e.estimated and star or "")) or "|cffff4040?|r")
					row.cells[3]:SetText(e.sell and (Coins(e.sell) .. (e.sellEst and star or "")) or "|cff808080-|r")
					if e.each and e.net then
						local p = e.net - e.each
						row.cells[4]:SetText((p >= 0 and "|cff40ff40" or "|cffff4040") .. Coins(p) .. "|r")
					else
						row.cells[4]:SetText("|cff808080-|r")
					end
				else
					for c = 2, 4 do row.cells[c]:SetText("|cff808080-|r") end
				end
				row:Show()
			else
				row.itemID, row.recipe, row.evaluation = nil, nil, nil
				row:Hide()
			end
		end
		local n = #self.matches
		local text
		if self.hint then
			text = self.hint
		elseif n == 0 then
			text = "No craftable items match."
		else
			text = format("%d-%d of %d.%s", self.offset + 1, min(self.offset + SEARCH_ROWS, n), n,
				n > SEARCH_ROWS and " Scroll for more." or "")
		end
		if self.loading and self.loading > 0 then
			text = text .. format(" |cffffff00Loading %d item names...|r", self.loading)
		end
		self.status:SetText(text .. "  + adds to " .. TabTitle(CurrentTab()) .. ". Click: details in chat. Shift-click: AH / link. Click a heading to sort.")
	end

	function f:Search()
		wipe(evals)
		local query = (self.box:GetText() or ""):lower():match("^%s*(.-)%s*$")
		local matches, loading, seen = {}, 0, {}
		self.hint = false
		if #query < 2 then
			self.hint = "Type at least 2 letters."
		else
			local function Consider(id)
				if seen[id] then return end
				seen[id] = true
				local name = GetItemInfo(id) -- also asks the server for unloaded items
				if not name then
					askedAt[id] = askedAt[id] or GetTime()
					if GetTime() - askedAt[id] < 10 then loading = loading + 1 end
				elseif name:lower():find(query, 1, true)
					and (ListedRecipe(id) or Flaskonomics_GameRecipe(id)) then
					matches[#matches + 1] = { id = id, name = name }
				end
			end
			for id in pairs(FlaskonomicsSettings.recipeMap or {}) do Consider(id) end
			for _, r in ipairs(Flaskonomics_Recipes) do
				if r.reagents and r.product then Consider(r.product) end
			end
		end
		if self.sortKey ~= "name" and #matches <= MAX_SORTED then
			for _, m in ipairs(matches) do m.value = SortValue(m) end
			local desc = self.sortDesc
			sort(matches, function(a, b)
				if (a.value == nil) ~= (b.value == nil) then return a.value ~= nil end
				if a.value and a.value ~= b.value then
					if desc then return a.value > b.value end
					return a.value < b.value
				end
				return a.name < b.name
			end)
		else
			if self.sortKey ~= "name" then
				self.hint = format("%d matches: too many to sort by price, showing A-Z. Narrow the search.", #matches)
			end
			local desc = self.sortKey == "name" and self.sortDesc
			sort(matches, function(a, b)
				if desc then return a.name > b.name end
				return a.name < b.name
			end)
		end
		self.matches, self.loading, self.offset = matches, loading, 0
		self:Show_()
	end

	-- Search as you type, after a short pause.
	local pending
	local function SearchSoon()
		if pending then return end
		pending = true
		C_Timer.After(0.3, function()
			pending = false
			if f:IsShown() then f:Search() end
		end)
	end
	box:SetScript("OnTextChanged", SearchSoon)
	-- Re-search as item names arrive from the server.
	f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
	f:SetScript("OnEvent", function()
		if f.loading and f.loading > 0 then SearchSoon() end
	end)

	f:EnableMouseWheel(true)
	f:SetScript("OnMouseWheel", function(self, delta)
		local step = IsShiftKeyDown() and SEARCH_ROWS or 3
		local maxOffset = max(#self.matches - SEARCH_ROWS, 0)
		self.offset = min(max(self.offset - delta * step, 0), maxOffset)
		self:Show_()
	end)

	f:Hide()
	return f
end

function Flaskonomics_OpenSearch(text)
	local first = not searchFrame
	searchFrame = searchFrame or CreateSearchFrame()
	-- First time, open it just above the main window if that's showing,
	-- rather than on top of it. After that it stays where you drag it.
	if first and window and window:IsShown() then
		searchFrame:ClearAllPoints()
		searchFrame:SetPoint("BOTTOMLEFT", window, "TOPLEFT", 0, 4)
	end
	searchFrame:Show()
	searchFrame:Raise()
	if text and text ~= "" then
		searchFrame.box:SetText(text)
	end
	searchFrame.box:SetFocus()
	searchFrame:Search()
end

function Flaskonomics_RefreshWindow()
	if window and window:IsShown() then window:Refresh() end
end

function Flaskonomics_ToggleWindow()
	window = window or CreateWindow()
	window:SetShown(not window:IsShown())
end

-- /fko ui: report what the profession window is made of, to find the
-- frame and functions to hook on clients with a custom profession UI.
function Flaskonomics_DebugUI()
	local function P(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Flaskonomics|r " .. msg) end
	local function Try(label, fn, ...)
		if type(fn) ~= "function" then return P(label .. ": missing") end
		local ok, a, b, c = pcall(fn, ...)
		P(label .. ": " .. (ok and (tostring(a) .. ", " .. tostring(b) .. ", " .. tostring(c)) or ("error " .. tostring(a))))
	end

	local foci = GetMouseFoci and GetMouseFoci() or { GetMouseFocus and GetMouseFocus() }
	local frame = foci and foci[1]
	local chain = {}
	while frame and #chain < 12 do
		chain[#chain + 1] = (frame.GetName and frame:GetName()) or "?"
		frame = frame.GetParent and frame:GetParent()
	end
	P("Under mouse: " .. (#chain > 0 and table.concat(chain, " < ") or "nothing"))

	for _, name in ipairs({ "TradeSkillFrame", "CraftFrame", "ProfessionsFrame", "ProfessionFrame" }) do
		local f = _G[name]
		P(name .. ": " .. (f and (f:IsShown() and "shown" or "hidden") or "missing"))
	end
	Try("GetNumTradeSkills", GetNumTradeSkills)
	Try("GetTradeSkillSelectionIndex", GetTradeSkillSelectionIndex)
	Try("GetTradeSkillLine", GetTradeSkillLine)
	Try("GetNumCrafts", GetNumCrafts)
	local pf = ProfessionsFrame
	P("CraftingPage: " .. tostring(pf and pf.CraftingPage ~= nil) .. ", SchematicForm: " .. tostring(SchematicForm() ~= nil))
	local recipeID = SelectedRecipeID()
	P("Selected recipe ID: " .. tostring(recipeID))
	local ts = C_TradeSkillUI
	P("C_TradeSkillUI: " .. (ts and "present" or "missing"))
	if ts then
		P(format("GetRecipeSchematic: %s, GetRecipeNumReagents: %s",
			tostring(ts.GetRecipeSchematic ~= nil), tostring(ts.GetRecipeNumReagents ~= nil)))
	end
	local recipe = recipeID and ModernRecipe(recipeID)
	if recipe then
		local parts = {}
		for _, r in ipairs(recipe.reagents) do
			parts[#parts + 1] = format("%s x%d (item %s)", tostring(r.label), r.count, tostring(r.id))
		end
		P(format("Recipe: makes item %s x%s from %s", tostring(recipe.product), tostring(recipe.yield), table.concat(parts, ", ")))
	else
		P("Recipe: couldn't read")
	end

	-- Log profession-related events for a minute.
	local seen, order = {}, {}
	local logger = CreateFrame("Frame")
	logger:RegisterAllEvents()
	logger:SetScript("OnEvent", function(_, event, ...)
		if not seen[event] and (event:find("TRADE") or event:find("CRAFT") or event:find("PROFESSION") or event:find("RECIPE") or event:find("SKILL")) then
			seen[event] = true
			order[#order + 1] = event .. "(" .. strjoin(",", tostringall(...)) .. ")"
		end
	end)
	P("Logging profession events for 60s: click a few recipes, then close and reopen the window.")
	C_Timer.After(60, function()
		logger:UnregisterAllEvents()
		P("Events seen: " .. (#order > 0 and table.concat(order, " ") or "none"))
	end)
end

-- Record vendor prices per item whenever a merchant window is open.
-- Merchants quote a price per stack (e.g. 40s for 5), so divide it out.
FlaskonomicsVendorPrices = FlaskonomicsVendorPrices or {}
FlaskonomicsItemIDs = FlaskonomicsItemIDs or {}
FlaskonomicsWanted = FlaskonomicsWanted or {}
FlaskonomicsShopping = FlaskonomicsShopping or { buy = {}, craft = {} }

local function RecordMerchant()
	for i = 1, GetMerchantNumItems() do
		local id = GetMerchantItemID(i)
		local price, quantity, extendedCost
		if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
			local info = C_MerchantFrame.GetItemInfo(i)
			if info then
				price, quantity, extendedCost = info.price, info.stackCount, info.hasExtendedCost
			end
		else
			local _
			_, _, price, quantity, _, _, _, extendedCost = GetMerchantItemInfo(i)
		end
		if id and price and price > 0 and not extendedCost then
			FlaskonomicsVendorPrices[id] = price / max(quantity or 1, 1)
			local name = GetItemInfo(id)
			if name then FlaskonomicsItemIDs[name:lower()] = id end
		end
	end
end

-- Minimap button: click to toggle the window, drag to move it round the edge.
local function UpdateMinimapButton(button)
	local angle = math.rad(FlaskonomicsSettings.minimapAngle or 225)
	local radius = Minimap:GetWidth() / 2 + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(angle) * radius, math.sin(angle) * radius)
end

local function CreateMinimapButton()
	local b = CreateFrame("Button", "FlaskonomicsMinimapButton", Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("AnyUp")
	b:RegisterForDrag("LeftButton")
	b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
	local background = b:CreateTexture(nil, "BACKGROUND")
	background:SetSize(20, 20)
	background:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	background:SetPoint("TOPLEFT", 7, -5)
	local icon = b:CreateTexture(nil, "ARTWORK")
	icon:SetSize(17, 17)
	icon:SetTexture("Interface\\Icons\\INV_Potion_97") -- Flask of Distilled Wisdom
	icon:SetPoint("TOPLEFT", 7, -6)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetSize(53, 53)
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetPoint("TOPLEFT")

	b:SetScript("OnClick", function() Flaskonomics_ToggleWindow() end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine("|cff33ff99Flaskonomics|r")
		GameTooltip:AddLine("Click to open your consumables.", 1, 1, 1)
		GameTooltip:AddLine("Drag to move.", 0.7, 0.7, 0.7)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local scale = Minimap:GetEffectiveScale()
			local px, py = GetCursorPosition()
			FlaskonomicsSettings.minimapAngle = math.deg(math.atan2(py / scale - my, px / scale - mx))
			UpdateMinimapButton(self)
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	UpdateMinimapButton(b)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("MERCHANT_SHOW")
events:RegisterEvent("MERCHANT_UPDATE")
events:SetScript("OnEvent", function(self, event, name)
	if event == "ADDON_LOADED" then
		if name == "Flaskonomics" then
			FlaskonomicsVendorPrices = FlaskonomicsVendorPrices or {}
			FlaskonomicsItemIDs = FlaskonomicsItemIDs or {}
			FlaskonomicsWanted = FlaskonomicsWanted or {}
			FlaskonomicsShopping = FlaskonomicsShopping or {}
			FlaskonomicsShopping.buy = FlaskonomicsShopping.buy or {}
			FlaskonomicsShopping.craft = FlaskonomicsShopping.craft or {}
			FlaskonomicsSettings = FlaskonomicsSettings or {}
			Flaskonomics_LoadList()
			CreateMinimapButton()
			C_Timer.After(5, function() Flaskonomics_FindRecipes(false) end)
		end
	else
		RecordMerchant()
	end
end)
