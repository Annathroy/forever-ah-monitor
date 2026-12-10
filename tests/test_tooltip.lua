-- Offline WoW tooltip behavior tests. Real secret values require an in-game check.
local total, failures = 0, 0
local NOW = 1796797200
local function expect(condition, message)
    if not condition then error(message or "expectation failed", 2) end
end
local function equal(actual, expected, message)
    expect(actual == expected, (message or "values differ") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function test(name, fn)
    total = total + 1
    local ok, err = pcall(fn)
    if ok then print("PASS " .. name) else failures = failures + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end

local function newTooltip(name)
    local t = {name=name, lines={}, hooks={}, forbidden=false, shows=0}
    function t:GetName() return self.name end
    function t:IsForbidden() return self.forbidden end
    function t:HookScript(event, fn) self.hooks[event] = fn end
    function t:SetScript(event, fn) self.hooks[event] = fn end
    function t:NumLines() return #self.lines end
    function t:AddDoubleLine(left, right, lr, lg, lb, rr, rg, rb)
        self.lines[#self.lines + 1] = {left=left,right=right,colors={lr,lg,lb,rr,rg,rb}}
    end
    function t:AddLine(left) self.lines[#self.lines + 1] = {left=left} end
    function t:GetItem() return self.itemName or "Test item", self.itemLink or "item:1001" end
    function t:GetProcessingTooltipInfo() return self.processingInfo end
    function t:Show() self.shows=self.shows+1; error("addon must not call tooltip:Show()") end
    function t:clear()
        self.lines={}
        if self.hooks.OnTooltipCleared then self.hooks.OnTooltipCleared(self) end
    end
    function t:text()
        local parts={}
        for _, line in ipairs(self.lines) do parts[#parts+1]=tostring(line.left).." "..tostring(line.right or "") end
        return table.concat(parts,"\n")
    end
    return t
end

local function defaultData()
    return {schema=1, region="eu", ruleset=1, house=110, faction="Alliance",
        sourceEpoch=NOW-1800, checkedEpoch=NOW, auctionsEpoch=NOW-1800,
        commoditiesEpoch=NOW-1800, prices={[1001]=12345,[1002]=98765,[1003]=500},
        variants={}, itemCount=3}
end

local function boot(options)
    options=options or {}
    _G.GameTooltip = newTooltip("GameTooltip")
    _G.ItemRefTooltip = newTooltip("ItemRefTooltip")
    _G.ShoppingTooltip1 = newTooltip("ShoppingTooltip1")
    _G.ShoppingTooltip2 = newTooltip("ShoppingTooltip2")
    _G.Enum = {TooltipDataType={Item=0}}
    local callbacks={}
    _G.TooltipDataProcessor={AddTooltipPostCall=function(kind,fn)
        equal(kind,Enum.TooltipDataType.Item,"only item tooltips registered")
        callbacks[#callbacks+1]=fn
    end}
    _G.GetMoneyString=function(copper) return tostring(copper).."c" end
    _G.GetServerTime=function() return NOW end
    _G.time=function() return NOW end
    _G.GetTime=function() return 100 end
    _G.canaccessvalue=function(value) return type(value)~="table" or not value.secret end
    _G.issecretvalue=function(value) return type(value)=="table" and value.secret or false end
    _G.issecurevariable=function() return false end
    _G.InCombatLockdown=function() return false end
    _G.UnitFactionGroup=function() return options.faction or "Alliance" end
    _G.GetCurrentRegion=function() return options.region or 3 end
    _G.date=function(_,stamp) return "date("..tostring(stamp)..")" end
    local reloads=0
    _G.ReloadUI=function() reloads=reloads+1 end
    _G.C_AddOns={IsAddOnLoaded=function(name) return name=="Auctionator" and options.auctionator or false end}
    _G.IsAddOnLoaded=function(name) return C_AddOns.IsAddOnLoaded(name) end
    local vendorRequests={}
    _G.C_Item={
        GetItemInfo=function(item)
            vendorRequests[#vendorRequests+1]=item
            if options.uncached then return nil end
            return "Test item", "item:"..tostring(item), 2,1,1,"Misc","Junk",1,"",1,77
        end,
        GetItemInfoInstant=function(item)
            if type(item)=="number" then return item end
            return tonumber(tostring(item):match("item:(%d+)"))
        end,
    }
    _G.GetItemInfo=C_Item.GetItemInfo
    _G.C_Container={GetContainerItemID=function(bag,slot) return options.bagItem or 1002 end}
    if options.bagLink then
        C_Container.GetContainerItemLink=function() return options.bagLink end
    end
    _G.C_TooltipInfo={}
    _G.C_TradeSkillUI={}
    _G.ProfessionsFrame=nil
    _G.C_Timer={After=function(_,fn) fn() end}
    _G.DEFAULT_CHAT_FRAME={AddMessage=function() end}
    _G.SlashCmdList={}
    local eventFrames={}
    _G.CreateFrame=function()
        local frame={events={}}
        function frame:RegisterEvent(event) self.events[event]=true end
        function frame:UnregisterEvent(event) self.events[event]=nil end
        function frame:SetScript(name,fn) self[name]=fn end
        eventFrames[#eventFrames+1]=frame
        return frame
    end
    local ns={data=options.data or defaultData()}
    if options.noData then ns.data=nil end
    local chunk, syntaxError=load(ADDON_SOURCE,"@"..ADDON_PATH)
    expect(chunk,syntaxError)
    chunk("ForeverAH",ns)
    for _,frame in ipairs(eventFrames) do
        if frame.OnEvent and frame.events.ADDON_LOADED then frame:OnEvent("ADDON_LOADED","ForeverAH") end
        if frame.OnEvent and frame.events.PLAYER_LOGIN then frame:OnEvent("PLAYER_LOGIN") end
    end
    local context={ns=ns, callbacks=callbacks, vendorRequests=vendorRequests}
    function context:reloadCount() return reloads end
    function context:show(tooltip,data)
        for _,fn in ipairs(callbacks) do fn(tooltip,data or {id=1001,type=Enum.TooltipDataType.Item}) end
    end
    return context
end

test("registers exactly one modern item callback",function()
    local c=boot({auctionator=true})
    equal(#c.callbacks,1)
end)

test("preserves Auctionator rows and appends one yellow native-money API row",function()
    local c=boot({auctionator=true})
    GameTooltip:AddDoubleLine("Vendor","original vendor")
    GameTooltip:AddDoubleLine("Auction","original auction")
    c:show(GameTooltip)
    equal(#GameTooltip.lines,3)
    equal(GameTooltip.lines[1].right,"original vendor")
    equal(GameTooltip.lines[2].right,"original auction")
    equal(GameTooltip.lines[3].left,"Auction API")
    equal(GameTooltip.lines[3].right,"12345c")
    equal(table.concat(GameTooltip.lines[3].colors,","),"1,0.82,0,1,1,1")
    equal(#c.vendorRequests,0,"Auctionator supplies Vendor")
    equal(GameTooltip.shows,0)
end)

test("adds cached vendor sell price when Auctionator is absent",function()
    local c=boot()
    c:show(GameTooltip)
    equal(#GameTooltip.lines,2)
    equal(GameTooltip.lines[1].left,"Vendor")
    equal(GameTooltip.lines[1].right,"77c")
    equal(GameTooltip.lines[2].right,"12345c")
end)

test("uncached vendor information is omitted safely",function()
    local c=boot({uncached=true})
    c:show(GameTooltip)
    equal(#GameTooltip.lines,1)
    equal(GameTooltip.lines[1].left,"Auction API")
end)

test("tooltip clear allows same item to be rebuilt without duplicates",function()
    local c=boot({auctionator=true})
    c:show(GameTooltip)
    c:show(GameTooltip)
    equal(#GameTooltip.lines,1)
    GameTooltip:clear()
    c:show(GameTooltip)
    equal(#GameTooltip.lines,1)
    equal(GameTooltip.lines[1].right,"12345c")
end)

test("chat-link tooltip uses independent clear state",function()
    local c=boot({auctionator=true})
    c:show(GameTooltip)
    ItemRefTooltip.processingInfo={getterName="GetHyperlink",getterArgs={"|cff00ff00|Hitem:1002:0:0|h[Test]|h|r"}}
    c:show(ItemRefTooltip,{id=1001})
    equal(#GameTooltip.lines,1)
    equal(#ItemRefTooltip.lines,1)
    equal(ItemRefTooltip.lines[1].right,"98765c")
    ItemRefTooltip:clear()
    c:show(ItemRefTooltip,{id=1001})
    equal(#ItemRefTooltip.lines,1)
end)

test("unknown item uses no-buyout label rather than zero",function()
    local c=boot({auctionator=true})
    c:show(GameTooltip,{id=99999})
    equal(GameTooltip.lines[1].right,"No buyout data")
    equal(#GameTooltip.lines,1)
end)

test("missing data is explicit and safe",function()
    local c=boot({auctionator=true,noData=true})
    c:show(GameTooltip)
    equal(GameTooltip.lines[1].right,"No buyout data")
    equal(GameTooltip.lines[2].left,"API data")
    expect(GameTooltip.lines[2].right:match("Source time unavailable"))
end)

test("variant price is marked from",function()
    local data=defaultData(); data.variants[1001]=true
    local c=boot({auctionator=true,data=data})
    c:show(GameTooltip)
    equal(GameTooltip.lines[1].right,"from 12345c")
end)

test("old source snapshot stays stale even with recent download time",function()
    local data=defaultData(); data.sourceEpoch=NOW-10800; data.checkedEpoch=NOW
    local c=boot({auctionator=true,data=data})
    c:show(GameTooltip)
    equal(#GameTooltip.lines,2)
    equal(GameTooltip.lines[2].left,"API snapshot")
    equal(GameTooltip.lines[2].right,"3h 0m old")
end)

test("source exactly two hours old is not flagged older than threshold",function()
    local data=defaultData(); data.sourceEpoch=NOW-7200
    local c=boot({auctionator=true,data=data})
    c:show(GameTooltip)
    equal(#GameTooltip.lines,1)
end)

test("wrong target dataset does not emit a price",function()
    local data=defaultData(); data.house=111
    local c=boot({auctionator=true,data=data})
    c:show(GameTooltip)
    equal(GameTooltip.lines[1].right,"No buyout data")
end)

test("does not alter forbidden or comparison tooltips",function()
    local c=boot({auctionator=true})
    GameTooltip.forbidden=true
    c:show(GameTooltip)
    c:show(ShoppingTooltip1)
    c:show(newTooltip("scanner"))
    equal(#GameTooltip.lines,0)
    equal(#ShoppingTooltip1.lines,0)
    equal(GameTooltip.hooks.OnTooltipCleared,nil)
end)

test("secret data object is skipped",function()
    local c=boot({auctionator=true})
    c:show(GameTooltip,{secret=true,id=1001})
    equal(#GameTooltip.lines,0)
end)

test("secret item identity is not used as a table key",function()
    local c=boot({auctionator=true})
    c:show(GameTooltip,{id={secret=true}})
    equal(#GameTooltip.lines,0)
end)

test("secret hyperlink does not fall back to potentially unrelated data id",function()
    local c=boot({auctionator=true})
    c:show(GameTooltip,{id=1001,hyperlink={secret=true}})
    equal(#GameTooltip.lines,0)
end)

test("secret getter arguments are not consumed",function()
    local c=boot({auctionator=true})
    GameTooltip.processingInfo={getterName="GetItemKey",getterArgs={{secret=true}}}
    c:show(GameTooltip,{id=1001})
    equal(#GameTooltip.lines,0)
end)

test("recipe GetItemKey prices requested recipe not embedded crafted item",function()
    local c=boot()
    GameTooltip.processingInfo={getterName="GetItemKey",getterArgs={1003,1,0}}
    c:show(GameTooltip,{id=1002,hyperlink="item:1002:0:0"})
    equal(GameTooltip.lines[2].right,"500c")
    equal(c.vendorRequests[1],1003)
end)

test("hyperlink context overrides inconsistent data id",function()
    local c=boot({auctionator=true})
    GameTooltip.processingInfo={getterName="GetHyperlink",getterArgs={"item:1002:0:0"}}
    c:show(GameTooltip,{id=1001})
    equal(GameTooltip.lines[1].right,"98765c")
end)

test("bag context uses current bag item rather than unrelated tooltip id",function()
    local c=boot({auctionator=true,bagItem=1002})
    GameTooltip.processingInfo={getterName="GetBagItem",getterArgs={0,1}}
    c:show(GameTooltip,{id=1001,hyperlink="item:1001:0:0"})
    equal(GameTooltip.lines[1].right,"98765c")
end)

test("bag full link is retained for vendor lookup",function()
    local link="|cff00ff00|Hitem:1002:0:0|h[Test variant]|h|r"
    local c=boot({bagLink=link})
    GameTooltip.processingInfo={getterName="GetBagItem",getterArgs={0,1}}
    c:show(GameTooltip,{id=1001})
    equal(c.vendorRequests[1],link)
    equal(GameTooltip.lines[2].right,"98765c")
end)

test("empty bag slot cannot fall back to stale tooltip item",function()
    local c=boot({auctionator=true})
    C_Container.GetContainerItemID=function() return nil end
    GameTooltip.processingInfo={getterName="GetBagItem",getterArgs={0,1}}
    c:show(GameTooltip,{id=1001})
    equal(#GameTooltip.lines,0)
end)

test("unknown, appended and exclude-lines contexts are skipped",function()
    local c=boot({auctionator=true})
    for _,info in ipairs({
        {getterName="GetUnsupportedTestContext",getterArgs={1001}},
        {getterName="GetItemByID",getterArgs={1001},append=true},
        {getterName="GetItemByID",getterArgs={1001},excludeLines=true},
    }) do
        GameTooltip.processingInfo=info
        c:show(GameTooltip,{id=1001})
        equal(#GameTooltip.lines,0)
    end
end)

test("Horde character does not see Alliance price as own market price",function()
    local c=boot({auctionator=true,faction="Horde"})
    c:show(GameTooltip)
    equal(GameTooltip.lines[1].right,"Unavailable for Horde")
end)

test("non-EU character receives explicit source mismatch",function()
    local c=boot({auctionator=true,region=1})
    c:show(GameTooltip)
    equal(GameTooltip.lines[1].right,"EU data only")
end)

test("slash status reports source not download age and does not reload",function()
    local data=defaultData(); data.sourceEpoch=NOW-10800
    local c=boot({auctionator=true,data=data})
    local messages={}; local originalPrint=print
    print=function(text) messages[#messages+1]=text end
    local ok,err=pcall(SlashCmdList.FOREVERAH,"")
    print=originalPrint
    expect(ok,err)
    local text=table.concat(messages,"\n")
    expect(text:match("EU / PvP / Alliance"))
    expect(text:match("3h 0m"))
    equal(c:reloadCount(),0)
end)

test("reload requires explicit slash command and stays blocked in combat",function()
    local c=boot({auctionator=true})
    SlashCmdList.FOREVERAH("reload")
    equal(c:reloadCount(),1)
    InCombatLockdown=function() return true end
    SlashCmdList.FOREVERAH("reload")
    equal(c:reloadCount(),1)
end)

test("crafting reagent lookup matches dataSlotIndex, not array index",function()
    local c=boot({auctionator=true})
    C_TradeSkillUI.GetRecipeSchematic=function(recipeID)
        equal(recipeID,9000)
        return {reagentSlotSchematics={{dataSlotIndex=8,reagents={{itemID=1002}}}}}
    end
    GameTooltip.processingInfo={getterName="GetRecipeReagentItem",getterArgs={9000,8}}
    c:show(GameTooltip,{id=9000})
    equal(GameTooltip.lines[1].right,"98765c")
end)

test("crafting quality reagent keeps displayed eligible item",function()
    local c=boot({auctionator=true})
    C_TradeSkillUI.GetRecipeSchematic=function()
        return {reagentSlotSchematics={{dataSlotIndex=4,reagents={{itemID=1001},{itemID=1003}}}}}
    end
    GameTooltip.processingInfo={getterName="GetRecipeReagentItem",getterArgs={9000,4}}
    c:show(GameTooltip,{id=1003,hyperlink="item:1003"})
    equal(GameTooltip.lines[1].right,"500c")
    GameTooltip:clear()
    c:show(GameTooltip,{id=9000})
    equal(#GameTooltip.lines,0)
end)

test("crafting output maps recipe to item and forwards quality argument",function()
    local c=boot({auctionator=true})
    C_TradeSkillUI.GetRecipeOutputItemData=function(recipeID,reagents,guid,quality)
        equal(recipeID,9000); equal(quality,7)
        return {hyperlink="item:1002"}
    end
    GameTooltip.processingInfo={getterName="GetRecipeResultItem",getterArgs={9000,{},nil,3,7}}
    c:show(GameTooltip,{id=9000})
    equal(GameTooltip.lines[1].right,"98765c")
end)

test("crafting output can use accessible displayed result when API is uncached",function()
    local c=boot({auctionator=true})
    GameTooltip.processingInfo={getterName="GetRecipeResultItem",getterArgs={9000}}
    c:show(GameTooltip,{id=1003,hyperlink="item:1003"})
    equal(GameTooltip.lines[1].right,"500c")
end)

test("secret crafting recipe arguments are skipped",function()
    local c=boot({auctionator=true})
    GameTooltip.processingInfo={getterName="GetRecipeResultItem",getterArgs={{secret=true}}}
    c:show(GameTooltip,{id=1001})
    equal(#GameTooltip.lines,0)
end)

test("uncached crafting result never treats recipe spell ID as item ID",function()
    local c=boot({auctionator=true})
    GameTooltip.processingInfo={getterName="GetRecipeResultItem",getterArgs={1001}}
    c:show(GameTooltip,{id=1001})
    equal(#GameTooltip.lines,0)
end)

local function craftFixture(options)
    options=options or {}
    local data=defaultData()
    data.prices={[101]=10,[102]=25,[201]=100,[202]=150}
    if options.prices then data.prices=options.prices end
    local c=boot({auctionator=true,data=data})
    Enum.CraftingReagentType={Basic=0,Optional=1}
    local slot=options.slot or {required=true,quantityRequired=2,reagents={{itemID=101}}}
    local schematic={reagentSlotSchematics=options.slots or {slot},quantityMin=options.minimum or 1,quantityMax=options.maximum or 1}
    local transaction={}
    function transaction:GetRecipeSchematic() return schematic end
    function transaction:GetAllocations(index)
        local selected=options.selected and options.selected[index] or {}
        return {FindAllocationByReagent=function(_,reagent)
            local count=selected[reagent.itemID or reagent.currencyID]
            if count~=nil then return {GetQuantity=function() return count end} end
        end}
    end
    function transaction:GetQuantityRequiredInSlot(_,reagent) return options.quantities and options.quantities[reagent.itemID] end
    function transaction:CreateCraftingReagentInfoTbl() return {} end
    function transaction:GetAllocationItemGUID() return nil end
    local info={recipeID=9000,qualityIDs=options.qualities}
    local form={GetRecipeInfo=function() return info end,
        GetCurrentRecipeLevel=function() return 1 end,
        GetTransaction=function() return transaction end}
    C_TradeSkillUI.GetRecipeOutputItemData=function(recipeID)
        equal(recipeID,9000)
        return {itemID=201}
    end
    return c,form,transaction,schematic
end

test("craft estimate counts all required inputs and output value",function()
    local c,form=craftFixture()
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,20); equal(m.outputValue,100); equal(m.profit,80)
    equal(m.estimated,true)
end)

test("partial selections retain their actual price and fill remaining quantity",function()
    local c,form=craftFixture({slot={required=true,quantityRequired=4,reagents={{itemID=101},{itemID=102}}},selected={{[102]=2}}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,70); equal(m.profit,30)
end)

test("selected optional reagents contribute to total cost",function()
    local c,form=craftFixture({slots={
        {required=true,quantityRequired=2,reagents={{itemID=101}}},
        {required=false,reagents={{itemID=102}}}},selected={{},{[102]=3}}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,95); equal(m.profit,5)
end)

test("unselected optional reagents do not contribute",function()
    local c,form=craftFixture({slots={
        {reagentType=0,quantityRequired=2,reagents={{itemID=101}}},
        {required=false,reagents={{itemID=999}}}}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,20); equal(m.profit,80)
end)

test("unknown selected price suppresses total and profit but keeps subtotal",function()
    local c,form=craftFixture({slots={
        {required=true,quantityRequired=2,reagents={{itemID=101}}},
        {required=false,reagents={{itemID=999}}}},selected={{},{[999]=1}}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,nil); equal(m.profit,nil); equal(m.knownCost,20); expect(m.missing>0)
end)

test("required currency is not treated as a free ingredient",function()
    local c,form=craftFixture({slot={required=true,quantityRequired=1,reagents={{currencyID=88}}}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,nil); equal(m.profit,nil)
end)

test("missing transaction does not imply free optional inputs",function()
    local c,form=craftFixture()
    form.GetTransaction=function() return nil end
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,nil); equal(m.profit,nil); expect(m.unavailable)
end)

test("unreadable allocations make estimate incomplete",function()
    for _,value in ipairs({{secret=true},false}) do
        local c,form,transaction=craftFixture()
        transaction.GetAllocations=function() if value==false then error("uncached") end return value end
        local m=c.ns.ReadCraftingEstimate(form)
        equal(m.cost,nil); equal(m.profit,nil)
    end
end)

test("invalid selected quantity never silently becomes zero",function()
    local c,form=craftFixture({selected={{[101]=-1}}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,nil); equal(m.profit,nil)
end)

test("variable quantity alternatives compare full required costs",function()
    local c,form=craftFixture({slot={required=true,quantityRequired=1,variableQuantities={10,2},reagents={{itemID=101},{itemID=102}}},quantities={[101]=10,[102]=2}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,50); equal(m.profit,50)
end)

test("partially allocated variable input uses same option for its remainder",function()
    local c,form=craftFixture({slot={required=true,quantityRequired=1,variableQuantities={10,2},reagents={{itemID=101},{itemID=102}}},quantities={[101]=10,[102]=2},selected={{[101]=3}}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,100); equal(m.profit,0)
end)

test("mixed variable inputs remain explicitly incomplete",function()
    local c,form=craftFixture({slot={required=true,quantityRequired=1,variableQuantities={10,2},reagents={{itemID=101},{itemID=102}}},quantities={[101]=10,[102]=2},selected={{[101]=3,[102]=1}}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,nil); equal(m.profit,nil)
end)

test("output value uses minimum yield",function()
    local c,form=craftFixture({minimum=2,maximum=4})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.outputValue,200); equal(m.profit,180); equal(m.outputMax,4)
end)

test("missing output never falls back to recipe spell ID",function()
    local c,form=craftFixture({prices={[101]=10,[9000]=500}})
    C_TradeSkillUI.GetRecipeOutputItemData=function() return nil end
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.outputItemID,nil); equal(m.outputValue,nil); equal(m.profit,nil)
end)

test("unresolved output quality suppresses output price",function()
    local c,form=craftFixture({qualities={11,12}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,20); equal(m.outputValue,nil); equal(m.outputProblem,"Output quality unavailable")
    C_TradeSkillUI=nil
    m=c.ns.ReadCraftingEstimate(form)
    equal(m.outputValue,nil)
end)

test("known output quality is forwarded to output item lookup",function()
    local c,form=craftFixture({qualities={11,12}})
    C_TradeSkillUI.GetCraftingOperationInfo=function() return {guaranteedCraftingQualityID=12} end
    C_TradeSkillUI.GetRecipeOutputItemData=function(id,modified,guid,quality)
        equal(quality,12); return {itemID=202}
    end
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.outputValue,150); equal(m.profit,130)
end)

test("displayed output quality takes precedence over guaranteed quality",function()
    local c,form=craftFixture({qualities={11,12}})
    C_TradeSkillUI.GetCraftingOperationInfo=function() return {craftingQuality=2,guaranteedCraftingQualityID=11} end
    form.GetOutputOverrideQualityID=function() error("form helper can mutate concentration") end
    C_TradeSkillUI.GetRecipeOutputItemData=function(id,modified,guid,quality)
        equal(quality,12); return {itemID=202}
    end
    equal(c.ns.ReadCraftingEstimate(form).outputValue,150)
end)

test("unavailable concentration retries output quality without changing selection",function()
    local c,form,transaction=craftFixture({qualities={11,12}})
    transaction.IsApplyingConcentration=function() return true end
    transaction.SetApplyConcentration=function() error("estimate must never change selection") end
    C_TradeSkillUI.GetCraftingOperationInfo=function(id,modified,guid,concentration)
        if not concentration then return {craftingQuality=1} end
    end
    C_TradeSkillUI.GetRecipeOutputItemData=function(id,modified,guid,quality)
        equal(quality,11); return {itemID=201}
    end
    equal(c.ns.ReadCraftingEstimate(form).outputValue,100)
end)

test("salvage and recrafts never show profit with omitted special inputs",function()
    local c,form,transaction,schematic=craftFixture({slots={}})
    Enum.TradeskillRecipeType={Salvage=3}
    schematic.recipeType=3
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,nil); equal(m.profit,nil); expect(m.unavailable)
    schematic.recipeType=0
    transaction.IsRecraft=function() return true end
    m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,nil); equal(m.profit,nil); expect(m.unavailable)
end)

test("recipe with genuinely no inputs has zero cost",function()
    local c,form=craftFixture({slots={}})
    local m=c.ns.ReadCraftingEstimate(form)
    equal(m.cost,0); equal(m.profit,100)
end)

test("hidden crafting UI does no recipe work",function()
    local c=boot()
    c.ns.ReadCraftingEstimate=function() error("hidden UI must not read recipe") end
    c.ns.UpdateCraftingPanel()
    ProfessionsFrame={IsShown=function() return false end}
    c.ns.UpdateCraftingPanel()
    equal(c.ns.craftingCommand("notify off"),false)
    equal(c.ns.craftingCommand("crafting off"),true)
end)

test("craft panel renders totals and slash toggle hides and restores it",function()
    local c,form=craftFixture()
    local panel
    CreateFrame=function(_,name)
        equal(name,"ForeverAHCraftingPanel")
        local f={shown=false}
        for _,method in ipairs({"SetSize","SetPoint","SetClampedToScreen","SetMovable","EnableMouse","RegisterForDrag"}) do f[method]=function() end end
        function f:SetScript(name,fn) self[name]=fn end
        function f:SetHeight(height) self.height=height end
        function f:Show() self.shown=true end
        function f:Hide() self.shown=false end
        function f:CreateFontString()
            local text={}
            for _,method in ipairs({"SetPoint","SetWidth","SetJustifyH","SetTextColor"}) do text[method]=function() end end
            function text:SetText(value) self.text=value end
            function text:GetStringHeight() return 80 end
            return text
        end
        panel=f; return f
    end
    ProfessionsFrame={IsShown=function() return true end,CraftingPage={IsShown=function() return true end,SchematicForm=form}}
    c.ns.UpdateCraftingPanel()
    expect(panel.shown); equal(panel.rows[1].text,"20c"); equal(panel.rows[2].text,"100c"); equal(panel.rows[3].text,"80c")
    expect(panel.details.text:find("Before AH cut/deposit",1,true)); expect(panel.height>=189)
    SlashCmdList.FOREVERAH("crafting off"); equal(panel.shown,false)
    SlashCmdList.FOREVERAH("crafting on"); equal(panel.shown,true)
    ProfessionsFrame.CraftingPage.IsShown=function() return false end
    c.ns.UpdateCraftingPanel(); equal(panel.shown,false)
end)

print(string.format("%d tests, %d failures",total,failures))
if failures>0 then error("Tooltip tests failed") end
