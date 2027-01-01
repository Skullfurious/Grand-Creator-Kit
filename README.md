# Grand Creator Kit

A theme editor for the Grand addons on World of Warcraft Forever (`1.60.1 / 1.60.2`, Interface `16001`). Every Grand addon already ships with the same 24 built-in themes and runs fine on its own; Grand Creator Kit is for when you want to build your own palettes, tweak visual effects, preview changes live in game, and share theme codes with friends.

![Grand Creator Kit themes](docs/GrandCreatorKit.gif)

## What You Can Customize

- **General look:** Set background, accent, text, north, and XP colors, font, background opacity, and flat text once and let every installed Grand addon pick them up.
- **Scanlines and corner ornaments:** Turn on horizontal scanlines with your choice of opacity, pixel spacing, automatic or custom tint, downward scrolling, and scroll speed, plus optional corner ornaments.
- **Per-addon tabs:** Fine-tune Grand Compass HUD size, layout, markers, icons, and bar colors, or adjust Grand Radar colors and its separate **Overlay Map Scanlines** toggle. Per-addon settings follow your general colors until you override them, and pressing **Auto** makes them follow again.

## Live Preview and Sharing

Turn on **Live Preview In The Game** to watch your active addons update as you adjust sliders and pickers. If you close the window without applying, everything reverts cleanly. The built-in preview panel also shows the compass bar, XP tooltip, alert card, and radar map even for addons you do not have installed.

To share a theme, export it as a single line of text and paste it to another player. Older theme codes from Grand Compass HUD import cleanly too. (Fonts are left out of exported codes since another player may not have the same font installed.)

## Existing Themes and Weather

- Any themes you already saved in Grand Compass HUD are copied over automatically the first time both addons run, leaving the originals untouched.
- If you disable or remove Grand Creator Kit later, your other Grand addons keep whatever theme and scanline/ornament settings they are currently using.
- Ambient snow, rain, and fire/ash effects moved into their own standalone addon, [Grand Dynamic Interface Events](https://github.com/Skullfurious/Grand-Dynamic-Interface-Events), in version `0.1.2`. The Weather tab here now opens it directly.

## Installation and Commands

1. Copy `GrandCreatorKit` into `World of Warcraft\_forever_\Interface\AddOns\` and restart the game client.
2. Enable **Grand Creator Kit** on the character select screen.
3. Open the editor with `/gcre`, `/grandcreator`, `/gck`, or `/gcreate` (add `setup` to reopen the first-run wizard), via the shared **Grand Minimap Button**, from the Addon Compartment menu, or by clicking **Create Themes** beside any Grand addon's theme picker.
4. Run `/gdebug` for a short status summary of all installed Grand addons (`/gdebug creator` for Creator Kit details).

### Quick Workflow

1. Pick a theme on the left and click **Copy**, or edit a built-in theme and save it under a new name.
2. Tweak colors, layout, and effects in the middle panel.
3. Click **Save**, then click **Use** next to an addon or **Use In All**.

## Languages

Includes 9 languages: English, German (`deDE`), Spanish (`esES` / `esMX`), French (`frFR`), Korean (`koKR`), Brazilian Portuguese (`ptBR` / `ptPT`), Russian (`ruRU`), Simplified Chinese (`zhCN`), and Traditional Chinese (`zhTW`). Switches live without a `/reload`.

## Other Grand Addons

All seven addons work standalone and connect automatically when installed together:

- [Grand Compass HUD](https://github.com/Skullfurious/Grand-Compass-HUD): rotating compass bar, built-in XP fill, party portrait arrows, and world markers.
- [Grand Navigator](https://github.com/Skullfurious/Grand-Navigator): walkable navmesh routing and multi-leg trip planning.
- [Grand Notifier](https://github.com/Skullfurious/GrandNotifier): combat, whisper, auction, mail, and group alerts with a swipeable tray.
- [Grand Radar](https://github.com/Skullfurious/Grand-Radar): see-through vector map overlay.
- [Grand Spotlight](https://github.com/Skullfurious/Grand-Spotlight): `Ctrl+Space` quick search for commands, settings, CVars, NPCs, and quests.
- [Grand Dynamic Interface Events](https://github.com/Skullfurious/Grand-Dynamic-Interface-Events): snow, rain, and ashes over your interface.

## License

GNU General Public License v3.0 or later. See `LICENSE` and `NOTICE.md`.

Creator:

![Skullfurious](docs/Skullfurious-Idle.gif)
