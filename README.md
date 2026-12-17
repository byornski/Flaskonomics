<img src="media/logo.png" alt="Flaskonomics logo" width="128" align="right">

# Flaskonomics

A World of Warcraft: Forever addon that tells you whether to craft or buy your
consumables, using auction house prices from
[Auctioneer](https://auctioneeraddon.com/) or Auctionator.

## Features

- **Craft or buy window** (`/flaskonomics`, `/fko` or the minimap button): your consumables
  with craft cost, cheapest buyout and a verdict ("Craft saves 10.47g").
  - **Have / wanted**: how many you carry against a target, with -/+ buttons.
    Rows grey out once you have enough; set wanted to -1 to skip an item.
    "or" rows are alternatives: both grey out when either is satisfied.
  - **Shopping list**: add items to buy, or items to craft (their reagents are
    totalled, less what's in your bags), with costs and a grand total.
  - **Tabs and presets**: a Consumes tab with class presets (Resto Druid,
    Marksman Hunter, Combat and Subtlety Rogue) and a Leatherworking tab.
    Remove items with the X, add them from search.
- **Search** any craftable item by name, sort by cost, sale price or profit.
- **Tooltips** on every craftable item, and on the recipes that teach them,
  showing craft cost and profit.
- **Profession window panel**: cost, sale price and profit for the selected
  recipe.
- **Live recipes**: reagents and yields are read from the game, including
  Forever's new recipes. Vendor prices are recorded when you visit merchants.

## Commands

| Command | |
| --- | --- |
| `/fko` | Open the window (also `/flaskonomics`) |
| `/fko search [text]` | Open search |
| `/fko [item link or name]` | Reagent breakdown, cost and profit in chat |
| `/fko sync` | Re-read all recipes from the game |
| `/fko reset` | Reset lists to the defaults |
| `/fko source [auctioneer\|auctionator]` | Show or choose the price source |

Prices marked `*` are estimates, used when nothing is currently listed: Auctioneer's
market value, or an Auctionator price not seen in today's scans.

With Auctioneer, bulk reagent buys are costed listing by listing. Auctionator only
records the lowest price per item, so it prices every unit at that.

## Requirements

- World of Warcraft: Forever
- Auctioneer (Auc-Advanced) or Auctionator. If both are installed, Auctioneer is used
  unless you pick Auctionator with `/fko source auctionator`.

## Licence

MIT
