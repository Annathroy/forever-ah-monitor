-- Original tooltip implementation for WoW Forever (interface 16001).
-- API reference: Ketho/wow-ui-source-forever, branch forever, especially
-- Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua and TooltipUtil.lua.
-- Only the local, generated Data.lua is read. No game memory or network access.
local _, ns = ...
local STALE_SECONDS = 2 * 60 * 60
local states = setmetatable({}, { __mode = "k" })

-- Receiving a tooltip callback does not make secret values accessible.
-- Check values before comparisons, string parsing, arithmetic or table keys.
local function canRead(value)
    if canaccessvalue then
        return canaccessvalue(value)
    end
    if issecretvalue then
        return not issecretvalue(value)
    end
    return true
end

local function readableType(value, expected)
    return canRead(value) and type(value) == expected
end

local function positiveInteger(value)
    return readableType(value, "number") and value > 0
        and value < math.huge and value == math.floor(value)
end

local function epoch(value)
    return positiveInteger(value) and value or nil
end

local function callOne(func, ...)
    if not readableType(func, "function") then
        return nil
    end
    for index = 1, select("#", ...) do
        if not canRead(select(index, ...)) then
            return nil
        end
    end
    local ok, value = pcall(func, ...)
    if ok and canRead(value) then
        return value
    end
end

local function currentTime()
    local value = callOne(GetServerTime)
    if not epoch(value) then
        value = callOne(time)
    end
    return epoch(value)
end

local function snapshot()
    local data = ns.data
    if not readableType(data, "table")
        or not canRead(data.schema) or data.schema ~= 1
        or not canRead(data.region) or data.region ~= "eu"
        or not canRead(data.ruleset) or data.ruleset ~= 1
        or not canRead(data.house) or data.house ~= 110
        or not canRead(data.faction) or data.faction ~= "Alliance"
        or not readableType(data.prices, "table") then
        return nil
    end
    return data
end

local function sourceAge(data)
    local source = data and epoch(data.sourceEpoch)
    local now = currentTime()
    if source and now then
        return math.max(0, now - source)
    end
end

local function ageText(age)
    if age == nil then
        return "unknown"
    end
    local minutes = math.floor(age / 60)
    if minutes < 1 then
        return "less than a minute"
    elseif minutes < 60 then
        return minutes .. "m"
    end
    return math.floor(minutes / 60) .. "h " .. (minutes % 60) .. "m"
end

local function moneyText(copper)
    if not positiveInteger(copper) then
        return nil
    end
    local text = callOne(GetMoneyString, copper, true)
    return readableType(text, "string") and text or nil
end

local function itemIDFromLink(link)
    if not readableType(link, "string") then
        return nil
    end
    -- Restrict to item links: pets, spells and currencies have other identities.
    local id = link:match("|Hitem:(%d+)[:|]") or link:match("^item:(%d+)[:|]?")
    id = id and tonumber(id)
    if positiveInteger(id) then
        return id
    end
end

local function linkForRequestedID(data, id)
    local link = data.hyperlink
    if canRead(link) and itemIDFromLink(link) == id then
        return link
    end
    -- A recipe tooltip's displayed hyperlink can be the crafted output.
    -- Passing the requested ID to GetItemInfo preserves the recipe's vendor value.
    return id
end

local supportedGetters = {
    GetInventoryItem = true, GetInventoryItemByID = true,
    GetInboxItem = true, GetSendMailItem = true,
    GetMerchantItem = true, GetBuybackItem = true,
    GetQuestItem = true, GetQuestLogItem = true, GetQuestLogSpecialItem = true,
    GetGuildBankItem = true,
    GetTradePlayerItem = true, GetTradeTargetItem = true, GetItemByGUID = true,
}

local function displayedItem(data, recipeID)
    local link = data.hyperlink
    if not canRead(link) then return nil end
    local id = itemIDFromLink(link)
    if id then return id, link end
    if positiveInteger(data.id) and data.id ~= recipeID then return data.id, data.id end
end

local function craftingLevel(recipeID)
    local frame = ProfessionsFrame
    if not readableType(frame, "table") or not readableType(frame.CraftingPage, "table") then return nil end
    local form = frame.CraftingPage.SchematicForm
    if not readableType(form, "table") then return nil end
    local info = callOne(form.GetRecipeInfo, form)
    if readableType(info, "table") and positiveInteger(info.recipeID) and info.recipeID == recipeID then
        return callOne(form.GetCurrentRecipeLevel, form)
    end
end

local function craftingTooltipItem(getter, args, data)
    if not readableType(args, "table") or not positiveInteger(args[1]) then return nil end
    local recipeID = args[1] -- A spell/recipe identifier, never an item identifier.
    if getter == "GetRecipeReagentItem" then
        if not positiveInteger(args[2]) then return nil end
        local schematic = C_TradeSkillUI and callOne(C_TradeSkillUI.GetRecipeSchematic, recipeID, false, craftingLevel(recipeID))
        if not readableType(schematic, "table") or not readableType(schematic.reagentSlotSchematics, "table") then
            return displayedItem(data, recipeID)
        end
        for _, slot in ipairs(schematic.reagentSlotSchematics) do
            if readableType(slot, "table") and positiveInteger(slot.dataSlotIndex) and slot.dataSlotIndex == args[2]
                and readableType(slot.reagents, "table") then
                local displayedID, link = displayedItem(data, recipeID)
                local onlyID, count = nil, 0
                for _, reagent in ipairs(slot.reagents) do
                    if readableType(reagent, "table") and positiveInteger(reagent.itemID) then
                        if displayedID == reagent.itemID then return displayedID, link end
                        onlyID, count = reagent.itemID, count + 1
                    end
                end
                if count == 1 then return onlyID, linkForRequestedID(data, onlyID) end
                return nil -- An ambiguous quality/currency slot is not a single item.
            end
        end
        return nil
    end
    -- Tooltip args[4] is recipe level; the output API's fourth argument is
    -- quality, which is tooltip args[5]. Keep the two signatures distinct.
    for index = 2, 5 do if not canRead(args[index]) then return nil end end
    local output = C_TradeSkillUI and callOne(C_TradeSkillUI.GetRecipeOutputItemData,
        recipeID, args[2], args[3], args[5])
    if readableType(output, "table") then
        local id = itemIDFromLink(output.hyperlink)
        if id then return id, output.hyperlink end
        if positiveInteger(output.itemID) then return output.itemID, output.itemID end
    end
    return displayedItem(data, recipeID)
end

local function tooltipContext(tooltip)
    local info
    if readableType(tooltip.GetProcessingTooltipInfo, "function") then
        local ok
        ok, info = pcall(tooltip.GetProcessingTooltipInfo, tooltip)
        if not ok then return nil, nil, false end
    else
        info = tooltip.processingInfo
    end
    if not canRead(info) then return nil, nil, false end
    if info ~= nil and not readableType(info, "table") then
        return nil, nil, false
    end

    local getter, args
    if info then
        if not canRead(info.append) or not canRead(info.excludeLines)
            or not canRead(info.getterName) or not canRead(info.getterArgs) then
            return nil, nil, false
        end
        if info.append or info.excludeLines then
            return nil, nil, false
        end
        getter, args = info.getterName, info.getterArgs
        if getter ~= nil and not readableType(getter, "string") then
            return nil, nil, false
        end
    end
    return getter, args, true
end

local function actionIdentity(args)
    if not readableType(args, "table") or not positiveInteger(args[1])
        or not readableType(GetActionInfo, "function") then return nil end
    local ok, kind, id = pcall(GetActionInfo, args[1])
    if ok and readableType(kind, "string") and positiveInteger(id) then return kind, id end
end

local function macroItem(macroID)
    if not readableType(GetMacroItem, "function") then return nil end
    local ok, _, link = pcall(GetMacroItem, macroID)
    if not ok then return nil end
    return itemIDFromLink(link), link
end

local function isLoot(getter)
    return getter == "GetLootRollItem" or getter == "GetLootItem"
end

local function lootItem(getter, args)
    if not readableType(args, "table") or not canRead(args[1]) then return nil end
    if not positiveInteger(args[1]) and not (getter == "GetLootRollItem" and args[1] == 0) then return nil end
    local lookup = GetLootSlotLink
    if getter == "GetLootRollItem" then lookup = GetLootRollItemLink end
    local link = callOne(lookup, args[1])
    local id = itemIDFromLink(link)
    if id then return id, link end
    return nil, nil, "Item data unavailable"
end

local function resolveItem(tooltip, data)
    if not readableType(data, "table") then return nil end
    local getter, args, allowed = tooltipContext(tooltip)
    if not allowed then return nil end

    if isLoot(getter) then
        return lootItem(getter, args)
    elseif getter == "GetAction" then
        local kind, id = actionIdentity(args)
        if kind == "item" then return id, linkForRequestedID(data, id) end
        if kind == "macro" then return macroItem(id) end
        return nil -- An action-slot, macro or spell ID is never an item ID.
    elseif getter == "GetRecipeReagentItem" or getter == "GetRecipeResultItem" then
        return craftingTooltipItem(getter, args, data)
    elseif getter == "GetItemKey" or getter == "GetItemByID" then
        if not readableType(args, "table") or not positiveInteger(args[1]) then
            return nil
        end
        return args[1], linkForRequestedID(data, args[1])
    elseif getter == "GetHyperlink" then
        if not readableType(args, "table") then
            return nil
        end
        local link = args[1]
        return itemIDFromLink(link), link
    elseif getter == "GetBagItem" then
        if not readableType(args, "table") or not readableType(args[1], "number")
            or not positiveInteger(args[2]) then
            return nil
        end
        if C_Container then
            local link = callOne(C_Container.GetContainerItemLink, args[1], args[2])
            local id = itemIDFromLink(link)
            if id then
                return id, link
            end
            id = callOne(C_Container.GetContainerItemID, args[1], args[2])
            if positiveInteger(id) then
                return id, id
            end
        end
        -- Do not silently substitute an unrelated embedded item if a bag moved.
        return nil
    elseif getter ~= nil and not supportedGetters[getter] then
        -- Comparison and unknown custom contexts are
        -- intentionally excluded until their item identity is verified.
        return nil
    end

    local link = data.hyperlink
    if not canRead(link) then
        return nil
    end
    local id = itemIDFromLink(link)
    if id then
        return id, link
    end
    if not canRead(data.guid) then
        return nil
    end
    if data.guid ~= nil and C_Item then
        link = callOne(C_Item.GetItemLinkByGUID, data.guid)
        id = itemIDFromLink(link)
        if id then
            return id, link
        end
    end
    if positiveInteger(data.id) then
        return data.id, data.id
    end
end

local function spellIDFromLink(link)
    if not readableType(link, "string") then return nil end
    local id = link:match("|Hspell:(%d+)[:|]") or link:match("^spell:(%d+)[:|]?")
    id = id and tonumber(id)
    if positiveInteger(id) then return id end
end

local function nestedItem(data)
    -- Typed nested blocks identify displayed items. They are not spell IDs or
    -- localized text, and multiple different items must not become one price.
    local lineTypes = Enum and Enum.TooltipDataLineType
    local nestedType = lineTypes and lineTypes.NestedBlock
    if not canRead(nestedType) or nestedType == nil or not readableType(data.lines, "table") then return nil end
    local found
    for _, line in ipairs(data.lines) do
        if not readableType(line, "table") or not canRead(line.type) then return nil end
        if line.type == nestedType then
            if not canRead(line.tooltipType) or not canRead(line.tooltipID) then return nil end
            if line.tooltipType == Enum.TooltipDataType.Item and positiveInteger(line.tooltipID) then
                if found and found ~= line.tooltipID then return nil end
                found = line.tooltipID
            end
        end
    end
    return found
end

local knownSpellOutputs = {}

local function spellTooltipItem(tooltip, data, getter, args)
    if not readableType(data, "table") then return nil end
    local spellID
    if getter == "GetAction" then
        local kind, id = actionIdentity(args)
        if kind == "spell" then spellID = id
        elseif kind == "macro" then spellID = callOne(GetMacroSpell, id)
        else return nil end
    elseif getter == "GetSpellByID" then
        if not readableType(args, "table") then return nil end
        spellID = args[1]
    elseif getter == "GetHyperlink" then
        if not readableType(args, "table") then return nil end
        spellID = spellIDFromLink(args[1])
    elseif getter == "GetSpellBookItem" then
        if not readableType(args, "table") or not positiveInteger(args[1]) or not canRead(args[2]) then return nil end
        local info = C_SpellBook and callOne(C_SpellBook.GetSpellBookItemInfo, args[1], args[2])
        if readableType(info, "table") then spellID = info.spellID end
    elseif getter == nil then
        spellID = data.id -- Only in the registered Spell callback, never used as an item ID.
    else return nil end
    if not positiveInteger(spellID) then return nil end

    local recipe = C_TradeSkillUI and callOne(C_TradeSkillUI.GetRecipeInfo, spellID)
    if readableType(recipe, "table") and positiveInteger(recipe.recipeID) and recipe.recipeID == spellID then
        local output = callOne(C_TradeSkillUI.GetRecipeOutputItemData, spellID)
        if readableType(output, "table") then
            if not canRead(output.hyperlink) or not canRead(output.itemID) then return nil end
            local id = itemIDFromLink(output.hyperlink)
            if id then return id end
            if positiveInteger(output.itemID) then return output.itemID end
        end
        local schematic = callOne(C_TradeSkillUI.GetRecipeSchematic, spellID, false)
        if readableType(schematic, "table") and positiveInteger(schematic.recipeID)
            and schematic.recipeID == spellID and positiveInteger(schematic.outputItemID) then
            return schematic.outputItemID
        end
    end
    return knownSpellOutputs[spellID]
