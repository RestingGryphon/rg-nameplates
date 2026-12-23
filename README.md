# wow-nameplates

A lightweight, zero-dependency nameplate and NPC-readability addon tailored for **WoW Classic Forever (`_forever_`, 1.15.x)**.

## Features

- **Crisp Player & Enemy Nameplates**
  - Class-colored players and reaction-colored enemies/neutrals (with tapped-mob gray state).
  - Difficulty-colored unit level plus Elite (`+`), Rare (`R`), Rare-Elite (`R+`), and Boss (`??`) tags.
  - Configurable health text (`PERCENT`, `CURRENT`, `BOTH`, or `NONE`) and optional `<Guild Name>` display for players.
  - Spell cast & channel bar with spell icon, spell name, and remaining cast time.
  - Bold current-target highlight (gold/white border, `> <` target arrows, scale boost) with dimmed non-targets.
  - Raid target icon support.
- **Friendly Town NPC Name-Only + Color-Coded Role Subtitles**
  - Displays friendly town NPCs in a clean, clutter-free **Name + Prominent Role Subtitle** layout (automatically switching back to a full health bar if an NPC enters combat or takes damage).
  - Extracts NPC subtitles cleanly via hidden tooltip scanning (cached once per NPC ID per session) and color-codes them by service category:
    - **Gold (`#FFD100`)** — Trainers & Instructors (`<Blacksmithing Trainer>`, `<Mage Trainer>`, `<Weapon Master>`)
    - **Warm Orange (`#FF9933`)** — Smiths, Vendors, Repair & Supplies (`<Weaponsmith>`, `<Armorer>`, `<General Goods>`, `<Reagents>`, `<Trade Supplies>`)
    - **Cyan (`#33D6FF`)** — Travel, Inn & Stable (`<Flight Master>`, `<Gryphon Master>`, `<Wind Rider Master>`, `<Innkeeper>`, `<Stable Master>`)
    - **Light Purple (`#C78BFF`)** — Bank, Auction & Guild (`<Banker>`, `<Auctioneer>`, `<Guild Master>`, `<Tabard>`)
    - **Soft Teal (`#B8E0D2`)** — Other NPC Titles (`<Stormwind Guard>`, faction titles, quest NPCs)
- **Combat-Safe & Zero Taint**
  - Renders non-protected, click-through child overlays without calling protected layout methods on Blizzard's secure nameplate frames.
  - Guards all `SetCVar` writes behind `InCombatLockdown()` (deferring to `PLAYER_REGEN_ENABLED`) and `pcall`, and respects Blizzard's instance lockout on friendly nameplates inside dungeons and raids.

## Classic Era's 20-Yard Nameplate Cap & Long-Range World Names

Blizzard hard-caps `nameplateMaxDistance` at **20 yards** on **WoW Classic Era (`_forever_`)** (versus 41 yards on TBC+/Retail). `wow-nameplates` addresses this in two ways:

1. **Inside 20 Yards (Nameplates):** Sets `nameplateMaxDistance` to the client ceiling (`20` on Classic Era, `41` on TBC+/Retail), enables `nameplateShowAll` and `nameplateShowFriendlyNPCs`, and eliminates distance shrink/fade (`nameplateMinScale = 1`, `nameplateMinAlpha = 1`, `nameplateNotSelectedAlpha = 1`) so plates stay crisp and full-size right to the edge of range.
2. **Beyond 20 Yards (Floating 3D World Names):** Enables floating world-name CVars (`UnitNameNPC`, `UnitNameHostleNPC`, `UnitNameFriendlySpecialNPCName`, `UnitNameInteractiveNPC`, `UnitNameEnemyPlayerName`, `UnitNameFriendlyPlayerName`) with a crisp, subtle `WorldTextMinSize` (default `5`, configurable `0`–`14`) so distant mobs and town NPCs stay readable without turning chunky or blurry.

## Installation

Copy the `wow-nameplates` folder into your WoW Classic Forever AddOns directory:

```text
C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns\wow-nameplates
```

Verify the folder directly contains `wow-nameplates.toc`, `Core.lua`, `Nameplates.lua`, and `Options.lua`, then restart WoW or run `/reload`.

## Slash Commands

Both `/wnp` and `/wownameplates` are supported:

| Command | Action |
| --- | --- |
| `/wnp` or `/wnp options` | Open the Blizzard Settings / Interface Options panel |
| `/wnp npcmode` | Toggle Friendly NPC Name-Only mode |
| `/wnp subtitles` | Toggle NPC role subtitles |
| `/wnp services` | Toggle service-only subtitle filter (hides non-service titles like guards) |
| `/wnp worldnames` | Toggle long-range (`>20 yd`) floating world-name boost |
| `/wnp status` | Print version, client range cap, active CVars, plate count, and cache stats |
| `/wnp debug` | Print detailed CVar values, `C_NamePlate` count, and target plate/overlay diagnostics |
| `/wnp reset` | Reset all addon settings to defaults |
| `/wnp reset-cvars` | Restore Blizzard default values for all managed nameplate & world-name CVars |
| `/wnp help` | Show slash command list |

## License

MIT — see [LICENSE](LICENSE).
