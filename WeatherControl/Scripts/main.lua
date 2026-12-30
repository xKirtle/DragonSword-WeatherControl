-- WeatherControl: pick the weather and the time of day from a panel in the ESC menu (bottom right), styled like
-- the menu's own rows: the same dark rounded background, separators and icon-over-label items.
--
--   < Natural | Sunny | Fog | Rain | Heavy Rain | Overcast | Dark Mood      one item per weather, radio style: the
--                                                                          picked one's icon stays gold
--         < -1 hour |  09:35  | +1 hour | Pause                            the clock: an hour back / forward, and
--                                                                          freeze / unfreeze it
-- The icons are PNGs next to this script (../icons, drawn by tools/icons/draw_icons.py), loaded at run time with
-- KismetRenderingLibrary:ImportFileAsTexture2D and kept alive like the presets.
--
-- How (see FINDINGS.md):
--  * weather: /Script/DS.EnvUtil:EnvForceCheatCustomWeather(pc, EWeatherType), EnvReleaseCheatCustomWeather(pc)
--    to give it back to the game ("Natural"); the presets the cheat lacks through EnvForceCustomWeather.
--  * time: /Script/DS.DETUtil:ETSetWorldTimeInServer(pc, seconds, play), the call quests use: it sets the clock
--    of the built-in server, so the sky and everything else follow. Seconds of the day, 0..86400. The current
--    time is read from DGameSingleton.TimeOfDay.
--  * the panel: built once per ESC menu (DLayerPanelIngameMain) and added to the menu's CanvasPanel_5, anchored
--    bottom right, so it shows and hides with the menu; nothing is polled. Each item is the menu's own item widget
--    (DUWG_MainMenuList_Item_C) for the looks, with the game's standard button (DUWG_ButtonCommon_C) laid over it,
--    invisible, for the click: the menu item's own click closes the menu. The row background and separators are
--    copies of the menu's (same brushes). Clicks come through DButtonCommon:OnButtonReleased, hover through
--    OnButtonHovered / OnButtonUnHovered.
local CONFIG = {
    MARGIN_X = 60,          -- the simple fallback panel: distance from the right edge
    MARGIN_Y = 90,          -- distance of both rows from the bottom edge of the menu (puts them as far below the
                            -- menu's lower rows as those are below the upper ones)
    TAIL = 220,             -- empty space at each row's outer end, where its background fades out
    EDGE = 160,             -- how much of that runs past the screen edge: the items end TAIL - EDGE from the edge
                            -- and the fade continues off screen, like the menu's own rows
    ITEM_W = 150,           -- width of one item (the menu's are about this wide)
    TIME_W = 200,           -- width of the clock
    TIME_SIZE = 44,         -- font size of the clock
    TIME_GAP = 0,           -- space between the clock and its "Time" label
    TIME_STEP = 3600,       -- seconds per arrow click (1 hour)
    -- the simple fallback panel (used if the menu-style one can't be built)
    ARROW_W = 64, ROW_H = 60, ICON = 40, CAPTION_SIZE = 20,
}

local WEATHERS = {
    { name = "Natural", icon = "Game" },     -- the game's own weather
    { name = "Sunny", icon = "Sunny", type = 0 },
    { name = "Fog", icon = "Fog", type = 1 },
    { name = "Rain", icon = "Rain", type = 2 },
    { name = "Heavy Rain", icon = "HeavyRain", type = 3 },
    -- presets the cheat doesn't offer: an EnvData (sky, light, fog) + FxData (particles, sound, wet ground) pair,
    -- forced with EnvForceCustomWeather (only the struct's cache pointers filled; see FINDINGS.md)
    { name = "Overcast", icon = "Overcast", env = "Default/EnvData_World_01_OverCast", fx = "Weather/FxData_World_01_main_WP_OverCast" },
    { name = "Dark Mood", icon = "DarkMood", env = "Weather/EnvData_DarkMood", fx = "Weather/FxData_World_01_main_WP_DarkMood" },
    -- no Snow: the cheat only knows 0-3 ("World 01" default / fog / soft rain / heavy rain; anything else falls
    -- through to its default call), and the game has no snow weather data or snowfall effect at all (FINDINGS.md)
}
local DAY = 86400

local function log(s) print("[WeatherControl] " .. s .. "\n") end
local function valid(o)
    local ok, r = pcall(function() return o ~= nil and o:IsValid() and not string.find(o:GetFullName(), "Default__", 1, true) end)
    return ok and r
end
-- Default objects are what we call library functions on, so they get their own check.
local function valid_lib(o)
    local ok, r = pcall(function() return o ~= nil and o:IsValid() end)
    return ok and r
end
local function cname(w) local n = "?"; pcall(function() n = w:GetClass():GetFName():ToString() end); return n end
local function wname(w) local n = "?"; pcall(function() n = w:GetFName():ToString() end); return n end

------------------------------------------------------------------------------------------------------------ state

local state = {
    weather = 1,        -- index into WEATHERS; 1 = the game's own
    frozen = false,
    target = nil,       -- the time we last set while the menu is open (the clock is paused there)
}

local function pc() return FindFirstOf("PlayerController") end
local panel                  -- the ESC menu panel (declared early: used before build() below)

local function singleton()
    for _, o in ipairs(FindAllOf("DGameSingleton") or {}) do
        if valid(o) then return o end
    end
    return nil
end

local function now()
    local s = singleton()
    local ok, t = pcall(function() return s.TimeOfDay end)
    if ok and type(t) == "number" then return t end
    return nil
end

local function hhmm(t)
    if not t then return "--:--" end
    t = math.floor(t) % DAY
    return string.format("%02d:%02d", t // 3600, (t % 3600) // 60)
end

local PRESETS = "/Game/Design/DsEnvironment/DsSky/Data/DataAsset/World_01_main_WP/World/"

-- Keep an asset alive for the whole session. The presets are loaded here and handed to the game only through the
-- struct's cache pointers, so nothing the garbage collector sees owns them: a collection freed a preset's curves
-- while the sky was still blending from it, and the game crashed reading freed memory (17 Dec 2026, see
-- FINDINGS.md). UGameInstance.ReferencedObjects is the engine's own keep-alive list. Returns false if the asset
-- could not be added, and the preset is then not used.
local function keep_alive(o)
    local ok, res = pcall(function()
        local gi = nil
        for _, g in ipairs(FindAllOf("GameInstance") or {}) do
            if valid(g) then gi = g; break end
        end
        if not gi then error("no GameInstance") end
        local arr = gi.ReferencedObjects
        local addr = o:GetAddress()
        local n = arr:GetArrayNum()
        for i = 1, n do
            local e = arr[i]
            if e and e:IsValid() and e:GetAddress() == addr then return true end   -- already kept (e.g. after a reload)
        end
        arr[n + 1] = o   -- UE4SS grows a TArray when writing one past its end
        local m = arr:GetArrayNum()
        local last = m >= n + 1 and arr[n + 1] or nil
        if not (last and last:IsValid() and last:GetAddress() == addr) then
            error("ReferencedObjects did not take it (" .. n .. " -> " .. m .. " entries)")
        end
        log("keeping " .. o:GetFName():ToString() .. " alive (GameInstance.ReferencedObjects: " .. m .. " entries)")
        return true
    end)
    if not ok then log("could not keep " .. tostring(o and o:GetFullName()) .. " alive: " .. tostring(res)) end
    return ok and res == true
end

local function load_preset(rel)
    local name = rel:match("[^/]+$")
    local path = PRESETS .. rel .. "." .. name
    local o = StaticFindObject(path)
    if not valid(o) then pcall(function() LoadAsset(path) end); o = StaticFindObject(path) end
    if not valid(o) then return nil end
    if not keep_alive(o) then return nil end
    return o
end

-- The icon textures, imported once per session from the PNGs next to this script.
local ICON_DIR = (function()
    local ok, src = pcall(function() return debug.getinfo(1, "S").source end)
    if not ok then return "ue4ss\\Mods\\WeatherControl\\icons\\" end   -- relative to the game's Win64 folder
    src = src:gsub("^@", "")
    return (src:match("^(.*)[/\\]Scripts[/\\][^/\\]+$") or ".") .. "\\icons\\"
end)()
local textures = {}
local function icon(name)
    local t = textures[name]
    if valid(t) then return t end
    local lib = StaticFindObject("/Script/Engine.Default__KismetRenderingLibrary")
    local path = ICON_DIR .. "T_WC_" .. name .. ".png"
    local ok, res = pcall(function() return lib:ImportFileAsTexture2D(pc(), path) end)
    if not (ok and valid(res)) then
        log("icon " .. path .. ": " .. (ok and "not loaded" or tostring(res)))
        return nil
    end
    if not keep_alive(res) then return nil end
    textures[name] = res
    return res
end

local function envmgr()
    for _, o in ipairs(FindAllOf("DsEnvironmentManager") or {}) do
        if valid(o) then return o end
    end
    return nil
end

-- what the environment manager says it is doing (to learn which release clears a custom preset)
local function env_flags()
    local m = envmgr()
    if not m then return "no manager" end
    local f = {}
    for _, k in ipairs({ "UseCustomData", "UseCustomCheatData" }) do
        local ok, v = pcall(function() return m[k] end)
        f[#f + 1] = k .. "=" .. (ok and tostring(v) or "?")
    end
    return table.concat(f, " ")
end

local custom_on = false   -- a custom preset (not the cheat) is forced

-- The ESC menu pauses the game (since the 2026-12 update) through the game's own pause (not the engine's): the
-- built-in server stops, and weather and time only reach the screen once it runs again. TEST: log the pause, and
-- after a change made while paused, let the game run for a moment so the change comes through.
-- The ESC menu stops the world from ticking (since the 2026-12 update; not the engine's pause, which stays off).
-- A weather or time change is worked out in the environment manager's tick, so it would only show once the menu
-- closes. After a change made with the menu open, the native part runs just the manager's own tick for a few
-- simulated seconds; the rest of the world stays frozen.
local ENV_TICK_DT, ENV_TICK_N = 1 / 30, 90

local function env_wake()
    if not (WCN_TickActor and panel and panel.layer and valid(panel.layer)) then return end
    local open = false
    pcall(function() open = panel.layer:IsVisible() end)
    if not open then return end
    for _, m in ipairs(FindAllOf("DsEnvironmentManager") or {}) do
        if valid(m) then
            local ok, r = pcall(WCN_TickActor, m:GetAddress(), ENV_TICK_DT, ENV_TICK_N)
            if not (ok and r == "ok") then log("environment tick: " .. tostring(r)) end
        end
    end
end

local function apply_weather()
    local lib, p = StaticFindObject("/Script/DS.Default__EnvUtil"), pc()
    if not (valid_lib(lib) and valid(p)) then return log("weather: EnvUtil or PlayerController not found") end
    local w = WEATHERS[state.weather]
    local ok, err = pcall(function()
        -- leave whichever kind of forcing was on before
        if custom_on then
            lib:EnvReleaseCustomWeather(p, 0, true)
            custom_on = false
        end
        if w.env then
            lib:EnvReleaseCheatCustomWeather(p)
            local e, f = load_preset(w.env), w.fx and load_preset(w.fx) or nil
            if not e then error("preset " .. w.env .. " not found") end
            lib:EnvForceCustomWeather(p, { AddWindMin = 0.0, AddWindMax = 0.0, EnvDataCache = e, EnvFxDataCache = f }, true)
            custom_on = true
        elseif w.type then
            lib:EnvForceCheatCustomWeather(p, w.type)
        else
            lib:EnvReleaseCheatCustomWeather(p)
        end
    end)
    log("weather " .. w.name .. ": " .. (ok and "set" or tostring(err)) .. " (" .. env_flags() .. ")")
    pcall(env_wake)
end

local function set_time(t)
    local lib, p = StaticFindObject("/Script/DS.Default__DETUtil"), pc()
    if not (valid_lib(lib) and valid(p)) then return log("time: DETUtil or PlayerController not found") end
    t = math.floor(t) % DAY
    local ok, err = pcall(function() lib:ETSetWorldTimeInServer(p, t + 0.0, not state.frozen) end)
    if ok then state.target = t end
    log("time " .. hhmm(t) .. (state.frozen and " (frozen)" or "") .. ": " .. (ok and "set" or tostring(err)))
    pcall(env_wake)
end

------------------------------------------------------------------------------------------------------ saved choices

-- settings.txt next to Scripts/: the weather (by name) and, when the clock is frozen, the frozen time. A running
-- clock isn't saved: the game's own clock carries on. Restored after every map load (the game sets up its weather
-- and clock again then).
local SETTINGS = ICON_DIR:gsub("icons\\$", "") .. "settings.txt"

local function save()
    local t = state.frozen and (state.target or now()) or nil
    local ok, err = pcall(function()
        local f = assert(io.open(SETTINGS, "w"))
        f:write("weather=" .. WEATHERS[state.weather].name .. "\n")
        f:write("frozen=" .. tostring(state.frozen) .. "\n")
        if t then f:write("time=" .. tostring(math.floor(t)) .. "\n") end
        f:close()
    end)
    if not ok then log("could not save " .. SETTINGS .. ": " .. tostring(err)) end
end

local saved_time = nil   -- the frozen time from settings.txt, applied once the world is up
local function load_settings()
    local f = io.open(SETTINGS, "r")
    if not f then return end
    for line in f:lines() do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k == "weather" then
            for i, w in ipairs(WEATHERS) do if w.name == v then state.weather = i end end
        elseif k == "frozen" then
            state.frozen = (v == "true")
        elseif k == "time" then
            saved_time = tonumber(v)
        end
    end
    f:close()
    if not state.frozen then saved_time = nil end
    log("saved choices: " .. WEATHERS[state.weather].name ..
        (state.frozen and saved_time and (", clock frozen at " .. hhmm(saved_time)) or ""))
end
load_settings()

-- After a map load: put the saved weather and frozen clock back once the player is in the world. A few seconds'
-- wait lets the game set up its own weather and clock first (they would overwrite ours).
local RESTORE_DELAY_MS = 3000
local function restore()
    if state.weather == 1 and not state.frozen then return end
    if not singleton() then return end   -- not in the game world (title screen)
    custom_on = false                    -- a new world: nothing of ours is forced there yet
    if state.weather ~= 1 then apply_weather() end
    if state.frozen then
        local t = state.target or saved_time or now()
        if t then set_time(t) end
    end
end
pcall(RegisterHook, "/Script/Engine.PlayerController:ClientRestart", function()
    ExecuteInGameThreadWithDelay(RESTORE_DELAY_MS, function()
        ExecuteInGameThread(function()
            local ok, err = pcall(restore)
            if not ok then log("restore: " .. tostring(err)) end
        end)
    end)
end)

------------------------------------------------------------------------------------------------------------ panel

panel = nil                  -- see build()
local button_class = nil

-- DUWG_ButtonCommon_C, the game's standard button (Auto Clear uses it too).
local PANEL_NAME = "WeatherControlPanel"
local BUTTON_CLASS = "/Game/UI/Widget/CustomWidget/DUWG_ButtonCommon.DUWG_ButtonCommon_C"
local function find_button_class()
    if valid_lib(button_class) then return button_class end
    local c = StaticFindObject(BUTTON_CLASS)
    if not valid_lib(c) then pcall(function() LoadAsset(BUTTON_CLASS); c = StaticFindObject(BUTTON_CLASS) end) end
    if valid_lib(c) then button_class = c; return c end
    local inst = FindFirstOf("DUWG_ButtonCommon_C")
    if valid(inst) then button_class = inst:GetClass(); return button_class end
    return nil
end

local function construct(class_path, outer)
    return StaticConstructObject(StaticFindObject(class_path), outer)
end

local function set_label(w, s)
    for _, field in ipairs({ "ContentText", "OnlyText" }) do
        pcall(function() w[field]:SetText(FText(s)) end)
    end
end

local function create(class)
    local p = pc()
    local w = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary"):Create(p, class, p)
    if not valid(w) then error("could not create " .. tostring(class and class:GetFullName())) end
    return w
end

local function lin(c) return { R = c.R, G = c.G, B = c.B, A = c.A } end
local function fcolor_lin(c, alpha)   -- FColor (0..255) -> FLinearColor (sRGB-ish, good enough for white)
    return { R = c.R / 255, G = c.G / 255, B = c.B / 255, A = (c.A / 255) * (alpha or 1) }
end
local VIS, COLLAPSED, HIDDEN, HIT_TEST_INVISIBLE, SELF_HIT_TEST_INVISIBLE = 0, 1, 2, 3, 4   -- ESlateVisibility
local FILL, LEFT, CENTER, RIGHT = 0, 1, 2, 3                                               -- alignments

-- Copy an Image's look (brush, colour, opacity) onto another Image. SetBrush with the brush struct first; if that
-- doesn't take, field by field.
local function copy_image(dst, src)
    local function same_res()
        local ok, r = pcall(function()
            return dst.Brush.ResourceObject:GetAddress() == src.Brush.ResourceObject:GetAddress()
        end)
        return ok and r
    end
    pcall(function() dst:SetBrush(src.Brush) end)
    if not same_res() then
        local b, d = src.Brush, dst.Brush
        for _, f in ipairs({ "DrawAs", "Tiling", "Mirroring", "ImageType" }) do pcall(function() d[f] = b[f] end) end
        pcall(function() d.ImageSize.X = b.ImageSize.X; d.ImageSize.Y = b.ImageSize.Y end)
        for _, f in ipairs({ "Left", "Top", "Right", "Bottom" }) do pcall(function() d.Margin[f] = b.Margin[f] end) end
        pcall(function()
            local sc, dc = b.TintColor.SpecifiedColor, d.TintColor.SpecifiedColor
            dc.R, dc.G, dc.B, dc.A = sc.R, sc.G, sc.B, sc.A
            d.TintColor.ColorUseRule = b.TintColor.ColorUseRule
        end)
        pcall(function()
            local so, dO = b.OutlineSettings, d.OutlineSettings
            for _, f in ipairs({ "X", "Y", "Z", "W" }) do dO.CornerRadii[f] = so.CornerRadii[f] end
            dO.RoundingType = so.RoundingType
            dO.Width = so.Width
            local sc, dc = so.Color.SpecifiedColor, dO.Color.SpecifiedColor
            dc.R, dc.G, dc.B, dc.A = sc.R, sc.G, sc.B, sc.A
            dO.bUseBrushTransparency = so.bUseBrushTransparency
        end)
        pcall(function() d.ResourceObject = b.ResourceObject end)
    end
    pcall(function() dst:SetColorAndOpacity(lin(src.ColorAndOpacity)) end)
    pcall(function() dst:SetRenderOpacity(src:GetRenderOpacity()) end)
    return same_res()
end

local function copy_padding(dst_slot, src_slot)
    pcall(function()
        local m = src_slot.Padding
        dst_slot:SetPadding({ Left = m.Left, Top = m.Top, Right = m.Right, Bottom = m.Bottom })
    end)
end
local function copy_align(dst_slot, src_slot)
    pcall(function() dst_slot:SetHorizontalAlignment(src_slot.HorizontalAlignment) end)
    pcall(function() dst_slot:SetVerticalAlignment(src_slot.VerticalAlignment) end)
end

-- A text in the game's font (copied from a text block of the menu).
local function make_text(tree, font_from, size)
    local t = construct("/Script/UMG.TextBlock", tree)
    pcall(function()
        local f = font_from.Font
        t:SetFont({ FontObject = f.FontObject, TypefaceFontName = f.TypefaceFontName, Size = size or f.Size,
                    LetterSpacing = 0, SkewAmount = 0.0, bForceMonospaced = false, MonospacedWidth = 1.0 })
    end)
    pcall(function() t:SetJustification(1) end)   -- ETextJustify::Center
    pcall(function() t:SetShadowOffset({ X = 1.0, Y = 1.0 }) end)
    pcall(function() t:SetShadowColorAndOpacity({ R = 0.0, G = 0.0, B = 0.0, A = 0.6 }) end)
    return t
end

------------------------------------------------------------------------------------------------ refresh / actions

-- Hover is the menu item's own: our button's hover calls the item's OnHoveredButton / OnUnHoveredButton, which
-- play the menu's hover sound and the item's Selected animation (it grows the icon and label and fades the gold
-- icon, Icon_1 / Icon_2, in over the white one, Icon). Our textures are in those images (cell_content); the
-- item's type has no icons of its own in the menu, so its hover code leaves them alone (make_cell) and the gold
-- swap of Icon is ours (cell_icon).
local GOLD = { R = 0.98, G = 0.86, B = 0.45, A = 1.0 }

-- The label's colour: the menu's hover colour while hovered or picked, its normal one otherwise. (The item's own
-- hover code only sets it for the menu's own button types.)
local function cell_look(c)
    if not c.item then return end
    local t = panel.template
    pcall(function()
        c.item.ButtonText:SetColorAndOpacity({
            SpecifiedColor = fcolor_lin((c.hovered or c.on) and t.hover_text or t.text_color), ColorUseRule = 0 })
    end)
end

-- The gold itself: for the menu's own items the hover code swaps Icon's texture to the type's gold one (from the
-- menu's icon table, which our items are kept out of), so we swap it here.
-- Put a texture on one of an item's icon images, square: the images are sized for the menu's 110x92 icons, and
-- the item sets that size again when it is first shown, so the square size goes on every time a texture does.
local function set_icon(img, tex)   -- (UE5's UImage has no SetBrushSize: SetDesiredSizeOverride)
    img:SetBrushFromTexture(tex, false)
    local side = 92
    pcall(function() local sz = img.Brush.ImageSize; side = math.min(sz.X, sz.Y) end)
    local ok, err = pcall(function() img:SetDesiredSizeOverride({ X = side, Y = side }) end)
    pcall(function() img.Slot:SetHorizontalAlignment(CENTER) end)
    pcall(function() img.Slot:SetVerticalAlignment(CENTER) end)
    if not panel.square_logged then
        panel.square_logged = true
        log("icons drawn at " .. side .. "x" .. side .. (ok and "" or (": FAILED, " .. tostring(err))))
    end
end

-- The picked weather stays gold too.
local function cell_icon(c)
    local name = type(c.icon) == "function" and c.icon() or c.icon
    local tex = name and ((c.hovered or c.on) and icon(name .. "_ON") or icon(name))
    if tex then pcall(set_icon, c.item.Icon, tex) end
end

-- Our icons are square; the item's icon images are sized for the menu's (not quite square) textures. Each image is
-- given a square brush of the menu icon's height and centred in its slot instead of stretched over it.
local square_logged = false
local function square_icons(item)
    local info = {}
    for _, f in ipairs({ "Icon", "Icon_1", "Icon_2" }) do
        pcall(function()
            local img = item[f]
            local sz = img.Brush.ImageSize
            local side = math.min(sz.X, sz.Y)
            info[#info + 1] = f .. " " .. tostring(sz.X) .. "x" .. tostring(sz.Y) .. " in " .. cname(img.Slot)
            img:SetDesiredSizeOverride({ X = side, Y = side })
            pcall(function() img.Slot:SetHorizontalAlignment(CENTER) end)
            pcall(function() img.Slot:SetVerticalAlignment(CENTER) end)
        end)
    end
    if not square_logged then square_logged = true; log("item icons: " .. table.concat(info, ", ")) end
end

local function cell_hover(c, hovered)
    if not c.item then return end
    c.hovered = hovered
    cell_icon(c)
    cell_look(c)
    panel.calling = true   -- (our hooks on the item's hover ignore this call)
    local ok, err = pcall(function()
        if hovered then c.item:OnHoveredButton() else c.item:OnUnHoveredButton() end
    end)
    panel.calling = false
    if not ok and not panel.hover_error then
        panel.hover_error = true
        log("item hover: " .. tostring(err))
    end
end

local function cell_content(c)
    if not c.item then return end
    local name = type(c.icon) == "function" and c.icon() or c.icon
    local label = type(c.label) == "function" and c.label() or c.label
    local white, gold = name and icon(name), name and icon(name .. "_ON")
    for _, f in ipairs({ "Icon", "Icon_1", "Icon_2" }) do
        local tex = (f == "Icon") and white or (gold or white)
        if tex then pcall(set_icon, c.item[f], tex) end
    end
    pcall(function() c.item.ButtonText:SetText(FText(label or "")) end)
    cell_icon(c)   -- keeps the gold if hovered (e.g. Pause -> Resume while the mouse is on it)
    pcall(function() c.item.RedDot:SetVisibility(COLLAPSED) end)
end

local function refresh_simple()
    for _, l in pairs(panel.labels) do pcall(set_label, l.widget, l.text) end
    pcall(function() panel.caption:SetText(FText(WEATHERS[state.weather].name)) end)
    pcall(set_label, panel.time_btn, hhmm(state.target or now()))
    for i, rec in ipairs(panel.weather) do
        pcall(function() rec.image:SetColorAndOpacity(i == state.weather and { R = 1, G = 1, B = 1, A = 1 }
                                                        or { R = 0.62, G = 0.64, B = 0.66, A = 0.55 }) end)
    end
    pcall(function() panel.freeze.image:SetBrushFromTexture(icon(state.frozen and "Frozen" or "Flowing"), false) end)
end

local function refresh()
    if not panel then return end
    if panel.simple then return refresh_simple() end
    for _, c in pairs(panel.items) do   -- panel.cells has two keys per item for the click and hover hooks
        if c.weather then c.on = (c.weather == state.weather) end
        cell_content(c)
        cell_look(c)
    end
    pcall(function() panel.clock:SetText(FText(hhmm(state.target or now()))) end)
end

local function pick_weather(i)
    if i == state.weather then return end
    state.weather = i
    apply_weather()
    save()
    refresh()
end

local function step_time(d)
    local t = state.target or now()
    if not t then return log("time: current time unknown") end
    -- snap to the hour, then step: 17:42 -> 18:00 forward, 17:00 back
    local h = d > 0 and (math.floor(t / CONFIG.TIME_STEP) + 1) or (math.ceil(t / CONFIG.TIME_STEP) - 1)
    set_time(h * CONFIG.TIME_STEP)
    save()
    refresh()
end

local function toggle_freeze()
    state.frozen = not state.frozen
    local t = state.target or now()
    if t then set_time(t) end
    save()
    refresh()
end

-------------------------------------------------------------------------------------------- the menu-style panel

-- What a row of the menu is made of, read from the Settings item's row: the row's Overlay, its HorizontalBox of
-- items, the background images beside it, a separator.
local function read_template(layer)
    local t = { option = layer.OptionBtn }
    t.hbox = t.option:GetParent()                   -- ButtonPanel_3 (HorizontalBox)
    t.group = t.hbox:GetParent()                    -- ButtonGroup4_ (Overlay)
    if cname(t.hbox) ~= "HorizontalBox" then error("Settings item is not in a HorizontalBox (" .. cname(t.hbox) .. ")") end
    local parts = {}
    for i = 0, t.group:GetChildrenCount() - 1 do
        local c = t.group:GetChildAt(i)
        parts[#parts + 1] = wname(c) .. ":" .. cname(c)
    end
    log("menu row " .. wname(t.group) .. " (" .. cname(t.group) .. "): " .. table.concat(parts, ", "))
    for i = 0, t.hbox:GetChildrenCount() - 1 do
        local c = t.hbox:GetChildAt(i)
        if cname(c) == "Image" then t.line = c; break end
    end
    -- which of the item's images show its icon (the ones holding a main-menu icon texture)
    t.icon_fields = {}
    for _, f in ipairs({ "Icon", "Icon_1", "Icon_2" }) do
        pcall(function()
            local img = t.option[f]
            local res = img.Brush.ResourceObject
            local n = valid_lib(res) and wname(res) or "-"
            local vis = img:GetVisibility()
            log("Settings item " .. f .. ": " .. n .. " (visibility " .. tostring(vis) .. ")")
            if string.find(n, "MainMenu", 1, true) and vis ~= COLLAPSED and vis ~= HIDDEN then
                t.icon_fields[#t.icon_fields + 1] = f
            end
        end)
    end
    if #t.icon_fields == 0 then t.icon_fields = { "Icon" } end
    local function fc(f)   -- copied out: don't keep pointing into the menu's item
        local ok, c = pcall(function() local v = t.option[f]; return { R = v.R, G = v.G, B = v.B, A = v.A } end)
        return ok and c or { R = 255, G = 255, B = 255, A = 255 }
    end
    t.icon_color, t.hover_icon = fc("NormalIconColorAndOpacity"), fc("HoverIconColorAndOpacity")
    t.text_color, t.hover_text = fc("NormalTextColorAndOpacity"), fc("HoverTextColorAndOpacity")
    t.item_class = t.option:GetClass()
    return t
end

-- Make the game button's clickable part (its inner DButton) cover the whole button: every widget from the DButton
-- up to the button's root is stretched over its parent (size boxes cleared, slots set to fill). Built for a fixed
-- size, it otherwise only reacted over part of the item. The chain is logged once.
local stretch_logged = false
local function stretch_button(btn)
    local chain = {}
    pcall(function()
        local w = btn.DButton
        for _ = 1, 10 do
            if not valid(w) then break end
            local cn = cname(w)
            chain[#chain + 1] = wname(w) .. ":" .. cn
            if cn == "SizeBox" then
                for _, f in ipairs({ "ClearWidthOverride", "ClearHeightOverride", "ClearMinDesiredWidth",
                                     "ClearMinDesiredHeight", "ClearMaxDesiredWidth", "ClearMaxDesiredHeight" }) do
                    pcall(function() w[f](w) end)
                end
            end
            local slot = nil
            pcall(function() slot = w.Slot end)
            if slot and slot:IsValid() then
                local sc = cname(slot)
                chain[#chain] = chain[#chain] .. " in " .. sc
                if sc == "CanvasPanelSlot" then
                    pcall(function()
                        slot:SetAnchors({ Minimum = { X = 0.0, Y = 0.0 }, Maximum = { X = 1.0, Y = 1.0 } })
                        slot:SetOffsets({ Left = 0.0, Top = 0.0, Right = 0.0, Bottom = 0.0 })
                        slot:SetAlignment({ X = 0.0, Y = 0.0 })
                    end)
                else
                    pcall(function() slot:SetHorizontalAlignment(FILL) end)
                    pcall(function() slot:SetVerticalAlignment(FILL) end)
                    pcall(function() slot:SetPadding({ Left = 0, Top = 0, Right = 0, Bottom = 0 }) end)
                    pcall(function() slot:SetSize({ SizeRule = 1, Value = 1.0 }) end)   -- box slots: fill
                end
            end
            local ok, parent = pcall(function() return w:GetParent() end)
            if not (ok and valid(parent)) then break end
            w = parent
        end
    end)
    if not stretch_logged then
        stretch_logged = true
        log("game button layout (inner to root): " .. table.concat(chain, " < "))
    end
end

-- Opacity alone leaves the common button's UI active. Collapse its content and the siblings
-- along the path to its root, keeping the DButton and all its containers available for input.
local function collapse_button_art(btn)
    local w, keep_addr = btn.DButton, nil
    for _ = 1, 10 do   -- same inner-to-root path as stretch_button
        if not valid(w) then break end
        for i = 0, w:GetChildrenCount() - 1 do
            local child = w:GetChildAt(i)
            if valid(child) and child:GetAddress() ~= keep_addr then child:SetVisibility(COLLAPSED) end
        end
        keep_addr = w:GetAddress()
        w = w:GetParent()
    end
end

-- One item: the menu's item widget (looks only) under an invisible game button (clicks and hover).
local function make_cell(tree, width, spec, action)
    local t = panel.template
    local item = create(t.item_class)
    -- the item reads these when it is built or clicked; give it the menu's, like the real ones have
    pcall(function() item.PanelMain = t.option.PanelMain end)
    pcall(function() item.LayerPanelIngameMain = t.option.LayerPanelIngameMain end)
    -- a button type the menu has no icons for, so the item's hover code leaves our icons alone (it would swap in
    -- the menu's own icon for that type)
    pcall(function()
        local has0 = false
        pcall(function() has0 = item.ButtonIconMap:Contains(0) end)
        item.ButtonType = has0 and 24 or 0
    end)
    item:SetVisibility(HIT_TEST_INVISIBLE)
    square_icons(item)

    -- the button is drawn fully transparent through a wrapper (its own animations may set its opacity)
    local btn = create(button_class)
    set_label(btn, "")
    stretch_button(btn)
    -- its own hover tick goes: the item plays the menu's hover sound (its click sound stays)
    pcall(function()
        local m = btn.DButton.EventSoundMap
        m:Remove(3)   -- DENM_TouchEventType::BTN_HOVERED
    end)
    local wrap = construct("/Script/UMG.SizeBox", tree)
    wrap:AddChild(btn)
    wrap:SetRenderOpacity(0.0)

    local ov = construct("/Script/UMG.Overlay", tree)
    local s1 = ov:AddChildToOverlay(item)
    s1:SetHorizontalAlignment(FILL); s1:SetVerticalAlignment(FILL)
    local c = { item = item, button = btn, icon = spec.icon, label = spec.label, weather = spec.weather }
    local s2 = ov:AddChildToOverlay(wrap)
    s2:SetHorizontalAlignment(FILL); s2:SetVerticalAlignment(FILL)

    local sb = construct("/Script/UMG.SizeBox", tree)
    sb:SetWidthOverride(width)
    sb:AddChild(ov)

    panel.cells[btn:GetAddress()] = c
    pcall(function() panel.cells[btn.DButton:GetAddress()] = c end)   -- its inner button, for hover
    panel.actions[btn:GetAddress()] = action
    c.action = action   -- (the controller's A presses it too)
    panel.items[item:GetAddress()] = c
    panel.order[#panel.order + 1] = item
    return sb, c
end

local function make_separator(tree)
    local t = panel.template
    if not t.line then return nil end
    local img = construct("/Script/UMG.Image", tree)
    copy_image(img, t.line)
    img:SetVisibility(HIT_TEST_INVISIBLE)
    return img
end

-- A row: the menu's background images, then a HorizontalBox of the given widgets with separators between them.
-- mirrored: for a row on the left side of the screen (its rounded end and diamond on the right).
local function mirror_padding(sl, mirrored)
    if not mirrored then return end
    pcall(function()
        local m = sl.Padding
        sl:SetPadding({ Left = m.Right, Top = m.Top, Right = m.Left, Bottom = m.Bottom })
    end)
    pcall(function()
        local a = sl.HorizontalAlignment
        if a == LEFT then sl:SetHorizontalAlignment(RIGHT) elseif a == RIGHT then sl:SetHorizontalAlignment(LEFT) end
    end)
end

local function make_row(tree, widgets, mirrored)
    local t = panel.template
    local ov = construct("/Script/UMG.Overlay", tree)
    for i = 0, t.group:GetChildrenCount() - 1 do
        local c = t.group:GetChildAt(i)
        -- the diamond: the flipped frame of the right-hand row already shows one, a copy of the menu's made it double
        local skip = (not mirrored) and string.find(wname(c), "Icon_Deco", 1, true) == 1
        if c:GetAddress() ~= t.hbox:GetAddress() and not skip then
            if cname(c) == "Image" then
                local img = construct("/Script/UMG.Image", tree)
                local ok = copy_image(img, c)
                img:SetVisibility(HIT_TEST_INVISIBLE)
                local sl = ov:AddChildToOverlay(img)
                copy_padding(sl, c.Slot); copy_align(sl, c.Slot)
                if mirrored then mirror_padding(sl, true) end
                -- the frame's texture has its rounded end on the right (as the menu's left-side rows show it); the
                -- menu flips it for its right-side rows. So: flipped on the right-hand row, as drawn on the left.
                if string.find(wname(c), "Frame", 1, true) == 1 and not mirrored then
                    local ok, err = pcall(function() img:SetRenderScale({ X = -1.0, Y = 1.0 }) end)
                    if not ok then log("row frame: could not flip it: " .. tostring(err)) end
                end
                -- the frame (rounded end on one side, open on the other): its rounded end at the row's inner end,
                -- running past the outer end. Box-drawn: stretched over the whole row; a plain image: pinned to
                -- the inner end (it is wider than our row; its own alignment ran it the wrong way).
                if string.find(wname(c), "Frame", 1, true) == 1 then
                    local info = "?"
                    pcall(function()
                        local b = c.Brush
                        info = "DrawAs " .. tostring(b.DrawAs) .. ", size " .. tostring(b.ImageSize.X) .. "x" ..
                               tostring(b.ImageSize.Y) .. ", margin " .. tostring(b.Margin.Left) .. "/" ..
                               tostring(b.Margin.Right) .. ", slot align " .. tostring(c.Slot.HorizontalAlignment)
                    end)
                    local box = false
                    pcall(function() box = (c.Brush.DrawAs == 1 or c.Brush.DrawAs == 2) end)   -- Box, Border
                    if box then sl:SetHorizontalAlignment(FILL)
                    else sl:SetHorizontalAlignment(mirrored and RIGHT or LEFT) end
                    if not panel.frame_logged then
                        panel.frame_logged = true
                        log("row frame " .. wname(c) .. ": " .. info .. (box and " -> stretched" or " -> pinned"))
                    end
                end
                if not ok then log("row background " .. wname(c) .. ": brush not copied") end
            else
                log("row background: skipped " .. wname(c) .. " (" .. cname(c) .. ")")
            end
        end
    end
    local h = construct("/Script/UMG.HorizontalBox", tree)
    local function spacer()
        local sp = construct("/Script/UMG.Spacer", tree)
        sp:SetSize({ X = CONFIG.TAIL, Y = 1.0 })
        h:AddChildToHorizontalBox(sp)
    end
    if mirrored then spacer() end
    for i, w in ipairs(widgets) do
        if i > 1 then
            local sep = make_separator(tree)
            if sep then
                local sl = h:AddChildToHorizontalBox(sep)
                pcall(function() copy_padding(sl, t.line.Slot); copy_align(sl, t.line.Slot) end)
            end
        end
        local sl = h:AddChildToHorizontalBox(w)
        pcall(function() sl:SetVerticalAlignment(CENTER) end)
    end
    if not mirrored then spacer() end
    local sl = ov:AddChildToOverlay(h)
    copy_padding(sl, t.hbox.Slot); copy_align(sl, t.hbox.Slot)
    mirror_padding(sl, mirrored)
    return ov
end

local function build_menu_style(layer, canvas, tree)
    panel.template = read_template(layer)
    panel.icon_fields = panel.template.icon_fields
    local W = CONFIG.ITEM_W

    local weather = {}
    for i, w in ipairs(WEATHERS) do
        weather[#weather + 1] = (make_cell(tree, W, { icon = w.icon, label = w.name, weather = i },
                                          function() pick_weather(i) end))
    end

    -- the clock, laid out like an item: the time where the icons are, "Time" on the labels' line
    local clock_box = construct("/Script/UMG.SizeBox", tree)
    clock_box:SetWidthOverride(CONFIG.TIME_W)
    local col = construct("/Script/UMG.VerticalBox", tree)
    panel.clock = make_text(tree, panel.template.option.ButtonText, CONFIG.TIME_SIZE)
    local cs = col:AddChildToVerticalBox(panel.clock)
    pcall(function() cs:SetHorizontalAlignment(CENTER) end)
    local cap = make_text(tree, panel.template.option.ButtonText, nil)
    pcall(function() cap:SetText(FText("Time")) end)
    pcall(function() cap:SetColorAndOpacity({ SpecifiedColor = fcolor_lin(panel.template.text_color), ColorUseRule = 0 }) end)
    local ls = col:AddChildToVerticalBox(cap)
    pcall(function() ls:SetHorizontalAlignment(CENTER) end)
    pcall(function() ls:SetPadding({ Left = 0, Top = CONFIG.TIME_GAP, Right = 0, Bottom = 0 }) end)
    clock_box:AddChild(col)
    local time = {
        (make_cell(tree, W, { icon = "Earlier", label = "-1 hour" }, function() step_time(-1) end)),
        clock_box,
        (make_cell(tree, W, { icon = "Later", label = "+1 hour" }, function() step_time(1) end)),
        (make_cell(tree, W, { icon = function() return state.frozen and "Flowing" or "Frozen" end,
                              label = function() return state.frozen and "Resume" or "Pause" end }, toggle_freeze)),
    }

    -- weather bottom left (mirrored), time bottom right, each against its screen edge
    panel.root:AddChildToVerticalBox(make_row(tree, weather, true))
    local right = panel.new_root()
    right:AddChildToVerticalBox(make_row(tree, time, false))
    panel.place(panel.root, 0.0, -CONFIG.EDGE)
    panel.place(right, 1.0, CONFIG.EDGE)
    panel.roots = { panel.root, right }

    -- Attaching the rows lets the game initialize (and reset) the buttons' contents first.
    for _, c in pairs(panel.items) do
        local ok, err = pcall(collapse_button_art, c.button)
        if not ok and not panel.collapse_error then
            panel.collapse_error = true
            log("could not collapse button artwork: " .. tostring(err))
        end
    end
end

------------------------------------------------------------------------------- the simple panel (fallback only)

local function build_simple(layer, canvas, tree)
    panel.simple, panel.labels, panel.weather = true, {}, {}
    local function button(label, width, action, icon_name)
        local b = create(button_class)
        panel.labels[b:GetAddress()] = { widget = b, text = label }
        panel.actions[b:GetAddress()] = action
        local sb = construct("/Script/UMG.SizeBox", tree)
        sb:SetWidthOverride(width); sb:SetHeightOverride(CONFIG.ROW_H)
        local rec = { button = b }
        if not icon_name then sb:AddChild(b); return sb, rec end
        local ov = construct("/Script/UMG.Overlay", tree)
        sb:AddChild(ov)
        local s0 = ov:AddChildToOverlay(b); s0:SetHorizontalAlignment(FILL); s0:SetVerticalAlignment(FILL)
        local tex = icon(icon_name)
        if tex then
            local isb = construct("/Script/UMG.SizeBox", tree)
            isb:SetWidthOverride(CONFIG.ICON); isb:SetHeightOverride(CONFIG.ICON)
            local img = construct("/Script/UMG.Image", tree)
            img:SetBrushFromTexture(tex, false)
            isb:AddChild(img); isb:SetVisibility(HIT_TEST_INVISIBLE)
            local s1 = ov:AddChildToOverlay(isb); s1:SetHorizontalAlignment(CENTER); s1:SetVerticalAlignment(CENTER)
            rec.image = img
        else
            panel.labels[b:GetAddress()].text = icon_name
        end
        return sb, rec
    end
    local function hbox(ws)
        local h = construct("/Script/UMG.HorizontalBox", tree)
        for _, w in ipairs(ws) do h:AddChildToHorizontalBox(w) end
        return h
    end
    local W, icons = CONFIG.ARROW_W, {}
    for i, w in ipairs(WEATHERS) do
        local sb, rec = button("", W, function() pick_weather(i) end, w.icon)
        icons[#icons + 1] = sb; panel.weather[i] = rec
    end
    panel.root:AddChildToVerticalBox(hbox(icons))
    local cap = construct("/Script/UMG.TextBlock", tree)
    pcall(function() cap:SetJustification(1) end)
    panel.caption = cap
    panel.root:AddChildToVerticalBox(cap)
    local l2 = button("<", W, function() step_time(-1) end)
    local m2, tb = button("", #WEATHERS * W - 3 * W, function() step_time(1) end)
    local r2 = button(">", W, function() step_time(1) end)
    local f, fr = button("", W, toggle_freeze, "Flowing")
    panel.root:AddChildToVerticalBox(hbox({ l2, m2, r2, f }))
    panel.time_btn, panel.freeze = tb.button, fr
end

---------------------------------------------------------------------------------------------------------- build

local function build(layer)
    local canvas = nil
    pcall(function()
        local w = layer.OptionBtn
        for _ = 1, 6 do
            w = w:GetParent()
            if not valid(w) then break end
            if cname(w) == "CanvasPanel" then canvas = w; break end
        end
    end)
    if not valid(canvas) then return log("ESC menu: no CanvasPanel above the Settings button; panel not added") end
    if not find_button_class() then return log("ESC menu: DUWG_ButtonCommon_C not loaded; panel not added") end

    -- a panel left by an earlier load of this script (UE4SS hot reload) goes first
    for i = canvas:GetChildrenCount() - 1, 0, -1 do
        local c = canvas:GetChildAt(i)
        if valid(c) and string.find(wname(c), PANEL_NAME, 1, true) == 1 then
            c:RemoveFromParent()
            log("removed an earlier panel (" .. wname(c) .. ")")
        end
    end

    local tree = layer.WidgetTree
    local function new_root()
        -- a unique name: an old panel may still exist until garbage collection
        return StaticConstructObject(StaticFindObject("/Script/UMG.VerticalBox"), tree,
            FName(PANEL_NAME .. "_" .. tostring(os.time()) .. "_" .. tostring(math.random(1000000))))
    end
    -- put a root in the canvas, anchored to the bottom left (side 0) or bottom right (side 1) corner
    local function place(root, side, x)
        local slot = canvas:AddChildToCanvas(root)
        slot:SetAnchors({ Minimum = { X = side, Y = 1.0 }, Maximum = { X = side, Y = 1.0 } })
        slot:SetAlignment({ X = side, Y = 1.0 })
        slot:SetPosition({ X = x, Y = -CONFIG.MARGIN_Y })
        slot:SetAutoSize(true)
        slot:SetZOrder(100)
    end
    local function fresh()
        return { layer = layer, canvas = canvas, actions = {}, cells = {}, items = {}, order = {}, root = new_root(),
                 new_root = new_root, place = place }
    end
    panel = fresh()
    local ok, err = pcall(build_menu_style, layer, canvas, tree)
    if not ok then
        log("menu-style panel failed (" .. tostring(err) .. "); using the simple one")
        for _, r in ipairs(panel.roots or { panel.root }) do pcall(function() r:RemoveFromParent() end) end
        panel = fresh()
        build_simple(layer, canvas, tree)
        place(panel.root, 1.0, -CONFIG.MARGIN_X)
    end
    log("panel added to the ESC menu (" .. wname(canvas) .. (panel.simple and ", simple" or "") .. ")")
end

-- Is our panel still in this menu? (The menu layer outlives a single opening; a map load replaces it.)
local function attached(layer)
    if not (panel and valid(panel.root) and valid(panel.layer)) then return false end
    local ok, same = pcall(function() return panel.layer:GetAddress() == layer:GetAddress() end)
    if not (ok and same) then return false end
    local pok, parent = pcall(function() return panel.root:GetParent() end)
    return pok and valid(parent)
end

---------------------------------------------------------------------------------------------------- opening animation

-- When the menu opens, its two columns (Left and Right, CanvasPanel_5's children) fade in while sliding towards the
-- middle: 177 px and opacity 0.07 to 0 px and 1 in about a quarter of a second, eased out, the left column from the
-- left and the right one from the right. Rather than copy that curve, our
-- rows follow the column beside them: every frame of the opening, each root takes the sum of the render
-- translations and the product of the render opacities from its column's lowest row up to the canvas, whichever of
-- those widgets the menu's animation moves.

-- The chains of widgets to follow, one per column: { left = {...}, right = {...} }, each from the lowest row of menu
-- items up to the column (the canvas's child). The right column is the one holding the Settings button.
local function menu_columns(layer, canvas)
    local cols, right_top = {}, nil
    local canvas_addr = canvas:GetAddress()
    local function add(btn)
        local chain, w = {}, btn
        for _ = 1, 10 do
            local p = w:GetParent()
            if not valid(p) then return end
            if p:GetAddress() == canvas_addr then
                local top = w:GetAddress()
                -- the row: chain[#chain - 1] is the column's child that holds this button; the lowest row has the
                -- highest index
                local row = chain[#chain - 1] or w
                local idx = -1
                pcall(function() idx = w:GetChildIndex(row) end)
                local c = cols[top]
                if not c or idx > c.idx then cols[top] = { chain = chain, idx = idx, n = (c and c.n or 0) + 1 }
                else c.n = c.n + 1 end
                return top
            end
            w = p
            chain[#chain + 1] = w
        end
    end
    pcall(function()
        layer.MainMenuWidgetList:ForEach(function(_, e) pcall(add, e:get()) end)
    end)
    pcall(function() right_top = add(layer.OptionBtn) end)
    local out = {}
    if right_top then out.right = cols[right_top] end
    local best = nil   -- the left column: the other one with the most buttons
    for top, c in pairs(cols) do
        if top ~= right_top and (not best or c.n > best.n) then best = c end
    end
    if best then out.left = best end
    return out
end

local function chain_state(col)
    local x, y, a = 0.0, 0.0, 1.0
    for _, w in ipairs(col.chain) do
        local t = w.RenderTransform.Translation
        x, y = x + t.X, y + t.Y
        a = a * w:GetRenderOpacity()
    end
    return x, y, a
end

local follow_seen = false
local function follow_menu()
    local p = panel
    if not (p and p.canvas and valid(p.canvas)) then return end
    local ok, cols = pcall(menu_columns, p.layer, p.canvas)
    if not ok then return log("opening animation: " .. tostring(cols)) end
    -- pairs of { our root, the chain it follows }
    local links = {}
    if p.simple then
        if cols.right then links[1] = { p.root, cols.right } end
    else
        if cols.left and p.roots and p.roots[1] then links[#links + 1] = { p.roots[1], cols.left } end
        if cols.right and p.roots and p.roots[2] then links[#links + 1] = { p.roots[2], cols.right } end
    end
    if #links == 0 then return log("opening animation: menu columns not found; rows appear without it") end
    local last, moved, still, frames, max_dx = {}, false, 0, 0, 0
    local function step()
        if panel ~= p or not valid(p.layer) then return true end
        frames = frames + 1
        local at_rest = true
        for i, l in ipairs(links) do
            local root, chain = l[1], l[2]
            local x, y, a = chain_state(chain)
            max_dx = math.max(max_dx, math.abs(x))
            local prev = last[i]
            if not prev or prev[1] ~= x or prev[2] ~= y or prev[3] ~= a then
                if prev then moved = true end
                at_rest = false
                root:SetRenderTranslation({ X = x, Y = y })
                root:SetRenderOpacity(a)
                last[i] = { x, y, a }
            end
        end
        still = at_rest and still + 1 or 0
        -- done once the columns have stopped changing for 10 frames after moving (or never moved within a second),
        -- or after 3 s whatever happens
        if (still >= 10 and (moved or frames >= 60)) or frames >= 180 then
            for _, l in ipairs(links) do   -- leave our rows exactly in place, whatever the last frame was
                pcall(function() l[1]:SetRenderTranslation({ X = 0, Y = 0 }); l[1]:SetRenderOpacity(1.0) end)
            end
            if not follow_seen then
                follow_seen = true
                log(string.format("opening animation: followed %d column(s) for %d frames (moved: %s, up to %.0f px)",
                    #links, frames, tostring(moved), max_dx))
            end
            return true
        end
    end
    -- the first frame now, so our rows never show ahead of the menu's
    local first_ok, first = pcall(step)
    if not first_ok then return log("opening animation: " .. tostring(first)) end
    if first then return end
    local handle
    handle = LoopInGameThreadAfterFrames(1, function()
        local sok, done = pcall(step)
        if not sok then
            log("opening animation: " .. tostring(done))
            if panel == p then   -- show our rows as they are, rather than stuck mid-fade
                for _, l in ipairs(links) do
                    pcall(function() l[1]:SetRenderTranslation({ X = 0, Y = 0 }); l[1]:SetRenderOpacity(1.0) end)
                end
            end
        end
        if (done or not sok) and handle then CancelDelayedAction(handle); handle = nil end
    end)
end

------------------------------------------------------------------------------------------------------ controller

-- The ESC menu moves its controller highlight in C++, out of Lua's reach. The native part (dlls/main.dll) sends us
-- every controller direction, A and B press first, with the menu item the menu's navigation has selected; returning
-- true takes the press (the menu then never sees it). Down from the menu's bottom rows enters ours (the item below);
-- there Left/Right move along both rows, A presses, Up goes back to the menu item we came from, and B leaves them
-- (the menu then closes as usual).
-- DENM_MainMenuButtonType -> our item below it: Mercenary Guide -> Sunny, Hunt -> Fog, Raid -> Rain, Exchange ->
-- -1 hour, Help and Settings -> +1 hour, Exit -> Pause (weathers are 1..7, then -1 hour, +1 hour, Pause).
local PAD_ENTRY = { [18] = 2, [15] = 3, [14] = 4, [17] = 8, [21] = 9, [22] = 9, [23] = 10 }
local PAD = { UP = 1, DOWN = 2, LEFT = 3, RIGHT = 4, A = 5, B = 6 }
local pad = nil   -- while the controller is in our rows: { i = our item's index, from = the menu item above }

local function pad_cells()
    local cells = {}
    for _, it in ipairs(panel.order) do cells[#cells + 1] = panel.items[it:GetAddress()] end
    return cells
end

local function pad_leave(back_to_menu)
    if not pad then return end
    local p = pad
    pad = nil
    if WCN_PadActive then pcall(WCN_PadActive, false) end
    if panel and panel.order then
        local c = pad_cells()[p.i]
        if c then cell_hover(c, false) end
    end
    if back_to_menu and valid(p.from) then pcall(function() p.from:OnHoveredButton() end) end
end

local function pad_key(code, item)
    if not panel or panel.simple or not panel.order or not valid(panel.layer) or not panel.layer:IsVisible() then
        pad = nil
        return false
    end
    if not pad then
        if code ~= PAD.DOWN or item == 0 then return false end
        local from = nil
        panel.layer.MainMenuWidgetList:ForEach(function(_, e)
            local w = e:get()
            if valid(w) and w:GetAddress() == item then from = w end
        end)
        local i = from and PAD_ENTRY[from.ButtonType]
        local cells = pad_cells()
        if not (i and cells[i]) then return false end
        pcall(function() from:OnUnHoveredButton() end)
        pad = { i = i, from = from }
        cell_hover(cells[i], true)
        if WCN_PadActive then WCN_PadActive(true) end   -- the native part reports the mouse taking over
        if not panel.pad_seen then panel.pad_seen = true; log("controller entered our rows") end
        return true
    end
    local cells = pad_cells()
    if code == PAD.B then pad_leave(false); return false end
    if code == PAD.UP then pad_leave(true); return true end
    if code == PAD.LEFT or code == PAD.RIGHT then
        local j = pad.i + (code == PAD.LEFT and -1 or 1)
        if j < 1 then j = #cells elseif j > #cells then j = 1 end   -- round the ends, like the menu's rows
        if cells[j] then
            cell_hover(cells[pad.i], false)
            pad.i = j
            cell_hover(cells[j], true)
        end
        return true
    end
    if code == PAD.A then
        local c = cells[pad.i]
        if c and c.action then c.action() end
        return true
    end
    return true   -- Down: nothing below our rows
end

-- Called by the native part when the mouse moves or clicks while the controller is in our rows: the mouse takes
-- over, as it does from the menu's own items.
function WC_PadMouse()
    local ok, err = pcall(pad_leave, false)
    if not ok then log("controller: " .. tostring(err)) end
end

-- Called by the native part for each press (see above).
function WC_PadKey(code, item)
    local ok, ours = pcall(pad_key, code, item)
    if not ok then
        log("controller: " .. tostring(ours))
        pad = nil
        return false
    end
    return ours == true
end

if WCN_Status then
    log("controller support: " .. tostring(WCN_Status()))
else
    log("controller support: not installed (no dlls/main.dll)")
end

RegisterHook("/Script/DSClient.DLayerPanelIngameMain:OnMenuFadeIn", function(ctx)
    local layer = ctx:get()
    if not valid(layer) then return end
    state.target = nil   -- the clock ran since the last opening: show the real time again
    pad = nil
    if panel and panel.items then   -- the menu may have closed under the mouse: nothing is hovered now
        for _, c in pairs(panel.items) do c.hovered = false; pcall(function() c.item:OnUnHoveredButton() end) end
    end
    if not attached(layer) then
        panel = nil
        local ok, err = pcall(build, layer)
        if not ok then panel = nil; log("could not build the panel: " .. tostring(err)) end
    end
    refresh()
    follow_menu()
end)

local function our(ctx)
    if not panel then return nil end
    local addr = nil
    pcall(function() addr = ctx:get():GetAddress() end)
    return addr
end

RegisterHook("/Script/DSClient.DButtonCommon:OnButtonReleased", function(ctx)
    local addr = our(ctx)
    local action = addr and panel.actions[addr]
    if action then
        local ok, err = pcall(action)
        if not ok then log("click: " .. tostring(err)) end
    end
end)

-- Hover: whichever of these the game calls (the button widget's, or its inner DButton's; the inner one is mapped
-- to its cell in make_cell). Each says once in the log that it fires.
local hover_seen = {}
for _, ev in ipairs({ { "DButtonCommon:OnButtonHovered", true }, { "DButtonCommon:OnButtonUnHovered", false },
                      { "DButton:OnHoveredExpandEvent", true }, { "DButton:OnUnHoveredExpandEvent", false } }) do
    local ok, err = pcall(RegisterHook, "/Script/DSClient." .. ev[1], function(ctx)
        local addr = our(ctx)
        local c = addr and panel.cells[addr]
        if c then
            if not hover_seen[ev[1]] then hover_seen[ev[1]] = true; log("hover comes through " .. ev[1]) end
            if pad then pad_leave(false) end   -- the mouse takes over from the controller
            cell_hover(c, ev[2])
        end
    end)
    if not ok then log("hover hook " .. ev[1] .. ": " .. tostring(err)) end
end

-- Never touch the menu's widgets across a map load (Auto Clear's lesson: a widget being destroyed crashes the game).
-- The menu drops its controller highlight when the mouse or keyboard is used: so do we.
pcall(RegisterHook, "/Script/DSClient.DLayerPanelIngameMain:OnInputDeviceChanged", function(ctx, device)
    local d = nil
    pcall(function() d = device:get() end)
    if pad and d ~= 1 then pcall(pad_leave, false) end   -- EDsInputDevice: 0 keyboard and mouse, 1 gamepad
end)

RegisterLoadMapPreHook(function() panel = nil; pad = nil end)

log("loaded")

