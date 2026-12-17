-- WeatherControlProbe: finds out which of the game's weather / time-of-day paths work in the shipping build, and
-- maps the ESC menu (DLayerPanelIngameMain) for adding our own button. Development only. WARNING: 'wcp pair' and
-- 'wcp force' don't keep the preset assets alive, so the game can crash minutes later (FINDINGS.md, "Crash"); everything goes to
-- UE4SS.log and the UE4SS console (open it with F10 or ~ via ConsoleEnablerMod).
--
-- Console:
--   wcp state               print the sky / environment manager / game singleton time and weather fields
--   wcp watch               toggle printing the time fields every 2 s (does the clock move? who overwrites it?)
--   wcp weather <0-5>       EnvUtil:EnvForceCheatCustomWeather   (Sunny 0, Fog 1, SoftRain 2, HeavyRain 3, Snow 4, Custom 5)
--   wcp weather off         EnvUtil:EnvReleaseCheatCustomWeather
--   wcp time a <t>          path A: EnvironmentManager:SetUseCustomTime(true) + CustomEnvTime = t
--   wcp time b <t>          path B: write DsNewSkyActor.TimeOfDay = t (and PlayTime = false)
--   wcp time c <t>          path C: DETUtil:ETSetWorldTimeInServer(pc, t, true)   (the event-trigger path quests use)
--   wcp time d <t>          path D: console "DsSky_SetTime <t>" and "DsSky_TimeOfDay <t>" (cheat manager exec)
--   wcp time off            undo A and B (custom time off, PlayTime back on)
--   wcp speed <x>           DsNewSkyActor.TimeSpeed = x
--   wcp cmd <text...>       run any console command (e.g. "wcp cmd SetWeather 3")
--   wcp hook                log calls to the game's own time / weather / ESC-menu functions
--   wcp menu                dump the ESC menu: its main-menu buttons, their parents and siblings
--   wcp sections            list the weather section assets' entries (type, key, EnvData / FxData)
--   wcp force <section> <n> [s|t]   EnvForceCustomWeather with entry n of SectionData_<section>
--                           (s: the struct as is, default; t: its fields copied into a table)
--   wcp pair <EnvData_x> <FxData_x> EnvForceCustomWeather with just those two assets (caches only; - for none)
--   wcp release             undo a forced preset (DisableWeather, EnvReleaseCustomWeather, cheat release)
-- <t>: the unit is unknown until "wcp state" shows the live value (0-24 hours, 0-1, or 0-2400).

