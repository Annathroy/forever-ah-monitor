"use strict";

const fs = require("node:fs");
const path = require("node:path");
const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require("fengari");

const addonPath = path.resolve(__dirname, "..", "app", "addon", "ForeverAH", "Tooltip.lua");
const addonSource = fs.readFileSync(addonPath, "utf8");
const suites = process.argv.slice(2);
if (suites.length === 0) suites.push("tooltip", "reminder");

function reminderSource() {
  // Test the production block, not a separately maintained implementation.
  const startMarker = "-- Timed reminders only:";
  const endMarker = "-- Read-only crafting estimates.";
  const start = addonSource.indexOf(startMarker);
  const end = addonSource.indexOf(endMarker, start + startMarker.length);
  if (start < 0 || end <= start || addonSource.indexOf(startMarker, start + 1) !== -1) {
    throw new Error("Could not uniquely locate the reminder block in Tooltip.lua");
  }
  return addonSource.slice(start, end);
}

function runSuite(name) {
  if (name !== "tooltip" && name !== "reminder") {
    throw new Error(`Unknown Lua suite: ${name}. Use tooltip and/or reminder.`);
  }
  const testPath = path.join(__dirname, `test_${name}.lua`);
  const source = name === "reminder" ? reminderSource() : addonSource;
  const L = lauxlib.luaL_newstate();
  try {
    lualib.luaL_openlibs(L);
    lua.lua_pushstring(L, to_luastring(source));
    lua.lua_setglobal(L, to_luastring("ADDON_SOURCE"));
    lua.lua_pushstring(L, to_luastring(addonPath));
    lua.lua_setglobal(L, to_luastring("ADDON_PATH"));
    const tests = fs.readFileSync(testPath, "utf8");
    let result = lauxlib.luaL_loadbuffer(L, to_luastring(tests), null, to_luastring("@" + testPath));
    if (result === lua.LUA_OK) result = lua.lua_pcall(L, 0, lua.LUA_MULTRET, 0);
    if (result !== lua.LUA_OK) {
      throw new Error(to_jsstring(lua.lua_tostring(L, -1)));
    }
  } finally {
    lua.lua_close(L);
  }
}

try {
  for (const suite of suites) {
    console.log(`\nLua suite: ${suite}`);
    runSuite(suite);
  }
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
}
