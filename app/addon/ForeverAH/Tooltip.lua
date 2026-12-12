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
    GetLootItem = true, GetLootRollItem = true, GetGuildBankItem = true,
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

local function resolveItem(tooltip, data)
    if not readableType(data, "table") then return nil end
    local getter, args, allowed = tooltipContext(tooltip)
    if not allowed then return nil end

    if getter == "GetAction" then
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
                if found and found ~= line.tooltipID then return nil, "Item data unavailable" end
                found = line.tooltipID
            end
        end
    end
    return found
end

local function spellTooltipItem(tooltip, data)
    if not readableType(data, "table") then return nil end
    local getter, args, allowed = tooltipContext(tooltip)
    if not allowed then return nil end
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
            if id then return id, output.hyperlink end
            if positiveInteger(output.itemID) then return output.itemID, output.itemID end
        end
        local id = nestedItem(data)
        if id then return id, id end
        return nil, nil, "Output item unavailable"
    end
    local id, problem = nestedItem(data)
    if id then return id, id end
    return nil, nil, problem -- Ordinary combat spells have no auction price row.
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

local function appendAuctionPrice(tooltip, itemID, item, unavailable, includeVendor)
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
    if includeVendor and positiveInteger(itemID) and not auctionatorLoaded() then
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
    local price = dataSet and dataSet.prices[itemID]
    local text = moneyText(price)
    if text and readableType(dataSet.variants, "table")
        and canRead(dataSet.variants[itemID]) and dataSet.variants[itemID] == true then
        text = "from " .. text
    end
    addPriceLine(tooltip, "Auction API", text or "No auction data")

    local age = sourceAge(dataSet)
    if not dataSet or not epoch(dataSet.sourceEpoch) then
        tooltip:AddDoubleLine("API data", "Source time unavailable; /fah", 0.6, 0.6, 0.6, 0.6, 0.6, 0.6)
    elseif age and age > STALE_SECONDS then
        tooltip:AddDoubleLine("API snapshot", ageText(age) .. " old", 0.6, 0.6, 0.6, 0.6, 0.6, 0.6)
    end
end

local function onItemTooltip(tooltip, data)
    if not usableTooltip(tooltip) then return end
    local itemID, item = resolveItem(tooltip, data)
    local unavailable
    if not itemID and readableType(data, "table") then
        local getter, args, allowed = tooltipContext(tooltip)
        if allowed and readableType(args, "table") and positiveInteger(args[1]) then
            if getter == "GetRecipeResultItem" then unavailable = "Output item unavailable"
            elseif getter == "GetRecipeReagentItem" and positiveInteger(args[2]) then unavailable = "Item data unavailable" end
        end
    end
    appendAuctionPrice(tooltip, itemID, item, unavailable, true)
end

local function onSpellTooltip(tooltip, data)
    if not usableTooltip(tooltip) then return end
    local itemID, item, unavailable = spellTooltipItem(tooltip, data)
    appendAuctionPrice(tooltip, itemID, item, unavailable, false)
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
        local allocationsOK, allocations = checkedInvoke(transaction, "GetAllocations", slotIndex)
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
                local count = quantity(invoke(transaction, "GetQuantityRequiredInSlot", slotIndex, reagent))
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

    -- Public diagnostic/model function for tests and future presentation code.
    function ns.ReadCraftingEstimate(form)
        local recipeInfo = invoke(form, "GetRecipeInfo")
        local recipeID = field(recipeInfo, "recipeID")
        if not positiveInteger(recipeID) then return nil end
        local model = { recipeID = recipeID, knownCost = 0, complete = true,
            estimated = false, missing = 0, notes = {}, variant = false }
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
        if not readableType(transaction, "table") then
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
        if not readableType(slots, "table") then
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
        if multipleQualities then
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
        local costMissing = (model.noAuctionData or model.missingAuctionData) and "No auction data" or "Unavailable"
        local outputMissing = (model.noAuctionData or model.outputAuctionDataMissing) and "No auction data" or "Unavailable"
        local profitMissing = (model.noAuctionData or model.missingAuctionData or model.outputAuctionDataMissing)
            and "No auction data" or "Unavailable"
        view.rows[1]:SetText(showMoney(model.cost, costMissing))
        view.rows[2]:SetText(showMoney(model.outputValue, outputMissing))
        view.rows[3]:SetText(showMoney(model.profit, profitMissing))
        view.rows[4]:SetText(showMoney(model.profitAfterFees, profitMissing))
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
