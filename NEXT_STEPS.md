# Next steps: Grand Creator Kit

Ordered. The item being worked on is under "Next" in `AGENTS.md`; when it is done, move the first one here up.

- Dynamic metallic floral flourishes and decorative border system: toggleable, separately colorable metallic accents with sharp separators and looping border bases adaptable to any frame size, potentially paired with an offline generator tool to export tiled or nine-slice metallic TGA elements.

## To test in game (maintainer)

- Make, edit, rename, export, import and delete a theme; see it live on each addon.
- "Match All Grand Addons" follows a theme picked in any addon, also after a relog.
- Themes from Compass HUD are copied once. The window fits in every language.
- Weather, snow and ash, with and without FlareUI: player and target frame (portrait and bar), quest tracker and each action bar row collect; frost or soot stays while the bank is tall. If one is missing, send the `/gdebug weather` output.
- Weather look: after ten minutes idle the banks still have hills and have moved; a gust blows a wisp off one or two elements; frost sits on the icons under their borders and hides no count or key; portrait snow rests on the outside of the ring (`CFG.RING_OUT`); a faded target frame has faded snow; the bell; drops on the glass by day and night, and none in the middle in combat with Pause in Combat off. Same for ash.
- Rain anywhere: Weather Mode `Rain`, Intensity 25%, 100% and 200%. Streaks lie behind the interface and slant without showing parts of a neighbouring picture, splashes sit on top edges, drips hang from lower edges, drops keep to the screen edges, and condensation shows only at high intensity and not in combat.
- Real rain: Weather Mode `Auto (By Zone)`, a place where it rains (Wetlands). Send `/gdebug weather` in light and in heavy rain and in real snow: the type and intensity values are needed to confirm `WX.TYPES` and the scale. Walk into a building and out again: rain fades within seconds and comes back.
- Rain after snow: with banks piled up in Snow mode switch to Rain; banks and frost melt in about a minute. In real snow the snowfall gets heavier.
- Ash banks are grey with a few slowly glowing embers and no orange bands.
