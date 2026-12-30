# Weather Control: findings

Goal: a mod that changes the weather and the time of day (sun/moon position) from a button in the ESC menu,
not from keybinds. Source: the UE4SS header dump (`ue4ss\CXXHeaderDump`, `DS.hpp` / `DSClient.hpp`) and the
NoRainDots debug keys. Status markers: **[works]** tested in game, **[untested]** found in the dump only.

## Weather

- `/Script/DS.Default__EnvUtil` (`UEnvUtil`, a Blueprint function library):
  - `EnvForceCheatCustomWeather(WorldContext, int32 Index)` / `EnvReleaseCheatCustomWeather(WorldContext)`:
    the developer weather switch. **[works]** (NoRainDots F8 / Shift+F8 with Index 3 = HeavyRain).
  - What `Index` really is (disassembly, 17 Dec 2026): exec thunk `0x144400070` -> `0x14472fc40(ctx, index)`,
    a switch on 0..3 only. Each case looks up a preset **by name** (`0x144703320`) and applies it:
    0 `월드 01 기본 날씨` (World 01 default weather), 1 `월드 01 포그` (fog), 2 `월드 01 소프트 레인` (soft rain),
    3 `월드 01 헤비레인` (heavy rain). Any other index calls `0x14470b030(envmgr, true)` instead (most likely
    the same as release). 0..3 **[works]** in game.
  - **No snow weather exists.** The paks hold no snow / frost / blizzard env or fx data and no snowfall particle
    system (only `Art/FX/Effect/Map/DSWeater/fx_Map_Rain*`). Snow appears only as ground (snow tiles,
    footsteps, `toon_mon_mi_snowfield_master`) and a UI effect. `EWeatherType::Snow` is a leftover.
  - Presets the cheat doesn't expose, in `/Game/Design/DsEnvironment/DsSky/Data/DataAsset/World_01_main_WP/World/Weather/`
    (pairs of `EnvData_*` = sky/light/fog and `FxData_*` = particles/sound/wet ground): `EnvData_World_01_OverCast`
    (in `.../World/Default/`) + `FxData_World_01_main_WP_OverCast`, `EnvData_DarkMood` + `FxData_World_01_main_WP_DarkMood`
    (with `DirectionLightData_Thunder*` this may be the thunderstorm), `FxData_World_01_main_WP_SmallFog`,
    `EnvData_DarkFog`, `EnvData_VFog`, `EnvData_World_02_main_WP_HeavyRain` + `FxData_World_02_main_WP_HeavyRain`,
    `EnvData_SkyridgeUplands_SoftRain1`, ... Forcing one would go through
    `EnvForceCustomWeather(ctx, FDsEnvGroupAssetData{EnvData, EnvFxData}, Quick)`. **[untested]**
  - Probe results (17 Dec 2026): the natural weather is a weighted roll in `SectionData_World_01_main_WP_Default`
    (preset list `WeatherListData`): default 120, fog 15, heavy rain 15, soft rain 15. The `*_Trigger` sections
    (`DarkMood_Trigger` = `C1_MQ21 다크 무드`, a chapter 1 quest mood; `DarkFog_Trigger`, `VFog_Trigger`,
    `Ghoul_HeavyFog_Trigger`, `EventBattle_Trigger`, ...) each hold one entry. Their entries only hold soft
    references (caches empty), and UE4SS can't turn its `TSoftObjectPtrUserdata` into a path, so forcing from them
    passes empty data. **Loading the EnvData / FxData pair by path and filling only `EnvDataCache` /
    `EnvFxDataCache` in a Lua table works without error** and sets the manager's `UseCustomData = true` (Overcast).
    The mod uses this for Overcast and Dark Mood. Flags seen in game (17 Dec 2026): cheat weather sets
    `UseCustomCheatData`; a custom preset sets `UseCustomData` and clears the cheat flag (after
    `EnvReleaseCheatCustomWeather`); `EnvReleaseCustomWeather(pc, 0, true)` + `EnvReleaseCheatCustomWeather` clear
    both (Game). **[works]** as far as the flags go; how they look (17 Dec 2026): Overcast = sun hidden, dim low light like late sunset; Dark Mood = night-like darkness and low visibility (not fog). Both are lighting moods (EnvData sky/light/fog curves), not weather with particles.
  - Tools (in `research/`): `natives.py` (find a UFUNCTION's exec thunk from its name), `wcdis.py`, `str.py`, and English VO's
    `tools\paktool.ps1 list` for asset paths.
  - Also: `EnvForceCustomWeather(ctx, FDsEnvGroupAssetData, Quick)`, `EnvForceCustomWeatherAtoB`,
    `EnvForceSetIndexWeather(ctx, Uid, Index)`, `UseForceWind(ctx, Use, Power, Angle)`, `UseCloudWave`,
    `GetEnvManager(ctx, out ADsEnvironmentManager*)`. Fallbacks if the cheat path proves limited.
- `UDsCheatManager:SetWeather(TArray<FString>)`, `SetCheatWindAngle(float)`: exec cheats, need a cheat manager
  (shipping doesn't spawn one; Free Climb found some cheats are stubbed in shipping). **[untested]**

## Time of day

Probe results (17 Dec 2026, from `UE4SS.log`):

- **Unit: seconds of the day**, 0..86400. `DawnTime` 21600 (06:00), `DuskTime` 64800 (18:00). `TimeSpeed` 60:
  one game minute per real second. `DsNewSkyActor.TimeOfDay` and `DGameSingleton.TimeOfDay` always agree.
- **The clock stops while the ESC menu is open** (the game pauses).
- **`DETUtil:ETSetWorldTimeInServer(pc, t, true)` works** **[works]**: the clock jumped to `t` and kept running
  from there. This is what the mod uses. With `PlayTime = false` (freeze) **[untested]**.
- Writing `DsNewSkyActor.TimeOfDay` (+ `PlayTime = false`) changed both values **[works, briefly]**; not checked
  whether the server takes it back. Not used.
- `EnvironmentManager:SetUseCustomTime(true)` + `CustomEnvTime`: the clock was unaffected. Not used.
- `DsSky_*` cheats: no cheat manager (`CheatManagerEnablerMod` is off). Not needed.
- Weather 0..4 and release all returned without error; whether each one looks right is still to be checked by eye.

The pieces:

- `ADsNewSkyActor` (the live sky): `TimeOfDay` float, `PlayTime` bool, `TimeSpeed`, `DawnTime`, `DuskTime`,
  `UseLocalTimeOfDay`, `SunRoot` / `MoonRoot`, `UpdateSky()`. (`ADsSkyActor` is an older class with the same
  fields.)
- `ADsEnvironmentManager`: `UseCustomTime`, `CustomEnvTime`, `CustomEnvFxTime`, `SetUseCustomTime(bool)` (a
  UFUNCTION), `TODCycleCtrl` (`UDsEnvTODCycleController`, no reflected members), `CurrentWeatherState`.
  Most likely the intended override: a custom time the manager feeds to the sky instead of the world clock.
- `UDGameSingleton`: `TimeOfDay`, `LoginStartTimeOfDay`, `SunBlend`, `IsOnlineTime`, `IsInitTime`: probably the
  world clock the sky follows.
- `/Script/DS.Default__DETUtil:ETSetWorldTimeInServer(ctx, float TimeOfDay, bool PlayTime)`: the event-trigger
  call quests use to set the clock through the in-process server (`FDsClientServerEmulator`). If it works, the
  time sticks the way the game expects.
- `UDsCheatManager`: `DsSky_SetTime`, `DsSky_TimeOfDay`, `DsSky_PlayTime`, `DsSky_TimeSpeed` (all
  `TArray<FString>` exec cheats).

Unknown: the unit of `TimeOfDay` (hours 0-24? 0-1? 0-2400?) and which of these the game overwrites every frame.
`wcp state` / `wcp watch` answer both.

## ESC menu

- The ESC menu is `UDLayerPanelIngameMain` (DSClient). It holds `UDMainMenuButtonUserWidget` buttons:
  `CharacterBtn`, `TeamBtn`, ... `HelpBtn`, `OptionBtn`, `ExitBtn`, also all in `MainMenuWidgetList`.
- `UDMainMenuButtonUserWidget`: `Icon`, `ButtonText` (`UDTextBlock`), `MenuButton` (`UDButton`), `ButtonType`
  (`DENM_MainMenuButtonType`: ... Help 21, Option 22, Exit 23), `ButtonIconMap`, `LayerPanelIngameMain`; clicks
  arrive in `OnReleasedEvent()`.
- Opening / closing: `OnReleasedMainMenuButton(bool)`, `OnReleasedCloseMainMenuButton`, `OnMenuFadeIn`.
- Live layout (`wcp menu`): the layer is `DLPAN_LayerPanel_Main_PC_C` (`DPanelMain_PC_C` > `DLayerMainMenu`).
  Buttons are `DUWG_MainMenuList_Item_C`. The Shop / Help / Settings / Exit row is `ButtonPanel_3`
  (HorizontalBox, `Line_*` image separators), inside `ButtonGroup4_` (Overlay) > `Right` (VerticalBox) >
  `CanvasPanel_5` > `MenuPanel` (Overlay) > `DSafeZone_0`. `OnMenuFadeIn` fires on every opening; no hooked
  function fired on closing with Esc.
- **Chosen: a panel of our own in the bottom-right corner** of `CanvasPanel_5` (not a new grid button). It is a
  child of the menu, so it shows and hides with it. Built from `DUWG_ButtonCommon_C` buttons
  (`/Game/UI/Widget/CustomWidget/DUWG_ButtonCommon.DUWG_ButtonCommon_C`). **[works]** (17 Dec 2026: shows,
  bottom right, game style.) A button resets its text to the placeholder `확인` when it is first built on screen,
  so labels are set after the panel is attached (`refresh()`). The menu is not dimmed: the world stays visible.
- The earlier idea (not used): clone a `UDMainMenuButtonUserWidget` (same class as `OptionBtn`) with `WidgetBlueprintLibrary:Create`,
  add it next to `OptionBtn` in the same parent, set its label and icon, and catch its `OnReleasedEvent`. The
  Auto Clear mod did the same with `DUWG_ButtonCommon_C` (see its `DEVELOPMENT.md`, "The UI" and "Crashes to
  avoid"). The button would open a small panel or the generic popup (`DENM_PopupPanelType` 48) with weather /
  time choices. `wcp menu` dumps the real widget tree to decide where the button goes.
- **Opening animation** (17 Dec 2026, works): on every opening the menu animates the render transform and opacity
  of its two columns, `Left` and `Right` (children of `CanvasPanel_5`): 177 px out (left column to the left, right
  to the right) at opacity 0.07, to 0 px and 1 in about 0.25 s, eased out. Nothing below the columns moves. Our
  rows copy the columns' summed translation and multiplied opacity every frame (`LoopInGameThreadAfterFrames`)
  until they settle, about one frame behind. Don't go by `GetVisibility` in that chain: rows that are drawn
  (`BannerGroup_`, `ButtonGroup5_`) report Collapsed.

## Probe

`WeatherControlProbe` (development only). Install with `tools\install.ps1 -Probe`, then in the UE4SS console:

1. `wcp state`, `wcp watch` (does the clock move? what unit?)
2. `wcp weather 0` ... `wcp weather 4`, `wcp weather off`
3. `wcp time a 12`, `wcp time b 12`, `wcp time c 12`, `wcp time d 12` one at a time (with `wcp time off` and a
   look at `wcp watch` in between): which one moves the sun, and which one holds
4. `wcp hook`, then open / close the ESC menu and press Option; `wcp menu` with the menu open

## Crash: custom presets freed by garbage collection (17 Dec 2026, fixed)

- The game crashed a few minutes into switching presets (last log line: Overcast, at 00:00 with time frozen).
  Engine crash report (`DS\Saved\Crashes\UECC-*`): `EXCEPTION_ACCESS_VIOLATION` on the game thread, in the
  environment manager's tick (`+0x4717c8b` > `+0x46fe150` > `+0x470ced0`) evaluating a sky curve
  (`0x142f00240` > `0x142f3d3fd`, `movss xmm9, [rsi+4]`).
- The minidump (`cdb -z UEMinidump.dmp -c ".ecxr; r"`) has `rsi = 0x0043005f006c0061`: UTF-16 text ("al_C").
  The curve object had been freed and its memory reused: **use after free**.
- Cause: the Overcast / Dark Mood assets were loaded with `LoadAsset` and given to `EnvForceCustomWeather` only
  through the struct's cache pointers, with empty soft references. Nothing the garbage collector sees owned them,
  so a periodic collection freed them (and their curves) while the sky still used them. That's why it took many
  switches and some minutes.
- Fix: the mod adds every preset asset it loads to `UGameInstance.ReferencedObjects` (the engine's keep-alive list,
  a reflected `TArray<UObject*>`; the game instance lives for the whole session) and verifies it. If that fails, the
  preset is not used. The probe's `wcp pair` / `wcp force` have the same flaw: the probe is development only and no
  longer installed (`tools\install.ps1 -RemoveProbe`).
- Tools: `research/around.py` (disassemble the code leading up to each stack address, using `.pdata`).

## Controller (17 Dec 2026)

- The ESC menu's controller highlight is out of Lua's reach. Tried and ruled out:
  - adding our items to the layer's `MainMenuWidgetList` (it is collected once at construct; the highlight doesn't
    walk it);
  - making our buttons focusable and setting UMG navigation rules (`SetNavigationRuleExplicit`): the menu items'
    `Navigation` objects are the item class's defaults (Up/Left/Right explicit to internal names, Down Stop, the same
    on every item), and no menu item or button ever holds focus while the highlight moves;
  - `UDPanelBase.WidgetNavigation.RoutingTable` is empty for the main panel.
  None of the item's UFUNCTIONs (`OnHoveredButton`, `OnUnHoveredButton`, `OnReleasedEvent`) run while it moves.
- The highlight calls the item's hover implementation (`0x144fa2e90`, `(item, bool)`) directly, from the menu's
  "item selected" callback `0x144e99bc0` `(owner, widget)` (its "deselected" twin `0x144e99c20` unhovers).
- That callback turned out never to run for the controller; the highlight does go through the item's hover
  implementation, so the native part hooks that (last item hovered on = the selected one).
- Native part (`WeatherControl/native`, a UE4SS C++ mod like Auto Clear's): hooks the item hover, and
  `UGameViewportClient::RemapControllerInput` for every controller key. Auto Clear's native part detours that
  function's code, so ours replaces its two vtable slots (UGameViewportClient and the game's subclass) instead and
  calls what they held; its pattern starts 16 bytes in, past any detour. Each direction / A / B press goes
  to Lua `WC_PadKey(code, item)`; a `true` answer takes the press: the key's FName is set to None (and its repeats
  and release too), so the menu doesn't act on it.
