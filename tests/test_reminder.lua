-- Offline tests for the production reminder block extracted by the Fengari runner.
local total, failures = 0, 0
local BASE = 1796846400
local function expect(value, message)
    if not value then error(message or "expectation failed", 2) end
end
local function equal(actual, expected, message)
    expect(actual == expected, (message or "values differ") .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function test(name, fn)
    total = total + 1
    local ok, err = pcall(fn)
    if ok then print("PASS " .. name) else failures = failures + 1; print("FAIL " .. name .. ": " .. tostring(err)) end
end

local function boot(options)
    options = options or {}
    local now = options.now or BASE
    local combat = options.combat or false
    local mismatch = options.mismatch
    local messages, notices, tickers, delayed, frames = {}, {}, {}, {}, {}
    local reloads = 0
    _G.ForeverAHSettings = options.settings
    _G.InCombatLockdown = function() return combat end
    _G.IsLoggedIn = function() return options.loggedIn or false end
    _G.ReloadUI = function() reloads = reloads + 1 end
    _G.UIErrorsFrame = {AddMessage = function(_, text) notices[#notices+1] = text end}
    if options.noNotices then _G.UIErrorsFrame = nil end
    _G.C_Timer = {
        NewTicker = function(interval, callback)
            tickers[#tickers+1] = {interval=interval, callback=callback}
            return {Cancel=function() end}
        end,
        After = function(delay, callback) delayed[#delayed+1] = {delay=delay, callback=callback} end,
    }
    if options.noTimers then _G.C_Timer = nil end
    _G.CreateFrame = function()
        local f = {events={}}
        function f:RegisterEvent(event) self.events[event] = true end
        function f:SetScript(kind, callback) self[kind] = callback end
        frames[#frames+1] = f
        return f
    end
    local helpers = {
        currentTime=function() return now end,
        readableType=function(value, expected) return type(value)==expected end,
        positiveInteger=function(value) return type(value)=="number" and value>0 and value<math.huge and value==math.floor(value) end,
        callOne=function(fn, ...)
            if type(fn) ~= "function" then return nil end
            local ok, value = pcall(fn, ...)
            if ok then return value end
        end,
        say=function(message) messages[#messages+1]=message end,
        ageText=function(seconds) return tostring(math.floor(seconds/60)) .. "m" end,
        contextMismatch=function() return mismatch end,
    }
    local ns = {data={checkedEpoch=options.checkedEpoch or BASE, sourceEpoch=options.sourceEpoch or BASE-3000}}
    if options.missingTimestamp then ns.data.checkedEpoch=nil end
    if options.noData then ns.data=nil end
    local prefix = [[
local ns, helpers = ...
local currentTime, readableType, positiveInteger, callOne, say, ageText, contextMismatch =
    helpers.currentTime, helpers.readableType, helpers.positiveInteger, helpers.callOne,
    helpers.say, helpers.ageText, helpers.contextMismatch
]]
    local chunk, errorText = load(prefix .. ADDON_SOURCE, "@" .. ADDON_PATH)
    expect(chunk, errorText)
    chunk(ns, helpers)
    local result = {ns=ns, messages=messages, notices=notices, tickers=tickers, delayed=delayed}
    function result:event(event, addon)
        for _,frame in ipairs(frames) do
            if frame.events[event] then frame.OnEvent(frame,event,addon) end
        end
    end
    function result:time(value) now=value end
    function result:combat(value) combat=value end
    function result:mismatch(value) mismatch=value end
    function result:reloadCount() return reloads end
    if not options.noLogin then
        result:event("ADDON_LOADED", "ForeverAH")
        result:event("PLAYER_LOGIN")
    end
    return result
end

test("registers one 30-second ticker and delayed login check", function()
    local c=boot()
    equal(#c.tickers,1); equal(c.tickers[1].interval,30)
    equal(#c.delayed,1); equal(c.delayed[1].delay,10)
    c:event("PLAYER_LOGIN")
    equal(#c.tickers,1)
end)

test("waits until exact hour after the exported check", function()
    local c=boot()
    c:time(BASE+3599); equal(c.ns.remindersCheck(),false)
    c:time(BASE+3600); equal(c.ns.remindersCheck(),true)
    equal(#c.messages,1); equal(#c.notices,1)
    expect(c.messages[1]:find("may have newer",1,true))
    equal(c:reloadCount(),0)
end)

test("source age alone does not trigger a fresh export reminder", function()
    local c=boot({sourceEpoch=BASE-86400})
    equal(c.ns.remindersCheck(),false)
    equal(#c.messages,0)
end)

test("does not spam timers and can remind one hour later", function()
    local c=boot({checkedEpoch=BASE-3600})
    equal(c.ns.remindersCheck(),true)
    for i=1,20 do c.tickers[1].callback() end
    equal(#c.messages,1)
    c:time(BASE+3599); equal(c.ns.remindersCheck(),false)
    c:time(BASE+3600); equal(c.ns.remindersCheck(),true)
    equal(#c.messages,2)
end)

test("defers combat and notifies after combat ends", function()
    local c=boot({checkedEpoch=BASE-3600,combat=true})
    equal(c.ns.remindersCheck(),false); equal(#c.messages,0)
    c:combat(false); c:event("PLAYER_REGEN_ENABLED")
    equal(#c.messages,1); equal(c:reloadCount(),0)
    c:event("PLAYER_REGEN_ENABLED"); equal(#c.messages,1)
end)

test("unknown combat state is not treated as safe", function()
    local c=boot({checkedEpoch=BASE-3600})
    c:combat(nil)
    equal(c.ns.remindersCheck(),false)
end)

test("reminder throttle survives a UI reload", function()
    local c=boot({checkedEpoch=BASE-3600})
    expect(c.ns.remindersCheck())
    local saved=ForeverAHSettings
    local reloaded=boot({now=BASE+30,checkedEpoch=BASE-3600,settings=saved})
    equal(reloaded.ns.remindersCheck(),false)
    equal(#reloaded.messages,0)
end)

test("future saved reminder time is reset instead of suppressing forever", function()
    local c=boot({checkedEpoch=BASE-3600,settings={lastReminderAt=BASE+86400,remindersEnabled=true}})
    equal(c.ns.remindersCheck(),true)
    equal(ForeverAHSettings.lastReminderAt,BASE)
end)

test("unknown and future export times wait an hour from load", function()
    for _,options in ipairs({{missingTimestamp=true},{checkedEpoch=BASE+86400},{noData=true}}) do
        local c=boot(options)
        equal(c.ns.remindersCheck(),false)
        c:time(BASE+3600); equal(c.ns.remindersCheck(),true)
    end
end)

test("notify controls persist off and can enable again", function()
    local c=boot({checkedEpoch=BASE-3600})
    equal(c.ns.reminderCommand(" notify off "),true)
    equal(ForeverAHSettings.remindersEnabled,false)
    equal(c.ns.remindersCheck(),false)
    equal(c.ns.reminderCommand("notify on"),true)
    equal(c.ns.remindersCheck(),true)
    equal(c.ns.reminderCommand("reload"),false)
end)

test("saved disabled setting remains disabled", function()
    local c=boot({checkedEpoch=BASE-3600,settings={remindersEnabled=false}})
    equal(c.ns.remindersCheck(),false)
    equal(ForeverAHSettings.remindersEnabled,false)
end)

test("status explains that this is a time-based reminder", function()
    local c=boot()
    equal(c.ns.reminderCommand("notify status"),true)
    expect(table.concat(c.messages," "):find("cannot detect a newer file",1,true))
end)

test("suppresses incompatible market contexts", function()
    local c=boot({checkedEpoch=BASE-3600,mismatch="EU data only"})
    equal(c.ns.remindersCheck(),false)
    c:mismatch(nil); equal(c.ns.remindersCheck(),true)
end)

test("settings are not initialized before saved-variable load", function()
    local c=boot({checkedEpoch=BASE-3600,noLogin=true})
    equal(ForeverAHSettings,nil)
    equal(c.ns.remindersCheck(),false)
    c:event("ADDON_LOADED","UnrelatedAddon")
    equal(ForeverAHSettings,nil)
    c:event("ADDON_LOADED","ForeverAH")
    equal(ForeverAHSettings.remindersEnabled,true)
end)

test("works without optional notice frame or timers", function()
    local c=boot({checkedEpoch=BASE-3600,noTimers=true,noNotices=true})
    equal(#c.messages,1); equal(#c.notices,0); equal(c:reloadCount(),0)
end)

test("late addon load starts reminders without waiting for another login", function()
    local c=boot({checkedEpoch=BASE-3600,noLogin=true,loggedIn=true})
    c:event("ADDON_LOADED","ForeverAH")
    equal(#c.tickers,1)
    c.delayed[1].callback()
    equal(#c.messages,1)
end)

print(string.format("%d reminder tests, %d failures",total,failures))
if failures>0 then error("Reminder tests failed") end