end

local function contextMismatch()
    -- Only a fixed EU/Alliance export is available. Do not display it as another
    -- faction's or region's price. There is no assumed ruleset-detection API.
    local faction = callOne(UnitFactionGroup, "player")
    if not readableType(faction, "string") then
        return "Unavailable for this faction"
    elseif faction ~= "Alliance" then
        return "Unavailable for " .. faction
    end
    if readableType(GetCurrentRegion, "function") then
        local region = callOne(GetCurrentRegion)
        if not readableType(region, "number") then
            return "Region unavailable"
        elseif region ~= 3 then
            return "EU data only"
        end
    end
end

local function auctionatorLoaded()
    local loaded
    if C_AddOns and readableType(C_AddOns.IsAddOnLoaded, "function") then
        loaded = callOne(C_AddOns.IsAddOnLoaded, "Auctionator")
    elseif readableType(IsAddOnLoaded, "function") then
        loaded = callOne(IsAddOnLoaded, "Auctionator")
    else
        loaded = readableType(Auctionator, "table")
    end
    -- If loading state cannot be checked, avoid adding a possible duplicate.
    return loaded ~= false
end

local function cachedVendorPrice(item)
    if not C_Item or not readableType(C_Item.GetItemInfo, "function")
        or not canRead(item) then
        return nil
    end
    local ok, price = pcall(function()
        return select(11, C_Item.GetItemInfo(item))
    end)
    if ok and positiveInteger(price) then
        return price
    end
end

local function addPriceLine(tooltip, label, value)
    tooltip:AddDoubleLine(label, value, 1, 0.82, 0, 1, 1, 1)
end

local function usableTooltip(tooltip)
    if not canRead(tooltip) then
        return false
    end
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip then
        return false
    end
    if not readableType(tooltip.IsForbidden, "function")
        or callOne(tooltip.IsForbidden, tooltip) ~= false then
        return false
    end
    return readableType(tooltip.AddDoubleLine, "function")
end

local function attachClearHook(tooltip)
    if not usableTooltip(tooltip) or not readableType(tooltip.HookScript, "function") then
        return nil
    end
    if states[tooltip] then
        return states[tooltip]
    end
    local state = { appended = false }
    local ok = pcall(tooltip.HookScript, tooltip, "OnTooltipCleared", function()
        state.appended = false
    end)
    if not ok then
        return nil
    end
    states[tooltip] = state
    return state
end

local function auctionText(data, itemID)
    local price = data and positiveInteger(itemID) and data.prices[itemID]
    local text = moneyText(price)
    if text and readableType(data.variants, "table")
        and canRead(data.variants[itemID]) and data.variants[itemID] == true then
        return "from " .. text
    end
    return text or "No auction data"
end

local function appendAuctionPrice(tooltip, itemID, item, unavailable, itemData)
    if not usableTooltip(tooltip) then
        return
    end
    local state = attachClearHook(tooltip)
    if not state or state.appended then
        return
    end
    if not positiveInteger(itemID) and not unavailable then
        return
    end

    -- Mark before appending, and reset only when Blizzard clears the tooltip.
    -- No tooltip text scanning, native line replacement or recursive Show().
    state.appended = true
    if itemData and positiveInteger(itemID) and not auctionatorLoaded() then
        local vendor = moneyText(cachedVendorPrice(item))
        if vendor then
            addPriceLine(tooltip, "Vendor", vendor)
        end
    end

    local mismatch = contextMismatch()
    if mismatch then
        addPriceLine(tooltip, "Auction API", mismatch)
        return
    end

    if unavailable then
        addPriceLine(tooltip, "Auction API", unavailable)
        return
    end

    local dataSet = snapshot()
    if not itemData or not ns.AppendRecipePrices(tooltip, itemID, itemData, dataSet) then
        addPriceLine(tooltip, "Auction API", auctionText(dataSet, itemID))
    end

    local age = sourceAge(dataSet)
    if not dataSet or not epoch(dataSet.sourceEpoch) then
        tooltip:AddDoubleLine("API data", "Source time unavailable; /fah", 0.6, 0.6, 0.6, 0.6, 0.6, 0.6)
    elseif age and age > STALE_SECONDS then
        tooltip:AddDoubleLine("API snapshot", ageText(age) .. " old", 0.6, 0.6, 0.6, 0.6, 0.6, 0.6)
    end
end

local function onItemTooltip(tooltip, data)
    if not usableTooltip(tooltip) then return end
    local itemID, item, unavailable = resolveItem(tooltip, data)
    if not itemID and not unavailable and readableType(data, "table") then
        local getter, args, allowed = tooltipContext(tooltip)
        if allowed and readableType(args, "table") and positiveInteger(args[1]) then
            if getter == "GetRecipeResultItem" then unavailable = "Output item unavailable"
            elseif getter == "GetRecipeReagentItem" and positiveInteger(args[2]) then unavailable = "Item data unavailable" end
        end
    end
    appendAuctionPrice(tooltip, itemID, item, unavailable, data)
end

local function onSpellTooltip(tooltip, data)
    if not usableTooltip(tooltip) then return end
    local getter, args, allowed = tooltipContext(tooltip)
    if not allowed then return end
    if isLoot(getter) then return onItemTooltip(tooltip, data) end
    local itemID = spellTooltipItem(tooltip, data, getter, args)
    if positiveInteger(itemID) then appendAuctionPrice(tooltip, itemID) end
end

local function say(message)
    print("|cffffd100Forever AH:|r " .. message)
end

SLASH_FOREVERAH1 = "/fah"
SlashCmdList.FOREVERAH = function(message)
    if not readableType(message, "string") then
        return
    end
    if ns.reminderCommand and ns.reminderCommand(message) then return end
    if ns.craftingCommand and ns.craftingCommand(message) then return end
    if message:lower():match("^%s*reload%s*$") then
        local combat = callOne(InCombatLockdown)
        if combat ~= false then
            say("Reload is unavailable during combat. Try /fah reload afterwards.")
        elseif readableType(ReloadUI, "function") then
            ReloadUI()
        end
        return
    end

    local dataSet = snapshot()
    local count = dataSet and positiveInteger(dataSet.itemCount) and dataSet.itemCount or 0
    say("Source: EU / PvP / Alliance, auction house 110. " .. count .. " item prices loaded.")
    local source = dataSet and epoch(dataSet.sourceEpoch)
    if source then
        local stamp = callOne(date, "%Y-%m-%d %H:%M:%S", source)
        say("API snapshot: " .. (readableType(stamp, "string") and stamp or tostring(source))
            .. "; source age: " .. ageText(sourceAge(dataSet)) .. ".")
    else
        say("No verified API source timestamp is loaded. Run the companion app and /reload.")
    end
    say("Auction API is the lowest buyout per unit. 'from' means the minimum across item variants.")
    say("Use /reload after the companion updates Data.lua. /fah reload reloads now outside combat.")
end

if TooltipDataProcessor and readableType(TooltipDataProcessor.AddTooltipPostCall, "function")
    and Enum and Enum.TooltipDataType and canRead(Enum.TooltipDataType.Item) then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItemTooltip)
    if canRead(Enum.TooltipDataType.Spell) and Enum.TooltipDataType.Spell ~= nil then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Spell, onSpellTooltip)
    end
end

-- Timed reminders only: the running UI cannot inspect a newly exported file.
-- Append inside Tooltip.lua's existing namespace/helper scope. The TOC should
-- declare only the settings table: ## SavedVariables: ForeverAHSettings
do
    local REMINDER_SECONDS = 60 * 60
    local CHECK_SECONDS = 30
    local loadedAt = currentTime()
    local settingsReady = false
    local started = false
    local ticker
    local frame

    local function initializeSettings()
        if not readableType(ForeverAHSettings, "table") then
            ForeverAHSettings = {}
        end
        if not readableType(ForeverAHSettings.remindersEnabled, "boolean") then
            ForeverAHSettings.remindersEnabled = true
        end
        if not positiveInteger(ForeverAHSettings.lastReminderAt) then
            ForeverAHSettings.lastReminderAt = 0
        end
        settingsReady = true
        return ForeverAHSettings
    end

    local function checkedTime(now)
        local dataSet = ns.data
        if readableType(dataSet, "table") and positiveInteger(dataSet.checkedEpoch)
            and dataSet.checkedEpoch <= now then
            return dataSet.checkedEpoch
        end
        -- Unknown or future export timestamps get one hour from this UI load.
        if not positiveInteger(loadedAt) or loadedAt > now then
            loadedAt = now
        end
        return loadedAt
    end

    local function checkReminder()
        if not settingsReady then
            return false
        end
        local settings = ForeverAHSettings
        if not readableType(settings, "table") or settings.remindersEnabled ~= true then
            return false
        end
        local now = currentTime()
        if not positiveInteger(now) then
            return false
        end
        local checked = checkedTime(now)
        if now - checked < REMINDER_SECONDS then
            return false
        end
        local last = settings.lastReminderAt
        if not positiveInteger(last) or last > now then
            -- A corrected system/server clock must not suppress alerts forever.
            last = 0
            settings.lastReminderAt = 0
        end
        if now - last < REMINDER_SECONDS then
            return false
        end
        if contextMismatch() ~= nil then
            return false
        end
        -- Unknown combat state is deferred too. PLAYER_REGEN_ENABLED retries.
        if callOne(InCombatLockdown) ~= false then
            return false
        end

        settings.lastReminderAt = now
        say("The app may have newer AH prices. Use /reload to load the latest export. "
            .. "Loaded export checked " .. ageText(now - checked) .. " ago.")
        if UIErrorsFrame and readableType(UIErrorsFrame.AddMessage, "function") then
            callOne(UIErrorsFrame.AddMessage, UIErrorsFrame,
                "Forever AH: check for newer AH prices with /reload.", 1, 0.82, 0)
        end
        return true
    end

    -- Public namespace functions support slash routing and deterministic tests.
    ns.remindersCheck = checkReminder
    ns.reminderCommand = function(message)
        if not readableType(message, "string") then
            return false
        end
        local command = message:lower():match("^%s*(.-)%s*$")
        if command ~= "notify" and not command:match("^notify%s") then
            return false
        end
        local settings = settingsReady and ForeverAHSettings or initializeSettings()
        if command == "notify on" then
            settings.remindersEnabled = true
            say("Hourly price-refresh reminders enabled. They wait until combat ends.")
        elseif command == "notify off" then
            settings.remindersEnabled = false
            say("Price-refresh reminders disabled. Use /fah notify on to enable them.")
        elseif command == "notify" or command == "notify status" then
            say("Price-refresh reminders: " .. (settings.remindersEnabled and "on" or "off")
                .. ". At most once an hour when the loaded export is an hour old.")
            say("This is a time-based reminder; the addon cannot detect a newer file until /reload.")
        else
            say("Use /fah notify on, /fah notify off, or /fah notify status.")
        end
        return true
    end

    local function startReminders()
        initializeSettings()
        if started then
            return
        end
        started = true
        if C_Timer and readableType(C_Timer.NewTicker, "function") then
            local ok, newTicker = pcall(C_Timer.NewTicker, CHECK_SECONDS, checkReminder)
            if ok then
                ticker = newTicker
            end
        end
        if C_Timer and readableType(C_Timer.After, "function") then
            callOne(C_Timer.After, 10, checkReminder)
        else
            checkReminder()
        end
    end

    frame = callOne(CreateFrame, "Frame")
    if frame and readableType(frame.RegisterEvent, "function")
        and readableType(frame.SetScript, "function") then
        frame:RegisterEvent("ADDON_LOADED")
        frame:RegisterEvent("PLAYER_LOGIN")
        frame:RegisterEvent("PLAYER_REGEN_ENABLED")
        frame:SetScript("OnEvent", function(_, event, addonName)
            if not readableType(event, "string") then
                return
            end
            if event == "ADDON_LOADED" then
                if readableType(addonName, "string") and addonName == "ForeverAH" then
                    initializeSettings()
                    -- Covers an explicit late load after the normal login event.
                    if callOne(IsLoggedIn) == true then
                        startReminders()
                    end
                end
            elseif event == "PLAYER_LOGIN" then
                startReminders()
            elseif event == "PLAYER_REGEN_ENABLED" then
                checkReminder()
            end
        end)
    end