- While the controller is in our rows, a Windows `WH_MOUSE` hook on the game window's thread reports the first mouse
  move or click (`WC_PadMouse`), so the mouse takes over; the menu's `OnInputDeviceChanged` never reaches Lua.
- In our rows: Left/Right run along both rows and wrap; A runs the item's action; Up returns to the menu item we
  came down from; B leaves (the menu closes as usual).
- Lua stack: LuaMadeSimple's `get_bool` pops the value itself; popping again corrupted the stack and UE4SS aborted.
- Building it needs Rust's `~/.cargo/bin` on PATH (RE-UE4SS's version check looks for `rustc`).

## Panel v3: the ESC menu's own style (17 Dec 2026, works)

- Two rows along the bottom, built like the menu's: weathers bottom left, the clock bottom right. Each item is the
  menu's own item widget (`DUWG_MainMenuList_Item_C`) for the looks, with an invisible `DUWG_ButtonCommon_C` laid
  over it for click and hover: the item's own click (`OnReleasedEvent`) closes the menu (it ends in a call on
  `PanelMain`), so it is never called. `ButtonType` is set to one the menu has no icons for (0, or 24), so the
  item's hover code doesn't swap in a menu icon.
- Row background: copies of the menu row's `Frame_3` (a box-drawn brush, 883x288, margins 0.25 / 0.5; its rounded
  end is on the texture's right, the menu flips it for its right-hand rows) and `Icon_Deco_2` (the diamond; the
  flipped frame already shows one, so the right-hand row skips it), separators copied from `Line_*`.