local function log(s) print("[WCP] " .. s .. "\n") end
local function say(ar, s) log(s); if ar then pcall(function() ar:Log(s) end) end end
local function valid(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local function live(class)
    for _, o in ipairs(FindAllOf(class) or {}) do
        if valid(o) and not string.find(o:GetFullName(), "Default__", 1, true) then return o end
    end
    return nil
end

local function get(o, prop)
    local ok, v = pcall(function() return o[prop] end)
    if not ok then return "?" end
    if type(v) == "userdata" then
        local ok2, s = pcall(function() return v:ToString() end)
        if ok2 then return s end
        if v.IsValid then return valid(v) and v:GetFullName() or "<none>" end
    end
    return tostring(v)
end

local function fields(ar, title, o, props)
    if not valid(o) then return say(ar, title .. ": not found") end
    local parts = {}
    for _, p in ipairs(props) do parts[#parts + 1] = p .. "=" .. get(o, p) end
    say(ar, title .. ": " .. table.concat(parts, "  "))
end

local function sky() return live("DsNewSkyActor") end
local function envmgr() return live("DsEnvironmentManager") end
local function pc() return FindFirstOf("PlayerController") end

local function state(ar)
    fields(ar, "DsNewSkyActor", sky(), { "TimeOfDay", "PlayTime", "TimeSpeed", "UseLocalTimeOfDay", "DawnTime",
        "DuskTime", "InitTimeOfDay", "bSequencerYawOverride" })
    fields(ar, "DsSkyActor (old)", live("DsSkyActor"), { "TimeOfDay", "PlayTime", "TimeSpeed" })
    fields(ar, "DsEnvironmentManager", envmgr(), { "UseCustomTime", "CustomEnvTime", "CustomEnvFxTime",
        "UseCustomData", "UseCustomCheatData", "UseForceWeatherInSequence", "MultipleTime", "UseTargetDataControl",
        "CurrentWeatherState", "CurrentWeatherBTState", "TODCycleCtrl" })
    fields(ar, "DGameSingleton", live("DGameSingleton"), { "TimeOfDay", "LoginStartTimeOfDay", "SunBlend",
        "IsOnlineTime", "IsInitTime" })
    fields(ar, "DsCheatManager", live("DsCheatManager"), {})
end

local watching = false
local function watch(ar)
    watching = not watching
    say(ar, "watch " .. (watching and "on" or "off"))
    if not watching then return end
    LoopInGameThreadWithDelay(2000, function()
        if not watching then return true end
        local s, m, g = sky(), envmgr(), live("DGameSingleton")
        log(string.format("t sky=%s play=%s speed=%s | mgr custom=%s %s | singleton=%s",
            valid(s) and get(s, "TimeOfDay") or "-", valid(s) and get(s, "PlayTime") or "-",
            valid(s) and get(s, "TimeSpeed") or "-", valid(m) and get(m, "UseCustomTime") or "-",
            valid(m) and get(m, "CustomEnvTime") or "-", valid(g) and get(g, "TimeOfDay") or "-"))
        return false
    end)
end

local function try(ar, what, fn)
    local ok, err = pcall(fn)
    say(ar, what .. ": " .. (ok and "done" or ("failed: " .. tostring(err))))
end

local function console(ar, cmd)
    local p = pc()
    local ksl = StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
    if not valid(p) or not valid(ksl) then return say(ar, "no PlayerController / KismetSystemLibrary") end
    try(ar, "console '" .. cmd .. "'", function() ksl:ExecuteConsoleCommand(p, cmd, p) end)
end

local function weather(ar, arg)
    local lib, p = StaticFindObject("/Script/DS.Default__EnvUtil"), pc()
    if not valid(lib) or not valid(p) then return say(ar, "EnvUtil or PlayerController not found") end
    if arg == "off" then
        try(ar, "EnvReleaseCheatCustomWeather", function() lib:EnvReleaseCheatCustomWeather(p) end)
    else
        local n = tonumber(arg)
        if not n then return say(ar, "usage: wcp weather <0-5|off>") end
        try(ar, "EnvForceCheatCustomWeather " .. n, function() lib:EnvForceCheatCustomWeather(p, n) end)
    end
end

local function time(ar, path, arg)
    if path == "off" then
        local m, s = envmgr(), sky()
        if valid(m) then try(ar, "SetUseCustomTime(false)", function() m:SetUseCustomTime(false) end) end
        if valid(s) then try(ar, "PlayTime = true", function() s.PlayTime = true end) end
        return
    end
    local t = tonumber(arg)
    if not t then return say(ar, "usage: wcp time <a|b|c|d> <value>  or  wcp time off") end
    if path == "a" then
        local m = envmgr()
        if not valid(m) then return say(ar, "no DsEnvironmentManager") end
        try(ar, "A: SetUseCustomTime(true), CustomEnvTime=" .. t, function()
            m:SetUseCustomTime(true)
            m.CustomEnvTime = t
        end)
    elseif path == "b" then
        local s = sky()
        if not valid(s) then return say(ar, "no DsNewSkyActor") end
        try(ar, "B: sky TimeOfDay=" .. t, function()
            s.PlayTime = false
            s.TimeOfDay = t
            s:UpdateSky()
        end)
    elseif path == "c" then
        local lib, p = StaticFindObject("/Script/DS.Default__DETUtil"), pc()
        if not valid(lib) or not valid(p) then return say(ar, "DETUtil or PlayerController not found") end
        try(ar, "C: ETSetWorldTimeInServer " .. t, function() lib:ETSetWorldTimeInServer(p, t, true) end)
    elseif path == "d" then
        console(ar, "DsSky_SetTime " .. arg)
        console(ar, "DsSky_TimeOfDay " .. arg)
    else
        say(ar, "unknown path " .. tostring(path))
    end
end

local hooked = {}
local HOOKS = {
    "/Script/DS.DETUtil:ETSetWorldTimeInServer",
    "/Script/DS.DETUtil:ETGetWorldTimeInServer",
    "/Script/DS.DsEnvironmentManager:SetUseCustomTime",
    "/Script/DS.DsNewSkyActor:UpdateSky",
    "/Script/DS.EnvUtil:EnvForceCustomWeather",
    "/Script/DS.EnvUtil:EnvForceCustomWeather_FromTrigger",
    "/Script/DS.EnvUtil:EnvReleaseCustomWeather",
    "/Script/DS.EnvUtil:EnvForceSetIndexWeather",
    "/Script/DS.EnvUtil:EnvBeginTrigger",
    "/Script/DS.EnvUtil:EnvEndTrigger",
    "/Script/DSClient.DLayerPanelIngameMain:OnReleasedMainMenuButton",
    "/Script/DSClient.DLayerPanelIngameMain:OnReleasedCloseMainMenuButton",
    "/Script/DSClient.DLayerPanelIngameMain:OnReleasedOptionButton",
    "/Script/DSClient.DLayerPanelIngameMain:OnReleasedExitButton",
    "/Script/DSClient.DLayerPanelIngameMain:OnMenuFadeIn",
    "/Script/DSClient.DMainMenuButtonUserWidget:OnReleasedEvent",
}
local function hook(ar)
    for _, path in ipairs(HOOKS) do
        if not hooked[path] then
            local ok, err = pcall(function()
                RegisterHook(path, function(ctx)
                    local who = "?"
                    pcall(function() who = ctx:get():GetFullName() end)
                    log("call " .. path:match("[^.]+$") .. " on " .. who)
                end)
            end)
            hooked[path] = ok
            say(ar, (ok and "hooked " or "could not hook ") .. path .. (ok and "" or (" (" .. tostring(err) .. ")")))
        end
    end
end

local function cname(w)
    local ok, n = pcall(function() return w:GetClass():GetFName():ToString() end)
    return ok and n or "?"
end
local function wname(w)
    local ok, n = pcall(function() return w:GetFName():ToString() end)
    return ok and n or "?"
end

local function children(ar, panel, indent)
    local ok, n = pcall(function() return panel:GetChildrenCount() end)
    if not ok then return end
    for i = 0, n - 1 do
        local c = panel:GetChildAt(i)
        if valid(c) then say(ar, indent .. "[" .. i .. "] " .. wname(c) .. " : " .. cname(c)) end
    end
end

local function menu(ar)
    local layers = FindAllOf("DLayerPanelIngameMain") or {}
    local n = 0
    for _, l in ipairs(layers) do
        if valid(l) and not string.find(l:GetFullName(), "Default__", 1, true) then
            n = n + 1
            say(ar, "layer " .. l:GetFullName() .. " visible=" .. tostring(l:IsVisible()) ..
                " inViewport=" .. tostring(l:IsInViewport()))
            for _, b in ipairs({ "OptionBtn", "ExitBtn", "HelpBtn" }) do
                local w = l[b]
                if valid(w) then
                    say(ar, " " .. b .. " = " .. wname(w) .. " : " .. cname(w) .. " type=" .. get(w, "ButtonType") ..
                        " text=" .. (valid(w.ButtonText) and get(w.ButtonText, "Text") or "?"))
                    local p, depth = w:GetParent(), 0
                    while valid(p) and depth < 6 do
                        say(ar, "  parent " .. depth .. ": " .. wname(p) .. " : " .. cname(p))
                        if depth == 0 then children(ar, p, "    ") end
                        p, depth = p:GetParent(), depth + 1
                    end
                end
            end
            local list = l.MainMenuWidgetList
            local ok, cnt = pcall(function() return #list end)
            say(ar, " MainMenuWidgetList: " .. (ok and cnt or "?") .. " entries")
            if ok then
                for i = 1, cnt do
                    local w = list[i]
                    if valid(w) then say(ar, "  " .. i .. " " .. wname(w) .. " type=" .. get(w, "ButtonType")) end
                end
            end
        end
    end
    if n == 0 then say(ar, "no DLayerPanelIngameMain: open the ESC menu once, then try again") end
end

------------------------------------------------------------------------------------------- custom weather presets
-- The developer cheat only knows four presets. The game has more (Overcast, DarkMood, ...): pairs of EnvData_* and
-- FxData_* assets, referenced from section assets (SectionData_*), whose DataList holds ready-made
-- FDsEnvGroupAssetData entries. These commands try to force one through EnvUtil:EnvForceCustomWeather.

local DA = "/Game/Design/DsEnvironment/DsSky/Data/DataAsset/World_01_main_WP/World/"
local SECTIONS = { "World_01_main_WP_Default", "World_02_main_WP_Default", "DarkMood_Trigger", "PV_DarkMood",
    "Fog_Trigger", "SoftRain_Trigger", "HeavyRain_Trigger", "DarkFog_Trigger", "VFog_Trigger", "EventBattle_Trigger",
    "Ghoul_HeavyFog_Trigger", "World_01_main_WP_Trigger_01" }

local function load(path)
    local o = StaticFindObject(path)
    if not valid(o) then pcall(function() LoadAsset(path) end); o = StaticFindObject(path) end
    return valid(o) and o or nil
end
local function asset_path(folder, name) return DA .. folder .. name .. "." .. name end

local function section(name)
    return load(asset_path("Section/", name)) or load(asset_path("Section/", "SectionData_" .. name))
end

-- a soft object pointer as text, whatever UE4SS hands us
local function soft(v)
    local out = "?"
    pcall(function()
        if v == nil then out = "nil" return end
        for _, m in ipairs({ "ToString", "GetAssetPathName", "GetLongPackageName" }) do
            local ok, s = pcall(function() return v[m](v) end)
            if ok and s ~= nil then
                local ok2, s2 = pcall(function() return s:ToString() end)
                out = ok2 and s2 or tostring(s)
                return
            end
        end
        out = tostring(v)
    end)
    return out
end

local function entries(sec)
    local list = {}
    pcall(function()
        sec.DataList:ForEach(function(i, e) list[#list + 1] = e:get() end)
    end)
    return list
end

local function sections(ar)
    for _, n in ipairs(SECTIONS) do
        local sec = section("SectionData_" .. n)
        if not sec then say(ar, n .. ": not found")
        else
            local list = entries(sec)
            say(ar, n .. ": " .. #list .. " entries, preset " .. get(sec, "WeatherPreset"))
            for i, e in ipairs(list) do
                local d = e.Data
                say(ar, string.format("  [%d] weight %s type %s key %s | env %s (%s) | fx %s (%s)", i, get(e, "Weight"),
                    get(e, "TargetType"), get(e, "TargetKey"), soft(d.EnvData), get(d, "EnvDataCache"),
                    soft(d.EnvFxData), get(d, "EnvFxDataCache")))
            end
        end
    end
end

local function envutil() return StaticFindObject("/Script/DS.Default__EnvUtil") end

-- mode s: pass the struct as UE4SS gives it; mode t: copy its fields into a table
local function force_entry(ar, name, idx, mode)
    local sec = section("SectionData_" .. tostring(name))
    if not sec then return say(ar, "section " .. tostring(name) .. " not found") end
    local e = entries(sec)[tonumber(idx) or 1]
    if not e then return say(ar, "no entry " .. tostring(idx)) end
    local d, lib, p = e.Data, envutil(), pc()
    -- make sure the assets are loaded and the caches filled
    pcall(function()
        if not valid(d.EnvDataCache) then d.EnvDataCache = load(soft(d.EnvData)) end
        if not valid(d.EnvFxDataCache) then d.EnvFxDataCache = load(soft(d.EnvFxData)) end
    end)
    say(ar, "entry: env " .. soft(d.EnvData) .. " cache " .. get(d, "EnvDataCache") .. " | fx " .. soft(d.EnvFxData) ..
        " cache " .. get(d, "EnvFxDataCache"))
    if mode == "t" then
        local t = { AddWindMin = d.AddWindMin, AddWindMax = d.AddWindMax, EnvData = d.EnvData, EnvFxData = d.EnvFxData,
                    EnvDataCache = d.EnvDataCache, EnvFxDataCache = d.EnvFxDataCache }
        try(ar, "EnvForceCustomWeather (table)", function() lib:EnvForceCustomWeather(p, t, true) end)
    else
        try(ar, "EnvForceCustomWeather (struct)", function() lib:EnvForceCustomWeather(p, d, true) end)
    end
end

-- an EnvData / FxData pair by asset name; only the caches are filled
local function force_pair(ar, env, fx)
    local function find(name)
        if not name or name == "-" then return nil end
        for _, f in ipairs({ "Weather/", "Default/", "Ci/", "" }) do
            local o = load(asset_path(f, name))
            if o then return o end
        end
        return nil
    end
    local e, f = find(env), find(fx)
    say(ar, "env " .. tostring(env) .. " -> " .. (e and e:GetFullName() or "not found") .. " | fx " .. tostring(fx) ..
        " -> " .. (f and f:GetFullName() or "not found"))
    local t = { AddWindMin = 0.0, AddWindMax = 0.0, EnvDataCache = e, EnvFxDataCache = f }
    try(ar, "EnvForceCustomWeather (caches only)", function() envutil():EnvForceCustomWeather(pc(), t, true) end)
end

local function release(ar)
    local lib, p = envutil(), pc()
    local m = envmgr()
    if valid(m) then
        say(ar, "ForceCustomWeather actor: " .. get(m, "ForceCustomWeather") .. ", UseCustomData " .. get(m, "UseCustomData"))
        pcall(function() if valid(m.ForceCustomWeather) then m.ForceCustomWeather:DisableWeather() end end)
    end
    try(ar, "EnvReleaseCustomWeather(0, quick)", function() lib:EnvReleaseCustomWeather(p, 0, true) end)
    try(ar, "EnvReleaseCheatCustomWeather", function() lib:EnvReleaseCheatCustomWeather(p) end)
end

RegisterConsoleCommandHandler("wcp", function(full, params, ar)
    local c = params and params[1] or ""
    -- console commands already run on the game thread; don't defer (ar must not outlive this call)
    do
        if c == "state" then state(ar)
        elseif c == "watch" then watch(ar)
        elseif c == "weather" then weather(ar, params[2])
        elseif c == "time" then time(ar, params[2], params[3])
        elseif c == "speed" then
            local s, x = sky(), tonumber(params[2])
            if valid(s) and x then try(ar, "TimeSpeed=" .. x, function() s.TimeSpeed = x end) end
        elseif c == "cmd" then
            local rest = {}
            for i = 2, #params do rest[#rest + 1] = params[i] end
            console(ar, table.concat(rest, " "))
        elseif c == "hook" then hook(ar)
        elseif c == "menu" then menu(ar)
        elseif c == "sections" then sections(ar)
        elseif c == "force" then force_entry(ar, params[2], params[3], params[4])
        elseif c == "pair" then force_pair(ar, params[2], params[3])
        elseif c == "release" then release(ar)
        else say(ar, "wcp state | watch | weather <0-5|off> | time <a|b|c|d> <t> | time off | speed <x> | cmd <text> | hook | menu" ..
                     " | sections | force <section> <n> [s|t] | pair <EnvData_x|-> <FxData_x|-> | release")
        end
    end
    return true
end)

log("loaded; type 'wcp' in the UE4SS console")
