# DragonSword Awakening: Weather Control

An unofficial mod for **DragonSword Awakening** (Steam, Windows) that adds weather and time-of-day controls to the
game's ESC menu, styled like the menu's own rows.

![Weather Control in the ESC menu: stepping the clock and picking a weather](media/showcase.gif)

Not affiliated with the game's developer or publisher. Use at your own risk.

## What it does

Two rows appear at the bottom of the ESC menu, sliding and fading in with the menu's own rows when it opens:

- **Weather** (bottom left): Natural, Sunny, Fog, Rain, Heavy Rain, Overcast and Dark Mood. Only one is active at a
  time: the chosen one stays gold. **Natural** hands the weather back to the game.
- **Time** (bottom right): one hour back, the current time, one hour forward, and Pause / Resume to freeze the clock.

Your choices are saved (`settings.txt` in the mod folder) and come back after a restart or a map load; the time is
only kept while the clock is frozen.

It works with mouse and controller: press Down on the menu's bottom row to move into the new rows, Left/Right to go
along them, A to pick, Up to go back. Moving the mouse hands control back to it.

The ESC menu freezes the world, so the mod updates just the sky, light and fog when you change something there. Rain
particles only start falling once you close the menu.

## Requirements

- DragonSword Awakening on Steam (Windows).
- [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) **4.x** (tested with 4.0.0).

## Install

1. **Install UE4SS** if you don't have it: download the latest 4.x release from the UE4SS GitHub page and extract it
   into the game's `DS\Binaries\Win64` folder (next to `DSClient-Win64-Shipping.exe`). In Steam: right-click the
   game, **Manage > Browse local files**, then open `DS\Binaries\Win64`.
2. **Extract the [release zip](https://github.com/xKirtle/DragonSword-WeatherControl/releases/latest) into the
   game's folder** (the one with `DS` in it). It puts the mod in `DS\Binaries\Win64\ue4ss\Mods\WeatherControl`,
   with `Scripts\main.lua`, the `icons` folder, `dlls\main.dll` and `enabled.txt`. From a checkout,
   `tools\install.ps1` does the same (after building the native part, see below).
3. **Start the game** and open the ESC menu.

To check it loaded, open `DS\Binaries\Win64\ue4ss\UE4SS.log` and look for `[WeatherControl native] ready` and
`[WeatherControl] loaded`.

Without `dlls\main.dll` the panel still works with the mouse, but without controller support, and changes made in
the ESC menu only show once you close it.

To update, close the game and extract the new release zip the same way, replacing the old files. Your saved
choices (`settings.txt`) are kept.

To uninstall, delete the `WeatherControl` folder (or `enabled.txt` in it).

## After a game update

The native part finds two game functions by byte pattern. If an update moves them, `UE4SS.log` says which one
was not found, and controller support is off; the panel itself keeps working.

## Development

- `WeatherControl/Scripts/main.lua`: the mod (panel, weather and time, saved choices, controller logic).
- `WeatherControl/native/`: the native part, a UE4SS C++ mod (controller input, the menu's highlight, mouse
  hand-over, ticking the environment while the menu is open). Visual Studio 2022 with the C++ workload, Rust, and
  RE-UE4SS at the commit of the game's UE4SS (v4.0.0, 30afe5ff):

      cmake -B WeatherControl/native/build -S WeatherControl/native -G "Visual Studio 17 2022" -A x64 -DRE_UE4SS_DIR=<RE-UE4SS checkout>
      cmake --build WeatherControl/native/build --config Game__Shipping__Win64 --target WeatherControlNative

  Close the game before installing a new DLL.
- `WeatherControl/icons/`: the icons, drawn by `tools/icons/draw_icons.py`.
- `WeatherControlProbe/`: the console probe used to map the game's weather and time calls (`-Probe` installs it).
- `research/`: the disassembly helpers used along the way.

How the game's weather, time and ESC menu work, with addresses: [FINDINGS.md](FINDINGS.md).

## Changes

- **0.2.1** reduces unnecessary UI work to address a reported FPS drop while the ESC menu or Team screen
  stays open. The mod now collapses unused parts of the transparent buttons and refreshes each item once.
- **0.2.0**: the two rows follow the ESC menu's opening animation (they slide and fade in with the menu's rows
  instead of appearing at once). The native part is unchanged.
- **0.1.0**: first release.

## License

MIT, see [LICENSE](LICENSE).
