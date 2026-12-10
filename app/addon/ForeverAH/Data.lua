-- The companion app replaces this file with a complete successful snapshot.
-- Price data is deliberately not a SavedVariable: WoW must not overwrite it.
local _, ns = ...
ns.data = {
    schema = 1,
    region = "eu",
    ruleset = 1,
    house = 110,
    faction = "Alliance",
    sourceEpoch = 0,
    checkedEpoch = 0,
    auctionsEpoch = 0,
    commoditiesEpoch = 0,
    prices = {},
    variants = {},
    itemCount = 0,
}