end

-- Read-only crafting estimates. Uses the selected recipe/allocations, never
-- changes reagents or invokes a craft. Prices remain API snapshot asking prices.
do
    local MAX_VALUE = 9007199254740991
    local function field(object, key)
        if not readableType(object, "table") then return nil end
        local value = object[key]
        if canRead(value) then return value end
    end

    local function invoke(object, method, ...)
        return callOne(field(object, method), object, ...)
    end

    local function checkedInvoke(object, method, ...)
        local fn = field(object, method)
        if not readableType(fn, "function") then return false end
        for index = 1, select("#", ...) do
            if not canRead(select(index, ...)) then return false end
        end
        local ok, value = pcall(fn, object, ...)
        if not ok or not canRead(value) then return false end
        return true, value
    end

    local function quantity(value)
        return readableType(value, "number") and value >= 0
            and value <= MAX_VALUE and value == math.floor(value) and value or nil
    end

    local function itemPrice(data, itemID)
        if not positiveInteger(itemID) or not data then return nil end
        local value = field(data.prices, itemID)
        return positiveInteger(value) and value or nil
    end

    local function note(model, text)
        for _, existing in ipairs(model.notes) do
            if existing == text then return end
        end
        model.notes[#model.notes + 1] = text
    end

    local function missing(model, text)
        model.complete = false
        model.missing = model.missing + 1
        if text then note(model, text) end
    end

    local function addCost(model, price, count)
        if not positiveInteger(price) then
            model.missingAuctionData = true
            missing(model, "No auction data for a selected input.")
            return false
        end
        if not quantity(count) or price * count > MAX_VALUE
            or model.knownCost + price * count > MAX_VALUE then
            missing(model, "A selected input cost is unavailable.")
            return false
        end
        model.knownCost = model.knownCost + price * count
        return true
    end

    local function markVariant(model, data, itemID)
        if data and readableType(data.variants, "table") and field(data.variants, itemID) == true then
            model.variant = true
        end
    end

    local function requiredSlot(slot)
        if field(slot, "required") == true then return true end
        local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
        return canRead(basic) and basic ~= nil and field(slot, "reagentType") == basic
    end

    local function costSlot(model, data, transaction, slotIndex, slot)
        local reagents = field(slot, "reagents")
        local required = requiredSlot(slot)
        if not readableType(reagents, "table") then
            if required then missing(model, "Required reagent information is unavailable.") end
            return
        end
        local allocationsOK, allocations = true, nil
        if transaction then
            allocationsOK, allocations = checkedInvoke(transaction, "GetAllocations", slotIndex)
        elseif not required then
            if field(slot, "required") ~= false then missing(model, "Unknown reagent slot.") end
            return
        end
        if not allocationsOK or (allocations ~= nil and not readableType(allocations, "table")) then
            missing(model, "Selected reagent allocations are unavailable.")
            return
        end
        local selected, selectedOptions, selectedReagent = 0, 0, nil
        for _, reagent in ipairs(reagents) do
            if not readableType(reagent, "table") then
                missing(model, "A reagent is inaccessible.")
                return
            end
            local allocation, count = nil, 0
            if allocations then
                local ok
                ok, allocation = checkedInvoke(allocations, "FindAllocationByReagent", reagent)
                if not ok then
                    missing(model, "A selected reagent is inaccessible.")
                    return
                end
            end
            if allocation then count = quantity(invoke(allocation, "GetQuantity")) end
            if count == nil then
                missing(model, "A selected reagent quantity is unavailable.")
                return
            end
            if count > 0 then
                selected = selected + count
                selectedOptions = selectedOptions + 1
                selectedReagent = reagent
                local itemID = field(reagent, "itemID")
                local price = itemPrice(data, itemID)
                addCost(model, price, count)
                markVariant(model, data, itemID)
            end
        end
        if not required then return end

        local variable = field(slot, "variableQuantities")
        local variableQuantity = readableType(variable, "table") and #variable > 0
        local needed = quantity(field(slot, "quantityRequired"))
        if variableQuantity and selectedOptions > 1 then
            missing(model, "Mixed variable-quantity inputs cannot be valued completely.")
            return
        elseif variableQuantity and selectedOptions == 1 then
            needed = quantity(invoke(transaction, "GetQuantityRequiredInSlot", slotIndex, selectedReagent))
        end
        if variableQuantity and selectedOptions == 0 then
            -- Alternatives may need different quantities. Compare full recipe
            -- costs for each option, rather than only their per-unit prices.
            local bestCost, bestPrice, bestCount, bestID
            for _, reagent in ipairs(reagents) do
                local id = field(reagent, "itemID")
                local price = itemPrice(data, id)
                local count
                if transaction then
                    count = quantity(invoke(transaction, "GetQuantityRequiredInSlot", slotIndex, reagent))
                elseif positiveInteger(id) then
                    for _, option in ipairs(variable) do
                        if field(field(option, "reagent"), "itemID") == id then
                            count = quantity(field(option, "quantity"))
                            break
                        end
                    end
                end
                if price and count and count > 0 and price * count <= MAX_VALUE
                    and (not bestCost or price * count < bestCost) then
                    bestCost, bestPrice, bestCount, bestID = price * count, price, count, id
                end
            end
            if not bestCost then
                local anyPrice = false
                for _, reagent in ipairs(reagents) do
                    if itemPrice(data, field(reagent, "itemID")) then anyPrice = true; break end
                end
                if not anyPrice then model.missingAuctionData = true end
                missing(model, anyPrice and "A required variable-quantity input has no known total cost."
                    or "No auction data for a required variable-quantity input.")
            else
                addCost(model, bestPrice, bestCount)
                markVariant(model, data, bestID)
                model.estimated = true
            end
            return
        end
        if needed == nil then
            missing(model, "A required reagent quantity is unavailable.")
            return
        end
        local remaining = math.max(0, needed - selected)
        if remaining == 0 then return end

        local bestPrice, bestID
        if variableQuantity and selectedReagent then
            bestID = field(selectedReagent, "itemID")
            bestPrice = itemPrice(data, bestID)
        else
            for _, reagent in ipairs(reagents) do
                local id = field(reagent, "itemID")
                local price = itemPrice(data, id)
                if price and (not bestPrice or price < bestPrice) then
                    bestPrice, bestID = price, id
                end
            end
        end
        if bestPrice then
            addCost(model, bestPrice, remaining)
            markVariant(model, data, bestID)
            model.estimated = true
        else
            model.missingAuctionData = true
            missing(model, "No auction data for a required input (currencies are not priced).")
        end
    end

    local function estimate(form, recipeID, fallbackOutput)
        local recipeInfo
        if form then
            recipeInfo = invoke(form, "GetRecipeInfo")
            recipeID = field(recipeInfo, "recipeID")
        elseif C_TradeSkillUI then
            recipeInfo = callOne(C_TradeSkillUI.GetRecipeInfo, recipeID)
            if field(recipeInfo, "recipeID") ~= recipeID then recipeInfo = nil end
        end
        if not positiveInteger(recipeID) then return nil end
        local model = { recipeID = recipeID, knownCost = 0, complete = true,
            estimated = false, missing = 0, notes = {}, variant = false, outputItemID = fallbackOutput }
        local mismatch = contextMismatch()
        if mismatch then
            model.complete = false
            model.unavailable = mismatch
            return model
        end
        local data = snapshot()
        model.sourceAge = sourceAge(data)
        if not data then
            model.complete = false
            model.noAuctionData = true
            model.unavailable = "No auction data loaded; run the companion app and /reload."
            return model
        end
        local transaction = invoke(form, "GetTransaction")
        if form and not readableType(transaction, "table") then
            model.complete = false
            model.unavailable = "Recipe selections are not ready"
            return model
        end
        local schematic = invoke(transaction, "GetRecipeSchematic")
        local level = invoke(form, "GetCurrentRecipeLevel")
        if not readableType(schematic, "table") and C_TradeSkillUI then
            schematic = callOne(C_TradeSkillUI.GetRecipeSchematic, recipeID,
                field(recipeInfo, "isRecraft") == true, level)
        end
        if not form and field(schematic, "recipeID") ~= recipeID then
            model.complete = false
            model.unavailable = "Recipe ingredients unavailable"
            return model
        end
        local salvageType = Enum and Enum.TradeskillRecipeType and Enum.TradeskillRecipeType.Salvage
        if salvageType ~= nil and field(schematic, "recipeType") == salvageType then
            model.complete = false
            model.unavailable = "Salvage estimates are not supported"
            return model
        end
        if field(schematic, "isRecraft") == true or field(recipeInfo, "isRecraft") == true
            or invoke(transaction, "IsRecraft") == true then
            model.complete = false
            model.unavailable = "Recraft estimates exclude the existing item and are unavailable"
            return model
        end
        local slots = field(schematic, "reagentSlotSchematics")
        if not readableType(slots, "table") or (not form and #slots == 0) then
            model.complete = false
            model.unavailable = "Recipe ingredients unavailable"
            return model
        end
        for slotIndex, slot in ipairs(slots) do
            if readableType(slot, "table") then
                costSlot(model, data, transaction, slotIndex, slot)
            else
                missing(model, "A recipe slot is inaccessible.")
            end
        end
        if model.complete then model.cost = model.knownCost end
        if model.estimated then note(model, "Unallocated required inputs use the cheapest priced option.") end

        -- This table contains modified/quality inputs for the output API. It
        -- deliberately was NOT used above as the complete ingredient list.
        local modified = invoke(transaction, "CreateCraftingReagentInfoTbl")
        local allocationGUID = invoke(transaction, "GetAllocationItemGUID")
        local outputInfo, qualityOverride
        local qualities = C_TradeSkillUI and callOne(C_TradeSkillUI.GetRecipeQualityItemIDs, recipeID)
        local recipeQualities = field(recipeInfo, "qualityIDs")
        local multipleQualities = (readableType(qualities, "table") and #qualities > 1)
            or (readableType(recipeQualities, "table") and #recipeQualities > 1)
        if multipleQualities and not form then
            model.outputProblem = "Output quality unavailable"
        elseif multipleQualities then
            local concentration = invoke(transaction, "IsApplyingConcentration")
            local operation = callOne(C_TradeSkillUI and C_TradeSkillUI.GetCraftingOperationInfo, recipeID,
                modified, allocationGUID, concentration == true)
            -- Match the displayed result without calling the form helper,
            -- which can change the transaction's concentration selection.
            if not operation and concentration == true then
                operation = callOne(C_TradeSkillUI and C_TradeSkillUI.GetCraftingOperationInfo,
                    recipeID, modified, allocationGUID, false)
            end
            local qualityIndex = field(operation, "craftingQuality")
            qualityOverride = positiveInteger(qualityIndex) and field(recipeQualities, qualityIndex) or nil
            if not positiveInteger(qualityOverride) then
                qualityOverride = field(operation, "guaranteedCraftingQualityID")
            end
            if not positiveInteger(qualityOverride) then
                model.outputProblem = "Output quality unavailable"
            end
        end
        if not model.outputProblem and C_TradeSkillUI then
            outputInfo = callOne(C_TradeSkillUI.GetRecipeOutputItemData,
                recipeID, modified, allocationGUID, qualityOverride)
        end
        local outputID = field(outputInfo, "itemID")
        if not positiveInteger(outputID) then outputID = itemIDFromLink(field(outputInfo, "hyperlink")) end
        if not model.outputProblem and not positiveInteger(outputID) then
            outputID = field(schematic, "outputItemID")
            if not positiveInteger(outputID) then outputID = fallbackOutput end
        end
        model.outputItemID = outputID
        local outputPrice = itemPrice(data, outputID)
        local minimum = quantity(field(schematic, "quantityMin"))
        local maximum = quantity(field(schematic, "quantityMax"))
        if outputPrice and minimum and minimum > 0 and outputPrice * minimum <= MAX_VALUE then
            model.outputUnitPrice = outputPrice
            model.outputMin = minimum
            model.outputMax = maximum and math.max(minimum, maximum) or minimum
            model.outputValue = outputPrice * minimum
            markVariant(model, data, outputID)
            if model.outputMax > minimum then
                note(model, "Value uses the minimum yield (" .. minimum .. " of " .. minimum .. "-" .. model.outputMax .. ").")
            end
        elseif not model.outputProblem then
            if positiveInteger(outputID) and not outputPrice then
                model.outputAuctionDataMissing = true
                model.outputProblem = "No auction data for the output item"
            else
                model.outputProblem = positiveInteger(outputID) and "Output quantity/value unavailable"
                    or "No saleable output item supplied"
            end
        end
        if model.cost ~= nil and model.outputValue ~= nil then
            model.profit = model.outputValue - model.cost
            -- The fixed Alliance market keeps 5%, rounded down in copper.
            -- Estimate one sale of the minimum yield; split sales may round
            -- differently. Successful-sale deposits are returned to the seller.
            model.ahCut = math.floor(model.outputValue / 20)
            model.profitAfterFees = model.outputValue - model.ahCut - model.cost
        end
        if model.variant then note(model, "Some prices are minima across item variants.") end
        return model
    end

    function ns.ReadCraftingEstimate(form)
        if form then return estimate(form) end
    end

    local panel, enabled = nil, true
    local function hidePanel()
        if panel then invoke(panel, "Hide") end
    end

    local function showMoney(value, missingText)
        if value == nil then return missingText or "Unavailable" end
        if value == 0 then return callOne(GetMoneyString, 0, true) or "0" end
        if value < 0 then return "|cffff6060-" .. (moneyText(-value) or "?") .. "|r" end
        return moneyText(value) or "Unavailable"
    end

    local function estimateTexts(model)
        local costMissing = (model.noAuctionData or model.missingAuctionData) and "No auction data" or "Unavailable"
        local outputMissing = (model.noAuctionData or model.outputAuctionDataMissing) and "No auction data" or "Unavailable"
        local profitMissing = (model.noAuctionData or model.missingAuctionData or model.outputAuctionDataMissing)
            and "No auction data" or "Unavailable"
        return showMoney(model.cost, costMissing), showMoney(model.outputValue, outputMissing),
            showMoney(model.profit, profitMissing), showMoney(model.profitAfterFees, profitMissing)
    end

    local function recipeForItem(itemID, data)
        local entry = ns.recipeIndex and ns.recipeIndex[itemID]
        if entry then return true, entry[1], entry[2] end
        if not C_Item or not readableType(C_Item.GetItemInfoInstant, "function") then return false end
        local ok, _, _, _, _, _, class = pcall(C_Item.GetItemInfoInstant, itemID)
        local recipeClass = Enum.ItemClass and Enum.ItemClass.Recipe or 9
        if not ok or not canRead(class) or class ~= recipeClass then return false end

        local output = nestedItem(data)
        if not output or output == itemID then output = itemIDFromLink(data.hyperlink) end
        if output == itemID then output = nil end
        local recipeID
        if readableType(C_Item.GetItemSpell, "function") then
            local success, _, spellID = pcall(C_Item.GetItemSpell, itemID)
            if success and positiveInteger(spellID) then recipeID = spellID end
        end
        return true, recipeID, output
    end

    function ns.AppendRecipePrices(tooltip, itemID, data, prices)
        local recipe, recipeID, output = recipeForItem(itemID, data)
        if not recipe then return false end
        addPriceLine(tooltip, "Auction API (recipe)", auctionText(prices, itemID))
        local model = recipeID and estimate(nil, recipeID, output)
            or { outputItemID = output, noAuctionData = not prices }
        local cost, value, before, after = estimateTexts(model)
        local outputID = model.outputItemID
        local each = positiveInteger(outputID) and auctionText(prices, outputID) or "Unavailable"
        addPriceLine(tooltip, "Crafted item (each)", each)
        addPriceLine(tooltip, "Reagent cost", cost)
        if model.outputMin and (model.outputMin > 1 or model.outputMax > model.outputMin) then
            addPriceLine(tooltip, "Output value (x" .. model.outputMin .. ")", value)
        end
        addPriceLine(tooltip, "Profit (before AH fees)", before)
        addPriceLine(tooltip, "Profit (after 5% AH cut)", after)
        return true
    end

    local PANEL_WIDTH = 410

    local function makePanel(parent)
        if panel then return panel end
        if not readableType(CreateFrame, "function") then return nil end
        local created = callOne(CreateFrame, "Frame", "ForeverAHCraftingPanel", parent, "BackdropTemplate")
        if not created or not readableType(created.CreateFontString, "function") then return nil end
        local ok = pcall(function()
            created:SetSize(PANEL_WIDTH, 250)
            created:SetPoint("TOPLEFT", parent, "TOPRIGHT", 8, -35)
            created:SetClampedToScreen(true)
            if created.SetBackdrop then
                created:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
                    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = true, tileSize = 16,
                    edgeSize = 16, insets = { left = 4, right = 4, top = 4, bottom = 4 } })
                created:SetBackdropColor(0.06, 0.06, 0.06, 0.97)
            end
            created:SetMovable(true)
            created:EnableMouse(true)
            created:RegisterForDrag("LeftButton")
            created:SetScript("OnDragStart", function(self)
                if callOne(InCombatLockdown) == false then self:StartMoving() end
            end)
            created:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
            created.title = created:CreateFontString(nil, "OVERLAY", "GameFontNormal")
            created.title:SetPoint("TOPLEFT", 12, -12)
            created.title:SetText("Forever AH | API estimate per craft")
            created.rows = {}
            for index, label in ipairs({ "Reagent cost", "Output value", "Profit (before AH fees)", "Profit (after 5% AH cut)" }) do
                local left = created:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
                left:SetPoint("TOPLEFT", 12, -18 - index * 23)
                left:SetText(label)
                local right = created:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                right:SetPoint("TOPRIGHT", -12, -18 - index * 23)
                right:SetJustifyH("RIGHT")
                created.rows[index] = right
            end
            created.details = created:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            created.details:SetPoint("TOPLEFT", 12, -134)
            created.details:SetWidth(PANEL_WIDTH - 24)
            created.details:SetJustifyH("LEFT")
            created.details:SetTextColor(0.7, 0.7, 0.7)
        end)
        if not ok then invoke(created, "Hide"); return nil end
        panel = created
        return panel
    end

    function ns.UpdateCraftingPanel()
        if not enabled or not readableType(ProfessionsFrame, "table")
            or invoke(ProfessionsFrame, "IsShown") ~= true then
            hidePanel()
            return
        end
        local page = field(ProfessionsFrame, "CraftingPage")
        if invoke(page, "IsShown") ~= true then hidePanel(); return end
        local form = field(page, "SchematicForm")
        local model = ns.ReadCraftingEstimate(form)
        if not model then hidePanel(); return end
        -- Creating or moving our optional panel is deferred while in combat.
        if not panel and callOne(InCombatLockdown) ~= false then return end
        local view = makePanel(ProfessionsFrame)
        if not view then return end
        local cost, value, before, after = estimateTexts(model)
        view.rows[1]:SetText(cost)
        view.rows[2]:SetText(value)
        view.rows[3]:SetText(before)
        view.rows[4]:SetText(after)
        local details = { "EU PvP Alliance | snapshot " .. ageText(model.sourceAge) .. " old" }
        if model.unavailable then details[#details + 1] = model.unavailable end
        if model.missing > 0 then
            details[#details + 1] = model.missing .. " input(s) unavailable; known subtotal " .. showMoney(model.knownCost) .. "."
        end
        if model.outputProblem then details[#details + 1] = model.outputProblem .. "." end
        for _, text in ipairs(model.notes) do details[#details + 1] = text end
        details[#details + 1] = "After-fee profit assumes one successful sale of the minimum output, minus a 5% AH cut. Refunded deposit excluded; failed/cancelled deposits not included. No sale guarantee. Drag to move."
        view.details:SetText(table.concat(details, "\n"))
        local height = callOne(view.details.GetStringHeight, view.details)
        view:SetSize(PANEL_WIDTH, 148 + (readableType(height, "number") and math.max(64, height) or 80))
        view:Show()
    end

    ns.craftingCommand = function(argument)
        if not readableType(argument, "string") then return false end
        argument = argument:lower():match("^%s*(.-)%s*$")
        if argument ~= "crafting" and not argument:match("^crafting%s") then return false end
        if argument == "crafting off" then
            enabled = false; hidePanel(); say("Crafting API panel hidden for this session.")
        elseif argument == "crafting on" then
            enabled = true; ns.UpdateCraftingPanel(); say("Crafting API panel enabled.")
        else
            say("Crafting panel is " .. (enabled and "on" or "off") .. "; use /fah crafting on or off.")
        end
        return true
    end

    -- A light timer also covers profession frames loaded after this addon.
    -- Hidden/non-crafting windows return before any recipe API calls.
    if C_Timer and readableType(C_Timer.NewTicker, "function") then
        C_Timer.NewTicker(1, ns.UpdateCraftingPanel)
    end
end

-- BEGIN generated recipe index (scripts/recipe_index.py)
--[=[
LibProfessionDB v1.10.1, WoW Forever 1.60.1.70938, teaching items and crafted IDs
https://www.curseforge.com/wow/addons/libprofessiondb/files/9653856

MIT License

Copyright (c) 2026 Pimptasty

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
]=]
ns.recipeIndex = {
    [728]={2543,733}, [2406]={2158,2307}, [2407]={2163,2311}, [2408]={2164,2312},
    [2409]={2169,2317}, [2553]={3230,2457}, [2555]={2335,2459}, [2598]={2389,2572},
    [2601]={2403,2585}, [2697]={2542,724}, [2698]={2545,2682}, [2699]={2547,1082},
    [2700]={2548,2685}, [2701]={2549,1017}, [2881]={2667,2864}, [2882]={3330,3481},
    [2883]={3295,3490}, [2889]={2795,2888}, [3393]={3172,3384}, [3394]={3174,3386},
    [3395]={3175,3387}, [3396]={2333,3390}, [3608]={3297,3492}, [3609]={3321,3471},
    [3610]={3325,3474}, [3611]={3334,3484}, [3612]={3336,3485}, [3678]={3370,3662},
    [3679]={3371,3220}, [3680]={3372,3663}, [3681]={3373,3664}, [3682]={3376,3665},
    [3683]={3377,3666}, [3734]={3397,3726}, [3735]={3398,3727}, [3736]={3399,3728},
    [3737]={3400,3729}, [3830]={3450,3825}, [3831]={3451,3826}, [3832]={3453,3828},
    [3866]={3493,3850}, [3867]={3495,3852}, [3868]={3497,3854}, [3869]={3500,3856},
    [3870]={3504,3840}, [3871]={3505,3841}, [3872]={3507,3843}, [3873]={3511,3845},
    [3874]={3513,3846}, [3875]={3515,3847}, [4292]={3758,4241}, [4293]={3762,4244},
    [4294]={3767,4250}, [4296]={3769,4252}, [4297]={3771,4254}, [4298]={3775,4258},
    [4299]={3773,4256}, [4300]={3777,4260}, [4301]={3779,4264}, [4345]={3847,4313},
    [4346]={3844,4311}, [4347]={3849,4315}, [4348]={3868,4331}, [4349]={3851,4317},
    [4350]={3856,4321}, [4351]={3858,4323}, [4352]={3860,4325}, [4353]={3863,4328},
    [4354]={3872,4335}, [4355]={3862,4327}, [4356]={3864,4329}, [4408]={3928,4401},
    [4409]={3933,4367}, [4410]={3940,4373}, [4411]={3944,4376}, [4412]={3954,4383},
    [4413]={3959,4388}, [4414]={3960,4403}, [4415]={3966,4393}, [4416]={3968,4395},
    [4417]={3972,4398}, [4597]={4508,4596}, [4609]={4094,4457}, [4624]={4942,4623},
    [5083]={5244,5081}, [5482]={6412,5472}, [5483]={6413,5473}, [5484]={6414,5474},
    [5485]={6415,5476}, [5486]={6416,5477}, [5487]={6417,5478}, [5488]={6418,5479},
    [5489]={6419,5480}, [5528]={6501,5526}, [5543]={6518,5541}, [5578]={2673,2869},
    [5640]={6617,5631}, [5642]={6624,5634}, [5643]={6618,5633}, [5771]={6686,5762},
    [5772]={6688,5763}, [5773]={6692,5770}, [5774]={6693,5764}, [5775]={6695,5765},
    [5786]={6702,5780}, [5787]={6703,5781}, [5788]={6704,5782}, [5789]={6705,5783},
    [5972]={7133,5958}, [5973]={7149,5963}, [5974]={7153,5965}, [6039]={7213,6038},
    [6044]={7221,6042}, [6045]={7222,6043}, [6046]={7224,6041}, [6047]={3503,3837},
    [6053]={7255,6051}, [6054]={7256,6048}, [6055]={7257,6049}, [6056]={7258,6050},
    [6057]={7259,6052}, [6068]={3449,3824}, [6211]={3188,3391}, [6270]={7630,6240},
    [6271]={7629,6239}, [6272]={7633,6242}, [6274]={7639,6263}, [6275]={7643,6264},
    [6325]={7751,6290}, [6326]={7752,787}, [6328]={7753,4592}, [6329]={7754,6316},
    [6330]={7755,4593}, [6342]={7443}, [6344]={7766}, [6345]={7771},
    [6346]={7776}, [6347]={7782}, [6348]={7786}, [6349]={7793},
    [6368]={7827,5095}, [6369]={7828,4594}, [6375]={7859}, [6376]={7863},
    [6377]={7867}, [6390]={7892,6384}, [6391]={7893,6385}, [6401]={3870,4333},
    [6454]={7935,6453}, [6474]={7953,6466}, [6475]={7954,6467}, [6476]={7955,6468},
    [6661]={8238,6657}, [6663]={8240,6662}, [6672]={8243,4852}, [6710]={8322,6709},
    [6716]={8339,6714}, [6735]={8367,6731}, [6892]={8607,6890}, [7084]={8793,7059},
    [7085]={8795,7060}, [7086]={8797,7061}, [7087]={8789,7056}, [7088]={8802,7063},
    [7089]={8786,7053}, [7090]={8784,7065}, [7091]={8782,7049}, [7092]={8780,7047},
    [7114]={3854,4319}, [7192]={8895,7189}, [7288]={9064,7280}, [7289]={9070,7283},
    [7290]={9072,7284}, [7360]={3765,4248}, [7361]={9146,7349}, [7362]={9147,7352},
    [7363]={9148,7358}, [7364]={9149,7359}, [7449]={9195,7373}, [7450]={9197,7375},
    [7451]={9202,7386}, [7452]={9207,7390}, [7453]={9208,7391}, [7560]={9269,7506},
    [7561]={9273,7148}, [7613]={3772,4255}, [7678]={9513,7676}, [7742]={3971,4397},
    [7975]={9933,7921}, [7976]={9939,7967}, [7978]={9811,7913}, [7979]={9813,7914},
    [7980]={9814,7915}, [7981]={9818,7916}, [7982]={9820,7917}, [7983]={9945,7926},
    [7984]={9950,7927}, [7985]={9952,7928}, [7989]={9964,7969}, [7990]={9970,7934},
    [7991]={9966,7932}, [7992]={9995,7942}, [7993]={10005,7944}, [7995]={9937,7924},
    [8028]={10009,7946}, [8029]={9997,7943}, [8030]={10013,7947}, [8384]={10490,8174},
    [8385]={10509,8187}, [8386]={10520,8200}, [8387]={10531,8201}, [8388]={10550,8195},
    [8389]={10560,8202}, [8390]={10562,8216}, [8395]={10525,8203}, [8397]={10533,8205},
    [8398]={10542,8204}, [8399]={10554,8209}, [8400]={10564,8207}, [8401]={10568,8206},
    [8402]={10570,8208}, [8403]={10529,8210}, [8404]={10544,8211}, [8405]={10546,8214},
    [8406]={10566,8213}, [8407]={10572,8212}, [8408]={10574,8215}, [8409]={10516,8192},
    [9293]={11453,9036}, [9294]={11458,9144}, [9295]={11464,9172}, [9296]={11466,9088},
    [9297]={11468,9197}, [9298]={11472,9206}, [9300]={11477,9224}, [9301]={11476,9264},
    [9302]={11473,9210}, [9303]={11459,9149}, [9304]={11479,3577}, [9305]={11480,6037},
    [9367]={11643,9366}, [10300]={12056,10007}, [10301]={12059,10008}, [10302]={12060,10009},
    [10311]={12064,10052}, [10312]={12066,10018}, [10314]={12075,10054}, [10315]={12078,10029},
    [10316]={12047,10048}, [10317]={12080,10055}, [10318]={12081,10030}, [10320]={12084,10033},
    [10321]={12085,10034}, [10323]={12089,10035}, [10325]={12091,10040}, [10326]={12093,10036},
    [10424]={12259,10423}, [10463]={12086,10025}, [10601]={12587,10499}, [10602]={12597,10546},
    [10603]={12607,10501}, [10604]={12614,10510}, [10605]={12615,10502}, [10606]={12616,10518},
    [10607]={12617,10506}, [10608]={12620,10548}, [10609]={12624,10576}, [10644]={11456,9061},
    [10713]={11454,9060}, [10728]={3873,4336}, [10858]={3494,3851}, [11038]={13380},
    [11039]={13419}, [11081]={13464}, [11098]={13522}, [11101]={13536},
    [11150]={13612}, [11151]={13617}, [11152]={13620}, [11163]={13646},
    [11164]={13653}, [11165]={13655}, [11166]={13698}, [11167]={13687},
    [11168]={13689}, [11202]={13817}, [11203]={13841}, [11204]={13846},
    [11205]={13868}, [11206]={13882}, [11207]={13898}, [11208]={13915},
    [11223]={13931}, [11224]={13933}, [11225]={13945}, [11226]={13947},
    [11610]={15292,11608}, [11611]={15294,11607}, [11612]={15296,11604}, [11614]={15293,11606},
    [11615]={15295,11605}, [11813]={15596,11811}, [11827]={15633,11826}, [11828]={15628,11825},
    [12162]={3492,3849}, [12163]={3496,3853}, [12164]={3498,3855}, [12226]={15935,12224},
    [12227]={15853,12209}, [12228]={15855,12210}, [12229]={15856,13851}, [12231]={15861,12212},
    [12232]={15863,12213}, [12233]={15865,12214}, [12239]={15906,12217}, [12240]={15910,12215},
    [12261]={15973,12260}, [12682]={16642,12405}, [12683]={16643,12406}, [12684]={16644,12408},
    [12685]={16645,12416}, [12687]={16646,12428}, [12688]={16647,12424}, [12689]={16648,12415},
    [12690]={16649,12425}, [12691]={16650,12624}, [12692]={16651,12645}, [12693]={16652,12409},
    [12694]={16653,12410}, [12695]={16654,12418}, [12696]={16667,12628}, [12697]={16656,12419},
    [12698]={16660,12625}, [12699]={16655,12631}, [12700]={16657,12426}, [12701]={16658,12427},
    [12702]={16659,12417}, [12703]={16661,12632}, [12704]={16662,12414}, [12705]={16663,12422},
    [12706]={16664,12610}, [12707]={16665,12611}, [12711]={16724,12633}, [12713]={16725,12420},
    [12714]={16726,12612}, [12715]={16730,12429}, [12716]={16728,12636}, [12717]={16729,12640},
    [12718]={16731,12613}, [12719]={16732,12614}, [12720]={16741,12639}, [12725]={16742,12620},
    [12726]={16744,12619}, [12727]={16745,12618}, [12728]={16746,12641}, [12819]={16969,12773},
    [12821]={16970,12774}, [12823]={16971,12775}, [12824]={16973,12776}, [12825]={16978,12777},
    [12827]={16983,12781}, [12828]={16984,12792}, [12830]={16985,12782}, [12833]={16988,12796},
    [12834]={16990,12790}, [12835]={16991,12798}, [12836]={16992,12797}, [12837]={16993,12794},
    [12838]={16994,12784}, [12839]={16995,12783}, [12958]={17187,12360}, [13287]={4096,4455},
    [13288]={4097,4456}, [13308]={3957,4386}, [13309]={3939,4372}, [13310]={3979,4407},
    [13311]={3969,4396}, [13476]={17552,13442}, [13477]={17553,13443}, [13478]={17554,13445},
    [13479]={17555,13447}, [13481]={17557,13453}, [13482]={17559,7078}, [13483]={17560,7076},
    [13484]={17561,7080}, [13485]={17562,7082}, [13486]={17563,7080}, [13487]={17564,12808},
    [13488]={17565,7076}, [13489]={17566,12803}, [13490]={17570,13455}, [13491]={17571,13452},
    [13492]={17572,13462}, [13493]={17573,13454}, [13494]={17574,13457}, [13495]={17575,13456},
    [13496]={17576,13458}, [13497]={17577,13461}, [13499]={17578,13459}, [13500]={17579,13460},
    [13501]={17580,13444}, [13517]={17632,13503}, [13518]={17634,13506}, [13519]={17635,13510},
    [13520]={17636,13511}, [13521]={17637,13512}, [13522]={17638,13513}, [13939]={18238,6887},
    [13940]={18239,13927}, [13941]={18241,13930}, [13942]={18240,13928}, [13943]={18242,13929},
    [13945]={18243,13931}, [13946]={18244,13932}, [13947]={18245,13933}, [13948]={18246,13934},
    [13949]={18247,13935}, [14466]={18403,13869}, [14467]={18404,13868}, [14468]={18405,14046},
    [14469]={18406,13858}, [14470]={18407,13857}, [14471]={18408,14042}, [14472]={18409,13860},
    [14473]={18410,14143}, [14474]={18411,13870}, [14476]={18412,14043}, [14477]={18413,14142},
    [14478]={18414,14100}, [14479]={18415,14101}, [14480]={18416,14141}, [14481]={18417,13863},
    [14482]={18418,14044}, [14483]={18419,14107}, [14484]={18420,14103}, [14485]={18421,14132},
    [14486]={18422,14134}, [14488]={18423,13864}, [14489]={18424,13871}, [14490]={18434,14045},
    [14491]={18438,13865}, [14492]={18437,14108}, [14493]={18436,14136}, [14494]={18439,14104},
    [14495]={18441,14144}, [14496]={18442,14111}, [14497]={18440,14137}, [14498]={18444,13866},
    [14499]={18445,14155}, [14500]={18446,14128}, [14501]={18447,14138}, [14504]={18449,13867},
    [14505]={18450,14130}, [14506]={18451,14106}, [14507]={18448,14139}, [14508]={18453,14112},
    [14509]={18452,14140}, [14510]={18455,14156}, [14511]={18454,14146}, [14512]={18456,14154},
    [14513]={18457,14152}, [14514]={18458,14153}, [14526]={18560,14342}, [14627]={3869,4332},
    [14630]={3857,4322}, [14634]={3454,3829}, [14635]={3778,4262}, [14639]={3952,4381},
    [15724]={19048,15077}, [15725]={19049,15083}, [15726]={19050,15045}, [15727]={19051,15076},
    [15728]={19052,15084}, [15729]={19053,15074}, [15730]={19054,15047}, [15731]={19055,15091},
    [15732]={19059,15054}, [15733]={19060,15046}, [15734]={19061,15061}, [15735]={19062,15067},
    [15737]={19063,15073}, [15738]={19064,15078}, [15739]={19065,15092}, [15740]={19066,15071},
    [15741]={19067,15057}, [15742]={19068,15064}, [15743]={19070,15082}, [15744]={19071,15086},
    [15745]={19072,15093}, [15746]={19073,15072}, [15747]={19074,15069}, [15748]={19075,15079},
    [15749]={19076,15053}, [15751]={19077,15048}, [15752]={19078,15060}, [15753]={19079,15056},
    [15755]={19081,15075}, [15756]={19082,15094}, [15757]={19083,15087}, [15758]={19084,15063},
    [15759]={19085,15050}, [15760]={19086,15066}, [15761]={19087,15070}, [15762]={19088,15080},
    [15763]={19089,15049}, [15764]={19090,15058}, [15765]={19091,15095}, [15768]={19092,15088},
    [15770]={19094,15051}, [15771]={19095,15059}, [15772]={19097,15062}, [15773]={19098,15085},
    [15774]={19100,15081}, [15775]={19101,15055}, [15776]={19102,15090}, [15777]={19103,15096},
    [15779]={19104,15068}, [15781]={19107,15052}, [16041]={19790,15993}, [16042]={19791,15994},
    [16043]={19792,15995}, [16044]={19793,15996}, [16045]={19794,15999}, [16046]={19814,16023},
    [16047]={19795,16000}, [16048]={19796,16004}, [16049]={19799,16005}, [16050]={19815,16006},
    [16051]={19800,15997}, [16052]={19819,16009}, [16053]={19825,16008}, [16054]={19830,16022},
    [16055]={19831,16040}, [16056]={19833,16007}, [16110]={15933,12218}, [16111]={15915,12216},
    [16112]={7929,6451}, [16113]={10840,8544}, [16214]={20008}, [16215]={20020},
    [16216]={20014}, [16217]={20017}, [16218]={20009}, [16219]={20012},
    [16220]={20024}, [16221]={20026}, [16222]={20016}, [16223]={20029},
    [16224]={20015}, [16242]={20028}, [16243]={20051,16207}, [16244]={20013},
    [16245]={20023}, [16246]={20010}, [16247]={20030}, [16248]={20033},
    [16249]={20036}, [16250]={20031}, [16251]={20011}, [16252]={20034},
    [16253]={20025}, [16254]={20032}, [16255]={20035}, [16767]={20626,16766},
    [17017]={20848,16980}, [17018]={20849,16979}, [17022]={20853,16982}, [17023]={20854,16983},
    [17025]={20855,16984}, [17049]={20872,16989}, [17051]={20874,17014}, [17052]={20876,17013},
    [17053]={20873,16988}, [17059]={20890,17015}, [17060]={20897,17016}, [17062]={20916,8364},
    [17200]={21143,17197}, [17201]={21144,17198}, [17706]={21913,17704}, [17709]={21923,17708},
    [17720]={21940,17716}, [17722]={21943,17721}, [17724]={21945,17723}, [17725]={21931},
    [18046]={22480,18045}, [18235]={22704,18232}, [18239]={22711,18238}, [18252]={22727,18251},
    [18257]={22732,18253}, [18259]={22749}, [18260]={22750}, [18264]={22757,18262},
    [18265]={22759,18263}, [18267]={22761,18254}, [18290]={22793,18283}, [18291]={22797,18168},
    [18292]={22795,18282}, [18414]={22866,18405}, [18415]={22867,18407}, [18416]={22868,18408},
    [18417]={22869,18409}, [18418]={22870,18413}, [18487]={22902,18486}, [18514]={22921,18504},
    [18515]={22922,18506}, [18516]={22923,18508}, [18517]={22926,18509}, [18518]={22927,18510},
    [18519]={22928,18511}, [18592]={21161,17193}, [18647]={23066,9318}, [18648]={23068,9313},
    [18649]={23067,9312}, [18650]={23069,18588}, [18651]={23071,18631}, [18652]={23077,18634},
    [18653]={23078,18587}, [18654]={23096,18645}, [18655]={23079,18637}, [18656]={23080,18594},
    [18657]={23081,18638}, [18658]={23082,18639}, [18661]={23129,18660}, [18731]={23190,18662},
    [18949]={23399,18948}, [19027]={23507,19026}, [19202]={23628,19043}, [19203]={23632,19051},
    [19204]={23629,19048}, [19205]={23633,19057}, [19206]={23636,19148}, [19207]={23637,19164},
    [19208]={23638,19166}, [19209]={23639,19167}, [19210]={23650,19170}, [19211]={23652,19168},
    [19212]={23653,19169}, [19215]={23662,19047}, [19216]={23664,19056}, [19217]={23665,19059},
    [19218]={23663,19050}, [19219]={23666,19156}, [19220]={23667,19165}, [19326]={23703,19044},
    [19327]={23704,19049}, [19328]={23705,19052}, [19329]={23706,19058}, [19330]={23707,19149},
    [19331]={23708,19157}, [19332]={23709,19162}, [19333]={23710,19163}, [19442]={23787,19440},
    [19444]={23799}, [19445]={23800}, [19446]={23801}, [19447]={23802},
    [19448]={23803}, [19449]={23804}, [19764]={24091,19682}, [19765]={24092,19683},
    [19766]={24093,19684}, [19769]={24121,19685}, [19770]={24122,19686}, [19771]={24123,19687},
    [19772]={24124,19688}, [19773]={24125,19689}, [19776]={24136,19690}, [19777]={24137,19691},
    [19778]={24138,19692}, [19779]={24139,19693}, [19780]={24140,19694}, [19781]={24141,19695},
    [20000]={24356,19999}, [20001]={24357,19998}, [20011]={24365,20007}, [20012]={24366,20002},
    [20013]={24367,20008}, [20014]={24368,20004}, [20040]={24399,20039}, [20075]={24418,20074},
    [20254]={19080,15065}, [20546]={24901,20538}, [20547]={24903,20537}, [20548]={24902,20539},
    [20553]={24912,20549}, [20554]={24914,20550}, [20555]={24913,20551}, [20576]={24940,20575},
    [20726]={25072}, [20727]={25073}, [20728]={25074}, [20729]={25078},
    [20730]={25079}, [20731]={25080}, [20732]={25081}, [20733]={25082},
    [20734]={25083}, [20735]={25084}, [20736]={25086}, [20752]={25125,20745},
    [20753]={25126,20746}, [20754]={25127,20747}, [20755]={25128,20750}, [20756]={25129,20749},
    [20757]={25130,20748}, [20758]={25124,20744}, [20761]={25146,7068}, [21025]={25659,21023},
    [21099]={25704,21072}, [21219]={25954,21217}, [21358]={26085,21340}, [21371]={26087,21342},
    [21547]={26277,21546}, [21548]={26279,21278}, [21722]={26403,21154}, [21723]={26407,21542},
    [21724]={26416,21558}, [21725]={26417,21559}, [21726]={26418,21557}, [21727]={26420,21589},
    [21728]={26421,21590}, [21729]={26422,21592}, [21730]={26423,21571}, [21731]={26424,21574},
    [21732]={26425,21576}, [21733]={26426,21714}, [21734]={26427,21716}, [21735]={26428,21718},
    [21737]={26443,21570}, [21738]={26442,21569}, [22219]={27586,22198}, [22220]={27589,22194},
    [22221]={27590,22191}, [22222]={27587,22196}, [22307]={27658,22246}, [22308]={27659,22248},
    [22309]={27660,22249}, [22310]={27724,22251}, [22312]={27725,22252}, [22388]={27829,22385},
    [22389]={27832,22383}, [22390]={27830,22384}, [22392]={27837}, [22683]={28210,22660},
    [22703]={28242,22669}, [22704]={28243,22670}, [22705]={28244,22671}, [22729]={28327,22728},
    [22772]={28482,22758}, [22773]={28481,22757}, [22774]={28480,22756}, [34261]={44950,34087},
    [34262]={44953,34086}, [34319]={44958,34085}, [210178]={424641,210147}, [210709]={426607,210708},
    [210779]={427061,210773}, [211247]={428424,210781}, [212230]={431362,211427}, [215129]={435481},
    [215138]={435903}, [215141]={439156,217308}, [215149]={435610,215111}, [215152]={435904,215166},
    [215153]={435958,213390}, [215155]={435908,215161}, [215156]={435960,215115}, [215163]={435971,215162},
    [215367]={435819,213369}, [215368]={435827,213379}, [215369]={435841,215366}, [215370]={435848,215365},
    [215383]={435906,215167}, [215384]={435910,213376}, [215422]={435949,215114}, [215423]={435951,215381},
    [215424]={435953,215382}, [215429]={435956,213383}, [215431]={435964,215127}, [215432]={435966,215168},
    [215433]={435969,213372}, [217244]={439085,217245}, [217249]={439091,217248}, [217251]={439093,217250},
    [217254]={439097,217253}, [217258]={439102,217257}, [217260]={439105,217259}, [217262]={439108,217261},
    [217264]={439110,217263}, [217266]={439112,217265}, [217271]={439118,217270}, [217274]={439120,217273},
    [217276]={439122,217275}, [217278]={439124,217277}, [217280]={439126,217279}, [217282]={439128,217281},
    [217284]={439130,217283}, [217286]={439132,217285}, [217399]={439960,217398}, [221336]={12717,10542},
    [223163]={448624,220792}, [227727]={460460,227684}, [227898]={461673,227875}, [227899]={461645,227873},
    [227900]={461649,227877}, [227901]={461667,227871}, [227902]={461655,227851}, [227903]={461657,227852},
    [227904]={461659,227853}, [227905]={461647,227886}, [227906]={461661,227868}, [227907]={461663,227866},
    [227908]={461665,227867}, [227909]={461651,227865}, [227910]={461653,227869}, [228114]={461675,227845},
    [228117]={461669,228125}, [228119]={461722,227848}, [228120]={461724,227847}, [228121]={461727,227844},
    [228250]={461671,227885}, [228251]={461677,227878}, [228276]={461690,227854}, [228301]={461706,227883},
    [228303]={461708,227861}, [228309]={461720,227879}, [228310]={461730,227887}, [228311]={461733,227880},
    [228312]={461735,227876}, [228313]={461737,227870}, [228314]={461739,227872}, [228315]={461743,227850},
    [228316]={461747,227860}, [228317]={461750,227863}, [228318]={461752,227864}, [228319]={461754,227882},
    [228477]={462282,228476}, [228979]={463866,228978}, [228981]={463869,228980}, [228982]={463871},
    [228993]={463972,228994}, [232434]={470349,232433}, [232437]={470359,232436}, [232443]={470370,232438},
    [232610]={471400,232611}, [236754]={1244421,246948}, [236872]={1221012,236871}, [238298]={1224607,238264},
    [238299]={1224608,238265}, [238300]={1224609,238266}, [238301]={1224610,238267}, [238302]={1224611,238268},
    [238303]={1224612,238269}, [238304]={1224613,238270}, [238305]={1224614,238271}, [238306]={1224615,238272},
    [238307]={1224616,238273}, [238308]={1224617,238274}, [238309]={1224618,238275}, [238310]={1224619,238276},
    [238311]={1224620,238277}, [238312]={1224621,238278}, [238313]={1224622,238279}, [238314]={1224623,238280},
    [238315]={1224624,238281}, [238316]={1224625,238282}, [238317]={1224626,238283}, [238318]={1224627,238284},
    [238319]={1224628,238285}, [238320]={1224629,238286}, [238321]={1224630,238287}, [238322]={1224631,238288},
    [238323]={1224632,238289}, [238324]={1224633,238290}, [238325]={1224635,238291}, [238326]={1224636,238292},
    [238327]={1224637,238293}, [238328]={1224638,238294}, [238329]={1224639,238295}, [238645]={1225758,238637},
    [238646]={1225759,238638}, [238647]={1225760,238639}, [238649]={1225762,238641}, [238650]={1225763,238642},
    [238789]={1226213,238781}, [238927]={1226689,238925}, [238928]={1226690,238926}, [239149]={1227723,239147},
    [239150]={1227724,239148}, [239222]={1228088,237023}, [241191]={1231128}, [241195]={1231139},
    [241201]={1231164}, [241651]={1231583,241650}, [242361]={1232172}, [249474]={1248458},
    [249475]={1248459}, [249476]={1248752,249396}, [249477]={1248754,249397}, [249478]={1248755,249398},
    [249479]={1248757}, [249480]={1248760}, [249481]={1248805}, [249482]={1248703,249392},
    [249483]={1248739,249393}, [249484]={1248745,249394}, [249485]={1248748,249395}, [249486]={1248460},
    [249487]={1248461,249144}, [249488]={1248497}, [249489]={1248498}, [249493]={1248974,249441},
    [249494]={1249006,249442}, [249495]={1249015,249443}, [249496]={1249019}, [249502]={1249057},
    [249503]={1249058}, [249504]={1249059}, [249505]={1249060}, [249506]={1249061,249453},
    [249507]={1249064,249454}, [249508]={1249069,249455}, [249509]={1249070,249456}, [249510]={1249071},
    [249511]={1248510}, [249512]={1248509,249234}, [249513]={1248511}, [249514]={1248500},
    [249515]={1248505,249232}, [249516]={1248528}, [249519]={1249107,249469}, [249520]={1249112,249470},
    [249521]={1249114,249473}, [249522]={1248515,249237}, [249523]={1248668}, [249524]={1248599},
    [249525]={1248607}, [249526]={1248636}, [249529]={1249128,220606}, [249530]={1249152,228175},
    [249532]={1249154,228176}, [249534]={1213626}, [249535]={1248645}, [249536]={1213622},
    [249537]={1248650,249385}, [249538]={1248661}, [249539]={1248665}, [249879]={1249957,249865},
    [249880]={1249958,249866}, [249881]={1249959,249867}, [249882]={1249960,249868}, [249883]={1249961,249869},
    [249884]={1249962,249870}, [249885]={1249963,249871}, [249886]={1249964,249872}, [249887]={1249965,249873},
    [249888]={1249966,249874}, [249889]={1249967,249875}, [249890]={1249968,249876}, [250173]={1250142,250065},
    [250174]={1250143,250066}, [250175]={1250144,250067}, [250176]={1250145,250068}, [250177]={1250146,250069},
    [250178]={1250147,250070}, [250179]={1250148,250071}, [250180]={1250149,250072}, [250181]={1250150,250073},
    [250182]={1250151,250074}, [250183]={1250152,250075}, [250184]={1250153,250076}, [250185]={1250154,250077},
    [250186]={1250155,250078}, [250187]={1250156,250079}, [250188]={1250157,250080}, [250189]={1250158,250081},
    [250363]={1250776,250327}, [250364]={1250777,250328}, [250365]={1250778,250329}, [250366]={1250779,250330},
    [250367]={1250780,250331}, [250368]={1250781,250332}, [250369]={1250782,250333}, [250370]={1250783,250334},
    [250371]={1250784,250335}, [250372]={1250785,250336}, [250373]={1250786,250337}, [250374]={1250787,250338},
    [250375]={1250788,250339}, [250376]={1250789,250340}, [250377]={1250790,250341}, [250378]={1250791,250342},
    [250379]={1250792,250343}, [250380]={1250793,250344}, [250381]={1250794,250345}, [250382]={1250795,250346},
    [250383]={1250796,250347}, [250384]={1250797,250348}, [250385]={1250798,250349}, [250386]={1250799,250350},
    [250387]={1250800,250351}, [250388]={1250801,250353}, [250389]={1250802,250354}, [250976]={1251729,250932},
    [250977]={1251730,250933}, [250978]={1251731,250934}, [250979]={1251732,250935}, [250980]={1251733,250936},
    [250981]={1251734,250937}, [250982]={1251735,250938}, [250983]={1251736,250939}, [250984]={1251737,250940},
    [250985]={1251738,250941}, [250986]={1251739,250942}, [250987]={1251740,250943}, [250988]={1251741,250944},
    [250989]={1251742,250945}, [250990]={1251743,250946}, [250991]={1251744,250947}, [250992]={1251745,250948},
    [250993]={1251747,250949}, [250994]={1251748,250950}, [250995]={1251749,250951}, [250997]={1251751,250953},
    [250998]={1251752,250954}, [250999]={1251753,250955}, [251332]={1252229,250620}, [251333]={1252230,250621},
    [251334]={1252231,250482}, [251335]={1252232,250483}, [251336]={1252233,250484}, [251337]={1252234,250485},
    [251338]={1252235,250486}, [251339]={1252236,250487}, [251340]={1252237,250488}, [251341]={1252238,250489},
    [251342]={1252239,250490}, [251343]={1252240,250491}, [251344]={1252241,250492}, [251345]={1252242,250493},
    [251346]={1252243,250494}, [251347]={1252244,250495}, [251348]={1252245,250496}, [251349]={1252246,250497},
    [251350]={1252247,250498}, [251351]={1252248,250499}, [251352]={1252249,250500}, [251353]={1252250,250501},
    [251354]={1252251,250502}, [251355]={1252252,250503}, [251356]={1252253,250504}, [251357]={1252254,250505},
    [251358]={1252255,250506}, [251359]={1252256,250507}, [251360]={1252257,250508}, [251361]={1252258,250509},
    [251362]={1252259,250510}, [251363]={1252260,250511}, [251364]={1252261,250512}, [251365]={1252262,250513},
    [251366]={1252263,250514}, [251367]={1252264,250515}, [251368]={1252265,250516}, [251369]={1252266,250517},
    [251370]={1252267,250518}, [251371]={1252268,250519}, [251372]={1252269,250520}, [251373]={1252270,250521},
    [251374]={1252271,250522}, [251375]={1252272,250523}, [251376]={1252273,250524}, [251377]={1252274,250525},
    [251378]={1252275,250526}, [251379]={1252276,250527}, [251380]={1252277,250528}, [251381]={1252278,250529},
    [251382]={1252279,250530}, [251383]={1252280,250531}, [251384]={1252281,250532}, [251385]={1252282,250533},
    [251386]={1252283,250534}, [251387]={1252284,250535}, [251388]={1252285,250536}, [251389]={1252286,250537},
    [251390]={1252287,250538}, [251391]={1252288,250539}, [251392]={1252289,250540}, [251393]={1252290,250541},
    [251394]={1252291,250542}, [251395]={1252292,250543}, [251396]={1252293,250544}, [251397]={1252294,250545},
    [251398]={1252295,250546}, [251399]={1252296,250547}, [251400]={1252297,250548}, [251401]={1252298,250549},
    [251402]={1252299,250550}, [251403]={1252300,250551}, [251404]={1252301,250552}, [251405]={1252302,250553},
    [251406]={1252303,250554}, [251407]={1252304,250555}, [251408]={1252305,250556}, [251409]={1252306,250557},
    [251410]={1252307,250558}, [251411]={1252308,250559}, [251412]={1252309,250560}, [251413]={1252310,250561},
    [251414]={1252311,250562}, [251415]={1252312,250563}, [251416]={1252313,250564}, [251417]={1252314,250565},
    [251418]={1252315,250566}, [251419]={1252316,250567}, [251420]={1252317,250568}, [251421]={1252318,250569},
    [251422]={1252319,250570}, [251423]={1252320,250571}, [251424]={1252321,250572}, [251425]={1252322,250573},
    [251426]={1252323,250574}, [251427]={1252324,250575}, [251428]={1252325,250576}, [251429]={1252326,250577},
    [251430]={1252327,250578}, [251431]={1252328,250579}, [251432]={1252329,250580}, [251433]={1252330,250581},
    [251434]={1252331,250582}, [251435]={1252332,250583}, [251436]={1252333,250584}, [251437]={1252334,250585},
    [251438]={1252335,250586}, [251439]={1252336,250587}, [251440]={1252337,250588}, [251441]={1252338,250589},
    [251442]={1252339,250590}, [251443]={1252340,250591}, [251444]={1252341,250592}, [251445]={1252342,250593},
    [251446]={1252343,250594}, [251447]={1252344,250595}, [251448]={1252345,250596}, [251449]={1252346,250597},
    [251450]={1252347,250598}, [251451]={1252348,250599}, [251452]={1252349,250600}, [251453]={1252350,250601},
    [251454]={1252351,250602}, [251455]={1252352,250603}, [251456]={1252353,250604}, [251457]={1252354,250605},
    [251458]={1252355,250606}, [251459]={1252356,250607}, [251460]={1252357,250608}, [251461]={1252358,250609},
    [251462]={1252359,250610}, [251463]={1252360,250611}, [251464]={1252361,250612}, [251465]={1252362,250613},
    [251466]={1252363,250614}, [251467]={1252364,250615}, [251468]={1252365,250616}, [251469]={1252366,250617},
    [251470]={1252367,250618}, [251471]={1252368,250619}, [251526]={1252566,251525}, [252761]={1255146,252424},
    [252762]={1255145,252425}, [252763]={1255144,252426}, [252764]={1255143,252427}, [252765]={1255142,252428},
    [252766]={1255141,252429}, [252767]={1255140,252430}, [252768]={1255139,252431}, [252769]={1255138,252432},
    [252770]={1255137,252433}, [252771]={1255136,252490}, [252772]={1255135,252491}, [252773]={1255134,252434},
    [252774]={1255133,252435}, [252775]={1255132,252492}, [252776]={1255131,252493}, [252777]={1255130,252494},
    [252778]={1255129,252495}, [252779]={1255128,252496}, [252780]={1255127,252497}, [252781]={1255126,252498},
    [252782]={1255125,252499}, [252783]={1255124,252436}, [252784]={1255123,252437}, [252786]={1255121,252439},
    [252787]={1255120,252440}, [252788]={1255119,252441}, [252789]={1255118,252442}, [252790]={1255117,252443},
    [252791]={1255116,252444}, [252792]={1255115,252500}, [252793]={1255114,252501}, [252794]={1255113,252445},
    [252795]={1255112,252446}, [252796]={1255111,252502}, [252797]={1255110,252503}, [252798]={1255109,252504},
    [252799]={1255108,252505}, [252800]={1255107,252447}, [252801]={1255106,252448}, [252802]={1255105,252506},
    [252803]={1255104,252507}, [252804]={1255103,252449}, [252805]={1255102,252508}, [252806]={1255101,252509},
    [252807]={1255100,252450}, [252808]={1255099,252451}, [252809]={1255098,252510}, [252810]={1255097,252511},
    [252811]={1255096,252452}, [252812]={1255095,252453}, [252814]={1255093,252512}, [252815]={1255092,252513},
    [252816]={1255091,252455}, [252817]={1255090,252456}, [252818]={1255089,252514}, [252819]={1255088,252515},
    [252820]={1255087,252516}, [252821]={1255086,252517}, [252822]={1255085,252457}, [252823]={1255084,252458},
    [252824]={1255083,252518}, [252825]={1255082,252519}, [252826]={1255081,252459}, [252827]={1255080,252520},
    [252828]={1255079,252521}, [252829]={1255078,252460}, [252830]={1255077,252461}, [252831]={1255076,252522},
    [252832]={1255075,252523}, [252833]={1255074,252462}, [252834]={1255073,252463}, [252836]={1255071,252524},
    [252837]={1255070,252525}, [252838]={1255069,252526}, [252839]={1255068,252527}, [252840]={1255067,252528},
    [252841]={1255066,252529}, [252842]={1255065,252530}, [252843]={1255064,252465}, [252844]={1255063,252531},
    [252845]={1255062,252466}, [252846]={1255061,252532}, [252847]={1255060,252533}, [252848]={1255059,252534},
    [252849]={1255058,252535}, [252850]={1255057,252536}, [252851]={1255056,252537}, [252852]={1255055,252538},
    [252853]={1255054,252539}, [252854]={1255053,252540}, [252855]={1255052,252541}, [252856]={1255051,252542},
    [252857]={1255050,252543}, [252858]={1255049,252544}, [252859]={1255048,252467}, [252860]={1255047,252468},
    [252861]={1255046,252469}, [252862]={1255045,252470}, [252863]={1255044,252471}, [252864]={1255043,252472},
    [252865]={1255042,252545}, [252866]={1255041,252546}, [252867]={1255040,252547}, [252868]={1255039,252548},
    [252869]={1255038,252549}, [252870]={1255037,252550}, [252871]={1255036,252551}, [252872]={1255035,252473},
    [252873]={1255034,252474}, [252874]={1255033,252475}, [252875]={1255032,252476}, [252876]={1255031,252477},
    [252877]={1255030,252552}, [252878]={1255029,252478}, [252879]={1255028,252479}, [252880]={1255027,252553},
    [252881]={1255026,252554}, [252882]={1255025,252555}, [252883]={1255024,252480}, [252884]={1255023,252556},
    [252885]={1255022,252557}, [252886]={1255021,252481}, [252887]={1255020,252558}, [252888]={1255019,252559},
    [252889]={1255018,252560}, [252890]={1255017,252482}, [252891]={1255016,252561}, [252892]={1255015,252483},
    [252893]={1255014,252484}, [252894]={1255013,252485}, [252895]={1255012,252486}, [252896]={1255011,252562},
    [252897]={1255010,252563}, [252898]={1255009,252564}, [252899]={1255008,252565}, [252900]={1255007,252566},
    [252901]={1255006,252567}, [252902]={1255005,252568}, [252903]={1255004,252569}, [252904]={1255003,252570},
    [252905]={1255002,252571}, [252906]={1255001,252572}, [252907]={1255000,252573}, [252908]={1254999,252574},
    [252909]={1254998,252575}, [252910]={1254997,252576}, [252911]={1254996,252577}, [252912]={1254995,252578},
    [252913]={1254994,252579}, [252914]={1254993,252580}, [252915]={1254992,252581}, [252916]={1254991,252582},
    [252917]={1254990,252583}, [252918]={1254989,252584}, [252919]={1254988,252585}, [252920]={1254987,252586},
    [252921]={1254986,252587}, [252922]={1254985,252588}, [252923]={1254984,252589}, [252924]={1254983,252590},
    [252925]={1254982,252591}, [252926]={1254981,252592}, [252927]={1254980,252593}, [252928]={1254979,252594},
    [252929]={1254978,252595}, [252930]={1254977,252596}, [252931]={1254976,252597}, [252932]={1254975,252598},
    [252933]={1254974,252599}, [252934]={1254973,252600}, [252935]={1254972,252601}, [252936]={1254971,252602},
    [252937]={1254970,252603}, [252938]={1254969,252604}, [252939]={1254968,252605}, [252940]={1254967,252606},
    [252941]={1254966,252487}, [252942]={1254965,252488}, [253665]={1257013,253664}, [253668]={1257017,253667},
    [253886]={1257368,253885}, [253888]={1257369,253887}, [253890]={1257370,253889}, [253892]={1257371,253891},
    [253894]={1257372,253893}, [253896]={1257373,253895}, [253898]={1257374,253897}, [253900]={1257375,253899},
    [253902]={1257376,253901}, [253904]={1257377,253903}, [253906]={1257378,253905}, [253908]={1257379,253907},
    [253910]={1257380,253909}, [253912]={1257381,253911}, [253914]={1257382,253913}, [253916]={1257383,253915},
    [253918]={1257384,253917}, [253920]={1257385,253919}, [253922]={1257386,253921}, [253924]={1257387,253923},
    [253926]={1257388,253925}, [253928]={1257389,253927}, [253930]={1257390,253929}, [253932]={1257391,253931},
    [253934]={1257392,253933}, [253936]={1257393,253935}, [253938]={1257394,253937}, [253940]={1257395,253939},
    [253942]={1257396,253941}, [253944]={1257397,253943}, [253946]={1257398,253945}, [253948]={1257399,253947},
    [253950]={1257400,253949}, [253952]={1257401,253951}, [253954]={1257402,253953}, [253956]={1257403,253955},
    [253958]={1257404,253957}, [253960]={1257405,253959}, [253962]={1257406,253961}, [253964]={1257407,253963},
    [253966]={1257408,253965}, [253968]={1257409,253967}, [253970]={1257410,253969}, [253972]={1257411,253971},
    [253974]={1257412,253973}, [253976]={1257413,253975}, [253978]={1257414,253977}, [253980]={1257415,253979},
    [253982]={1257416,253981}, [253984]={1257417,253983}, [253986]={1257418,253985}, [253988]={1257419,253987},
    [253990]={1257420,253989}, [253992]={1257421,253991}, [253994]={1257422,253993}, [253996]={1257423,253995},
    [253998]={1257424,253997}, [254000]={1257425,253999}, [254002]={1257426,254001}, [254004]={1257427,254003},
    [254006]={1257428,254005}, [254008]={1257429,254007}, [254010]={1257430,254009}, [254012]={1257431,254011},
    [254014]={1257432,254013}, [254016]={1257433,254015}, [254018]={1257434,254017}, [254020]={1257435,254019},
    [254022]={1257436,254021}, [254024]={1257437,254023}, [254026]={1257438,254025}, [254028]={1257439,254027},
    [254030]={1257440,254029}, [254032]={1257441,254031}, [254034]={1257442,254033}, [254036]={1257443,254035},
    [254038]={1257444,254037}, [254040]={1257445,254039}, [254042]={1257446,254041}, [254044]={1257447,254043},
    [254046]={1257448,254045}, [254048]={1257449,254047}, [254050]={1257450,254049}, [254052]={1257451,254051},
    [254054]={1257452,254053}, [254056]={1257453,254055}, [254058]={1257454,254057}, [254060]={1257455,254059},
    [254062]={1257456,254061}, [254064]={1257457,254063}, [254066]={1257458,254065}, [254068]={1257459,254067},
    [254070]={1257460,254069}, [254072]={1257461,254071}, [254074]={1257462,254073}, [254076]={1257463,254075},
    [254078]={1257464,254077}, [254080]={1257465,254079}, [254082]={1257466,254081}, [254084]={1257467,254083},
    [254086]={1257468,254085}, [254088]={1257469,254087}, [254090]={1257470,254089}, [254092]={1257471,254091},
    [254094]={1257472,254093}, [254096]={1257473,254095}, [254098]={1257474,254097}, [254100]={1257475,254099},
    [254102]={1257476,254101}, [254104]={1257477,254103}, [254106]={1257478,254105}, [254108]={1257479,254107},
    [254110]={1257480,254109}, [254112]={1257481,254111}, [254114]={1257482,254113}, [254116]={1257483,254115},
    [254118]={1257484,254117}, [254120]={1257485,254119}, [254122]={1257486,254121}, [254124]={1257487,254123},
    [254126]={1257488,254125}, [254128]={1257489,254127}, [254130]={1257490,254129}, [254132]={1257491,254131},
    [254134]={1257492,254133}, [254136]={1257493,254135}, [254138]={1257494,254137}, [254140]={1257495,254139},
    [254681]={12062,10010}, [254682]={12063,10011}, [254683]={12068,10020}, [254684]={12083,10032},
    [254685]={12087,10038}, [254686]={12090,10039}, [255723]={1244434,1710}, [255724]={1259343,255717},
    [255725]={1244435,3928}, [255726]={1259348,255721}, [255727]={1259344,255718}, [255728]={1259341,255715},
    [255729]={1244436,13446}, [255730]={1259349,255722}, [255731]={1259345,255719}, [263511]={1270633,263509},
    [263513]={1270635,263512}, [264201]={1266893,260784}, [264202]={1266905,260792}, [264203]={1266906,260793},
    [264204]={1266907,260794}, [264205]={1266908,260795}, [264206]={1266909,260796}, [264207]={1266910,260797},
    [264208]={1266911,260798}, [264209]={1266912,260799}, [264210]={1266913,260800}, [264211]={1266914,260801},
    [264212]={1266915,260802}, [264213]={1266916,260803}, [264214]={1266917,260804}, [264215]={1266918,260805},
    [264216]={1266919,260806}, [264217]={1266920,260807}, [264218]={1266921,260808}, [264219]={1266922,260809},
    [264220]={1266923,260810}, [264221]={1266924,260811}, [264222]={1266925,260812}, [264223]={1266926,260813},
    [264224]={1266927,260814}, [264225]={1266928,260815}, [264226]={1266929,260816}, [264227]={1266930,260817},
    [264228]={1266931,260818}, [264229]={1266932,260819}, [264230]={1266933,260820}, [264231]={1266934,260821},
    [264232]={1266935,260822}, [264233]={1266936,260823}, [264234]={1266937,260824}, [264235]={1266938,260825},
    [264236]={1266939,260826}, [264237]={1266940,260827}, [264238]={1266941,260828}, [264239]={1266942,260829},
    [264240]={1266943,260830}, [269901]={1286792,269900}, [269903]={1286796,269902}, [273085]={1263005,279970},
    [273086]={1263041,279988}, [273087]={1283400,279961}, [273092]={1263034,279949}, [273096]={1263031,279941},
    [273097]={1262975,279948}, [273098]={1262985,279969}, [273099]={1263032,279943}, [273101]={1291341,279974},
    [273102]={1262978,279957}, [273103]={1263056,279985}, [273105]={1262996,279940}, [273106]={1262980,279964},
    [273109]={1262982,279938}, [273112]={1263078,279990}, [273113]={1263073,279955}, [273115]={1263067,279982},
    [273116]={1263082,279987}, [273117]={1263083,279989}, [273118]={1263001,279951}, [273119]={1262998,279966},
    [273120]={1263070,279947}, [273121]={1263079,279945}, [273122]={1263071,279952}, [273124]={1263080,279959},
    [273141]={1262990,279965}, [273952]={1292920,273884}, [273953]={1292921,273885}, [273954]={1292923,273886},
    [273955]={1292924,273887}, [273956]={1292925,273888}, [273957]={1292926,273889}, [273958]={1292927,273890},
    [273959]={1292928,273891}, [273960]={1292929,273892}, [273961]={1292930,273893}, [273962]={1292931,273894},
    [273963]={1292932,273895}, [273964]={1292933,273896}, [273965]={1292934,273897}, [273966]={1292935,273898},
    [273967]={1292936,273899}, [273968]={1292937,273900}, [273969]={1292938,273901}, [273970]={1292939,273902},
    [273971]={1292940,273903}, [273972]={1292941,273904}, [273973]={1292942,273905}, [273974]={1292943,273906},
    [273975]={1292944,273907}, [273976]={1292945,273908}, [273977]={1292946,273909}, [273978]={1292947,273910},
    [273979]={1292948,273911}, [273980]={1292949,273912}, [273981]={1292950,273913}, [273982]={1292951,273914},
    [273983]={1292952,273915}, [273984]={1292953,273916}, [273985]={1292954,273917}, [273986]={1292955,273918},
    [273987]={1292956,273919}, [273988]={1292957,273920}, [273989]={1292958,273921}, [273990]={1292959,273922},
    [273991]={1292960,273923}, [273992]={1292961,273924}, [273993]={1292962,273925}, [273994]={1292963,273926},
    [273995]={1292964,273927}, [273996]={1292965,273928}, [273997]={1292966,273929}, [273998]={1292967,273930},
    [273999]={1292968,273931}, [274000]={1292969,273932}, [274001]={1292970,273933}, [274002]={1292971,273934},
    [274003]={1292972,273935}, [274004]={1292973,273936}, [274005]={1292974,273937}, [274006]={1292975,273938},
    [274007]={1292976,273939}, [274008]={1292977,273940}, [274009]={1292978,273941}, [274010]={1292979,273942},
    [274011]={1292980,273943}, [274012]={1292981,273944}, [274013]={1292982,273945}, [274014]={1292983,273946},
    [274015]={1292984,273947}, [274016]={1292985,273948}, [274017]={1292986,273949}, [274018]={1292987,273950},
    [274019]={1292988,273951}, [274277]={1293559,274273}, [274278]={1293560,274274}, [274279]={1293561,274275},
    [274280]={1293562,274276}, [274389]={1293849,274387}, [274390]={1293850,274388}, [274391]={1219577},
    [274392]={1219578}, [274393]={1219579}, [274394]={1219580}, [274395]={1219581},
    [274398]={1248640}, [274399]={1219587}, [274400]={1220623}, [274401]={1220624},
    [274415]={1294014,267341}, [274424]={1294054}, [274972]={1295805,274971}, [274977]={1295834,274976},
    [275580]={1297120,275604}, [275581]={1297121,275605}, [275582]={1297122,275606}, [275583]={1297123,275607},
    [275584]={1297124,275608}, [275585]={1297125,275609}, [275586]={1297126,275610}, [275587]={1297127,275611},
    [275588]={1297128,275612}, [275589]={1297129,275613}, [275590]={1297130,275614}, [275591]={1297131,275615},
    [275592]={1297132,275616}, [275593]={1297133,275617}, [275594]={1297134,275618}, [275595]={1297135,275619},
    [275596]={1297136,275620}, [275597]={1297137,275621}, [275598]={1297138,275622}, [275599]={1297139,275623},
    [275600]={1297140,275624}, [275601]={1297141,275625}, [275602]={1297142,275626}, [275603]={1297143,275627},
    [276542]={1299914,276538}, [276543]={1299915,276539}, [276544]={1299916,276540}, [276545]={1299917,276541},
    [276928]={1301421,276992}, [276929]={1301422,276993}, [276930]={1301423,276994}, [276931]={1301424,276995},
    [276932]={1301425,276996}, [276933]={1301426,276997}, [276934]={1301427,276998}, [276935]={1301428,276999},
    [276936]={1301429,277000}, [276937]={1301430,277001}, [276938]={1301431,277002}, [276939]={1301432,277003},
    [276940]={1301433,277004}, [276941]={1301434,277005}, [276942]={1301435,277006}, [276943]={1301436,277007},
    [276944]={1301437,277008}, [276945]={1301438,277009}, [276946]={1301439,277010}, [276947]={1301440,277011},
    [276948]={1301441,277012}, [276949]={1301442,277013}, [276950]={1301443,277014}, [276951]={1301444,277015},
    [276952]={1301445,277016}, [276953]={1301446,277017}, [276954]={1301447,277018}, [276955]={1301448,277019},
    [276956]={1301449,277020}, [276957]={1301450,277021}, [276958]={1301451,277022}, [276959]={1301452,277023},
    [276960]={1301453,277024}, [276961]={1301454,277025}, [276962]={1301455,277026}, [276963]={1301456,277027},
    [276964]={1301457,277028}, [276965]={1301458,277029}, [276966]={1301459,277030}, [276967]={1301460,277031},
    [276968]={1301461,277032}, [276969]={1301462,277033}, [276970]={1301463,277034}, [276971]={1301464,277035},
    [276972]={1301465,277036}, [276973]={1301466,277037}, [276974]={1301468,277038}, [276975]={1301469,277039},
    [276976]={1301526,277040}, [276977]={1301527,277041}, [276978]={1301528,277042}, [276979]={1301529,277043},
    [276980]={1301530,277044}, [276981]={1301531,277045}, [276982]={1301532,277046}, [276983]={1301533,277047},
    [276984]={1301534,277048}, [276985]={1301535,277049}, [276986]={1301536,277050}, [276987]={1301537,277051},
    [276988]={1301538,277052}, [276989]={1301539,277053}, [276990]={1301540,277054}, [276991]={1301541,277055},
    [277470]={1302161,277132}, [277673]={1302598,277672}, [277716]={1302604,277715}, [279295]={1306520,279246},
    [279296]={1306521,279247}, [279297]={1306522,279248}, [279298]={1306523,279249}, [279299]={1306524,279250},
    [279300]={1306525,279251}, [279301]={1306526,279252}, [279302]={1306527,279253}, [279303]={1306528,279254},
    [279304]={1306529,279255}, [279305]={1306530,279256}, [279306]={1306531,279257}, [279307]={1306532,279258},
    [279308]={1306533,279259}, [279309]={1306534,279260}, [279310]={1306535,279261}, [279311]={1306536,279262},
    [279312]={1306537,279263}, [279313]={1306538,279264}, [279314]={1306539,279265}, [279315]={1306540,279266},
    [279316]={1306541,279267}, [279317]={1306542,279268}, [279318]={1306543,279269}, [279319]={1306544,279270},
    [279320]={1306545,279271}, [279321]={1306546,279272}, [279322]={1306547,279273}, [280321]={1308178,280306},
    [280322]={1308179,280307}, [280323]={1308180,280308}, [280324]={1308182,280309}, [280325]={1308183,280310},
    [280326]={1308184,280311}, [280327]={1308185,280312}, [280328]={1308186,280313}, [284870]={1317270,284869},
    [284871]={1317279,251290}, [285285]={1317958,285275}, [285286]={1317959,285276}, [285287]={1317960,285277},
    [285288]={1317961,285278}, [285289]={1317962,285279}, [285290]={1317963,285280}, [285291]={1317964,285281},
    [286076]={1319154,21560}, [286077]={1319155,21561}, [286078]={1319156,21562}, [286079]={1319157,21591},
    [286080]={1319158,21593}, [286081]={1319159,21595}, [286082]={1319160,21575}, [286083]={1319161,21577},
    [286084]={1319162,21578}, [286085]={1319163,21717}, [286086]={1319164,21719}, [286087]={1319165,21720},
    [286153]={1319313,286152}, [289560]={1328948},
}
-- END generated recipe index

for _, recipe in pairs(ns.recipeIndex) do
    if recipe[2] then knownSpellOutputs[recipe[1]] = recipe[2] end
end
