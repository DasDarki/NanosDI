local side = arg[1]
local subscriptions, cache, timers, errors = {}, {}, {}, {}
local passed, failed = 0, 0

local function check(name, got, expected)
  if got == expected then
    passed = passed + 1
    return
  end

  failed = failed + 1
  print("FAIL " .. side .. " " .. name .. ": got " .. tostring(got) .. ", expected " .. tostring(expected))
end

local function subscribe(event, callback)
  subscriptions[event] = callback
end

Console = { Error = function(_, message) errors[#errors + 1] = message end }
Timer = { SetTimeout = function(callback) timers[#timers + 1] = callback end }
_G[side] = { Subscribe = subscribe }
Package = {
  GetName = function() return "nanos-di" end,
  Subscribe = subscribe,
  Export = function(name, value) _G[name] = value end,
  Require = function(path)
    if cache[path] == nil then
      local file = assert(io.open("out/" .. path))
      cache[path] = assert(load(file:read("a"), "@nanos-di/" .. path))()
      file:close()
    end

    return cache[path]
  end
}

local function tick()
  local due = timers
  timers = {}
  for _, callback in ipairs(due) do
    local ok, message = pcall(callback)
    if not ok then
      errors[#errors + 1] = message
    end
  end
end

local log = {}
local function run(path, code)
  local environment = setmetatable({ log = log }, { __index = _G })
  return pcall(assert(load(code, "@" .. path, "t", environment)))
end

local function service(path, name, injections)
  return run(path, ([[
    local class = NanosDI.service("%s", %s)
    function class:OnStart() log[#log + 1] = "start %s" end
    function class:OnStop() log[#log + 1] = "stop %s" end
  ]]):format(name, injections or "{}", name, name))
end

local function takeLog()
  local text = table.concat(log, ", ")
  for index = #log, 1, -1 do
    log[index] = nil
  end

  return text
end

Package.Require("Shared/Index.lua")
Package.Require(side .. "/Index.lua")

service("game/A.lua", "A", '{ b = "B", extra = "Extra?" }')
service("base/B.lua", "B")
check("duplicate while loading", service("game/Other.lua", "A"), false)
NanosDI.onReady(function() error("broken callback") end)
NanosDI.onReady(function() log[#log + 1] = "ready" end)
check("get before startup", pcall(NanosDI.get, "A"), false)
subscriptions.Load()
check("startup order", takeLog(), "start B, start A, ready")
check("broken callback is logged", #errors == 1 and errors[1]:find("broken callback", 1, true) ~= nil, true)

local first = NanosDI.get("A")
service("plugin/Extra.lua", "Extra")
local ok, message = pcall(NanosDI.get, "Extra")
check("get before creation fails", ok, false)
check("get before creation explains", message:find("not created until the next tick", 1, true) ~= nil, true)
NanosDI.onReady(function() log[#log + 1] = "ready with " .. tostring(NanosDI.get("Extra") ~= nil) end)
tick()
check("late service starts alone", takeLog(), "start Extra, ready with true")
NanosDI.onReady(function() log[#log + 1] = "ready" end)
check("ready callback after startup", takeLog(), "ready")
check("late service is injected", first.extra, NanosDI.get("Extra"))

check("duplicate from another file", service("plugin/Second.lua", "Extra"), false)
check("duplicate from another package", service("game/Extra.lua", "Extra"), false)
check("file reload replaces", service("plugin/Extra.lua", "Extra"), true)
check("duplicate in the same tick", service("plugin/Extra.lua", "Extra"), false)
tick()
check("file reload restarts one service", takeLog(), "stop Extra, start Extra")
check("replacement is injected", first.extra, NanosDI.get("Extra"))

subscriptions.PackageUnload("plugin")
check("unload stops at once", takeLog(), "stop Extra")
check("unloaded service is gone", pcall(NanosDI.get, "Extra"), false)
tick()
check("optional injection is cleared", first.extra, nil)
check("other services keep running", NanosDI.get("A"), first)

subscriptions.PackageUnload("base")
service("base/B.lua", "B")
tick()
check("package reload", takeLog(), "stop B, start B")
check("dependents get the new instance", first.b, NanosDI.get("B"))

run("base/Values.lua", 'NanosDI.provide("Config", 1)')
run("base/Other.lua", 'NanosDI.provide("Config", 2)')
tick()
check("a value can be replaced", NanosDI.get("Config"), 2)
check("a value is no service", service("base/Values.lua", "Config"), false)

run("base/Store.lua", [[
  local class = { __interfaces = { ["Server/Store::Storage"] = true, Named = true } }
  class.__index = class
  class.new = function() return setmetatable({}, class) end
  NanosDI.register("Store", class)
]])
tick()
check("interface with its module", NanosDI.get("Storage"), NanosDI.get("Store"))
check("interface without a module", NanosDI.get("Named"), NanosDI.get("Store"))

local count = #errors
subscriptions.PackageUnload("base")
tick()
check("missing dependency is reported", #errors, count + 1)
service("base/B.lua", "B")
tick()
check("dependency comes back", first.b, NanosDI.get("B"))
takeLog()
subscriptions.Unload()
check("shutdown stops dependents first", takeLog(), "stop A, stop B")

print(side .. ": " .. passed .. " passed, " .. failed .. " failed")
os.exit(failed == 0 and 0 or 1)
