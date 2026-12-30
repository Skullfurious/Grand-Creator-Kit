# Next steps: Grand Creator Kit

Ordered. The item being worked on is under "Next" in `AGENTS.md`; when it is done, move the first one here up.

- Dynamic metallic floral flourishes and decorative border system: toggleable, separately colorable metallic accents with sharp separators and looping border bases adaptable to any frame size, potentially paired with an offline generator tool to export tiled or nine-slice metallic TGA elements.
- Zone-aware ambient UI particle effects (snow, ashes/cinders): optional, toggleable Creator Kit effects using bounding boxes registered on top of other Grand addon frames (exempting `GrandRadar`) to run lightweight pooled physics, such as settling snow along top edges in snowy zones (Dun Morogh, Winterspring) and drifting ashes/cinders in volcanic zones (Burning Steppes, Searing Gorge), with zero `OnUpdate` allocations.

## To test in game (maintainer)

- Make, edit, rename, export, import and delete a theme; see it live on each addon.
- "Match All Grand Addons" follows a theme picked in any addon, also after a relog.
- Themes from Compass HUD are copied once. The window fits in every language.