- Hover reaches us through the inner `DButton:OnHoveredExpandEvent` / `OnUnHoveredExpandEvent` (not
  `DButtonCommon:OnButtonHovered`, which never fires). We then call the item's `OnHoveredButton` /
  `OnUnHoveredButton` (menu hover sound + its grow animation), swap `Icon` to our gold `_ON` texture and set the
  label to the menu's hover colour ourselves (the item only does those for the menu's own types). The button's own
  hover tick is removed from its `DButton.EventSoundMap` (key 3, BTN_HOVERED).
- The game button only reacted over part of the item: every widget from its `DButton` up to its root is stretched
  (size boxes cleared, slots fill).
- Icon images are 110x92 and the item resets that size when first shown: our square icons go in with
  `SetDesiredSizeOverride(92, 92)` every time a texture is set (UE5's `UImage` has no `SetBrushSize`).
- The picked weather's icon stays gold and its label in the hover colour.

### FPS drop while idle in ESC and Team (in-game verification pending)

- A player reported a drop from 90 to about 17 FPS over three minutes, recovering on return to the world.
  Collapsing the unused parts of the ten transparent buttons reportedly kept FPS near 90 for over five minutes.
  This points to work in the buttons' widget trees. We don't have a memory trace showing a leak.
- The local 0.2.0 log shows one panel build and the opening animation settling after 42 frames. The animation
  has a 180-frame limit. The two entries per item in `panel.cells` caused duplicate refreshes and unhover calls
  on menu events. Those loops now use `panel.items`, which has one entry per item.
- After the rows are attached, `collapse_button_art` collapses the content of each `DButton` and the siblings
  of each widget on its path to the root. The observed path is `DButton > SizeBox_0 > Overlay_0 > SizeBox`.
  The transparent wrapper still hides the button itself. The simple fallback uses visible buttons and skips this step.
- To check in game, compare the same save and camera with the old and patched scripts. Leave ESC and then Team
  idle for five minutes each. Record FPS and process private bytes at opening and once a minute, then again
  back in the world. Repeat to check for growth across openings. Check mouse hover and clicks near the edges
  of each item, controller selection, and Pause/Resume after reopening.

## Panel v2: icons (17 Dec 2026, untested in game)

- One icon button per weather, radio style (picked = lit + accent underline, others dimmed), the weather's name
  underneath in the game's font (copied from a button's `OnlyText.Font`), then `[<] 18:00 [>] [play/pause]`.
- Icons: original PNGs drawn by `tools/icons/draw_icons.py` into `WeatherControl/icons`, imported at run time with
  `KismetRenderingLibrary:ImportFileAsTexture2D` (no cooking or pak needed) and kept alive in
  `GameInstance.ReferencedObjects` like the presets. Each icon is an `Image` on top of a `DUWG_ButtonCommon_C`
  (hit-test invisible, so the button still gets the click, hover and sound).
- The game's own ESC menu icons are `/Game/Art/UI/InGame/Common/ContentHub/Icon_MainMenu_*` (with `_ON`
  variants); there is an unused-looking `Icon_MainMenu_SetTime` there. No weather icons exist in the game.

## ESC menu freezes the world (game update, 17 Dec 2026)

- Since the update the ESC menu stops the world from ticking: world time and unpaused time stop, real time runs on.
  It is not the engine's pause (`IsGamePaused` false, every time dilation 1.0), and the game's own pause
  functions (`ETGamePlayPauseInServer`, `RPC_GamePlayPauseInClient`) can't be hooked from Lua.
- The environment manager takes a weather change at once (its flags switch), but works it out on its tick, so
  nothing showed until the menu closed. Cheat Sunny applies directly, which is why picks looked "Sunny" meanwhile.
- Fix: after a change made with the menu open, the native part runs only `DsEnvironmentManager`'s own tick
  (`WCN_TickActor`: `PrimaryActorTick` at AActor+0x28, `FTickFunction` vtable slot 1 `ExecuteTick`), 90 × 1/30 s,
  inside an SEH guard. Sky, light and fog update in the menu; rain particles still wait for the world to run.
- Side finding: forcing a custom preset sets the manager's `UseCustomTime` with `CustomEnvTime` 1.0.
