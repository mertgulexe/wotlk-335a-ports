# wotlk-335a-ports

A personal hobby collection of World of Warcraft **3.3.5a** (Wrath of the Lich King, build 12340) addons.
A few were ported or fixed to work on the 3.3.5a client. The rest are unmodified copies, kept here only as a backup.

## Ported, fixed or modified

| Addon | Original author(s) | Status | What changed |
|---|---|---|---|
| AtlasLootRevival | AtlasLoot Revival contributors | **Ported** | Works on 3.3.5a, with all WotLK dungeons and raids added. The WotLK loot data comes from AtlasLoot Enhanced. Inside an instance, the map opens on the floor you're on. Details are in [`CHANGES_3.3.5a.md`](AtlasLootRevival/CHANGES_3.3.5a.md). |
| TinyPad | Gello | **Ported** | Works on 3.3.5a and keeps notes from older TinyPad versions. Adds the Roboto Mono font (SIL Open Font License) and fixes typing Turkish letters. |
| GlobalIgnoreList | IceyPop | **Ported** | Works on 3.3.5a. Chat filters you edit stay edited, and there's no chat message at login. Also fixes a game freeze caused by a filter ending in "not", and errors in the ignore list. |
| MBB (MinimapButtonBag-Reborn) | GrazyMonster; based on MinimapButtonBag by karlsnyder, vallantv and SkunFly | **Ported** | Works on 3.3.5a: collects the minimap icons into one button. Icons are gathered before the loading screen ends, and the button circles the minimap edge when dragged. Adds an option to hide its tooltip. Details are in [`CHANGES_3.3.5a.md`](MBB/CHANGES_3.3.5a.md). |
| WDM (WoW Dungeon Maps) | Trimitor | **Fixed** | Opening the map in combat no longer causes "Interface action failed". Clicking a dungeon or raid entrance on the world map shows that instance's map, with its floors. Needs the map files listed under [Requirements](#requirements). |
| Atlas (1.17.0) | Dan Gilbert and the Atlas team | **Fixed** (awaiting in-game test) | After one of Atlas's dropdown menus had been used, opening the world map in combat showed "Interface action failed". The dropdowns now open Atlas's own list instead of Blizzard's shared one; they look and work the same. Details and the few differences are in [`CHANGES_3.3.5a.md`](Atlas/CHANGES_3.3.5a.md). |
| AtlasLoot (v5.11.04) | Hegarol and the AtlasLoot team | **Modified** (awaiting in-game test) | One call in its Atlas integration now uses Atlas's own dropdown list instead of Blizzard's. It belongs to the Atlas fix above; update the two together. AtlasLoot's own option dropdowns are unchanged. |
| Auctionator | Zirco | **Modified** | The "Scan AH" button in the profession window is removed. |
| AuctionatorMiniFeatures | ckaotik | **Fixed** | Fixes an error at load. |
| Attune | CixiDelmont, Yvely | **Modified** | No chat message at login. The minimap icon appears right at login instead of after the server sends quest data. |
| AtlasQuest | Thandrenn | **Modified** | Quests you complete are ticked as finished automatically, at login and after each turn-in. Boxes you untick by hand stay unticked. |
| Cell (r279, WotLK build): raid-style party and raid frames | enderneko; WotLK build by NoM0Re | **Modified** | Minimap button: right-click opens the options window, left-click hides or shows the party/raid frames (not in combat; they come back after `/reload`). |
| TinyDPS (0.84, the last 3.3.x version) | Sideshow | **Modified** | Middle-click on the window switches between damage and healing. Resetting the data is now Ctrl + middle-click. The window shows Overall (all fights) by default and stays on it after a reset, including the automatic reset when you join a group; upstream switched back to the current fight each time. When you hide the window (minimap button or `/tdps`), it stays hidden, even in combat or after `/reload`, until you show it again the same way. |
| Questie-335 | Aldori and the original Questie team | **Modified** | Minimap and world-map buttons: left-click hides or shows Questie, and Ctrl + left-click opens or closes the My Journey window. Shift + left-click (options), right-click (menu) and Ctrl + right-click (hide the minimap button) are unchanged. No longer causes "Interface action failed because of an AddOn" when you log in or reload during combat. Loads faster at login: the item, NPC, object and quest names for languages other than English are no longer loaded. On a client in another language those names show in English; to get them back, remove the `# ` in front of the four `Localization\lookups\Wotlk\` lines in `Questie-335.toc`. |

## Made here

| Addon | Status | What it does |
|---|---|---|
| QuestsInChains (with QuestsInChains_Data) | **New**, 2.0 awaiting in-game test (1.3 tested) | Shows the whole quest chain of a quest: what comes before it, what it leads to, and the quests those need. Finished, active, available and locked quests are marked from your completed quests and quest log. Version 2.0 covers every WotLK quest in Questie-335's database (about 8,300), not only the dungeon, raid and battleground quests AtlasQuest lists. A category menu chooses what the list shows: **Available now** (the quests your character can take right now, grouped by zone with your current zone first), **Dungeons & raids** (as in 1.3, with AtlasQuest's quest lists), **Zones** (by continent), **Class quests**, **Professions**, **World events** and **Factions**. The details show where a quest starts and ends, with a **Waypoint** button for TomTom, plus breadcrumbs, required reputation and the world event. Open it with `/qic` (`/qic available` for Available now), the minimap button, or the **Chain** button on AtlasQuest's quest page and in the quest log. The look follows QuestWeaver (a TBC Classic addon). Kept from 1.3: level ranges, sorting by name or level, a search over every quest and section name, "My class/race", "Hide completed", a progress bar, a resizable window and AtlasQuest's quest colours (legend: the "i" button). The quest data lives in the load-on-demand addon `QuestsInChains_Data`, loaded the first time the window opens; keep both enabled. It is generated from Questie-335 and AtlasQuest by [`_DevTools/QuestsInChains/gen_data.py`](_DevTools/QuestsInChains), which also holds the test harness. |

## Unmodified (backups)

These are stock copies, untouched:

| Addon | Original author(s) |
|---|---|
| !Astrolabe | Esamynn, Trimitor |
| ACP (Addon Control Panel) | sylvanaar, Rophy, Saien |
| AllStats | Ganoran |
| Atlas_Battlegrounds, Atlas_DungeonLocs, Atlas_OutdoorRaids, Atlas_Transportation (map plugins for Atlas) | Dan Gilbert and the Atlas team |
| AtlasLootFu, AtlasLoot_BurningCrusade, AtlasLoot_Crafting, AtlasLoot_OriginalWoW, AtlasLoot_WorldEvents, AtlasLoot_WrathoftheLichKing (AtlasLoot's modules) | Hegarol and the AtlasLoot team |
| GearScoreLite | Mirrikat45 & Leo |
| LibMapData-1.0 (library file only: no .toc, so the game doesn't load it, and no addon here uses it) | (no author listed) |
| Postal | Xinhuan |
| TomTom (r240, the 3.3.x release) | jnwhiteh (Cladhaire) |

## Installing

This repository is the whole `World of Warcraft\Interface\AddOns` folder: clone it, copy the map patch once, and play.

**1. Get the addons.** If you don't have an `AddOns` folder yet, run this in `World of Warcraft\Interface`:

```
git clone https://github.com/mertgulexe/wotlk-335a-ports.git AddOns
cd AddOns
```

If you already have one, run this inside `World of Warcraft\Interface\AddOns`. Files from the repo overwrite addons with the same name. Old files they no longer use stay behind but aren't loaded; for a clean copy, delete those addon folders first. Other folders, including the game's `Blizzard_*` folders, are left alone:

```
git init
git remote add origin https://github.com/mertgulexe/wotlk-335a-ports.git
git fetch origin main
git checkout -f -B main origin/main
```

If you run these again, ignore "remote origin already exists".

**2. Copy the dungeon map patch** (enUS client), from inside the `AddOns` folder. In Command Prompt or PowerShell:

```
copy "_WDM-patch\enUS\*.MPQ" "..\..\Data\enUS\"
```

In Git Bash:

```
cp _WDM-patch/enUS/*.MPQ ../../Data/enUS/
```

Or copy the two files from `_WDM-patch\enUS` into `World of Warcraft\Data\enUS` in File Explorer.

If that folder already has files named `patch-enUS-M.MPQ` or `patch-enUS-N.MPQ`, skip this step: some HD clients come with their own dungeon map patches under these names, and copying would overwrite them.

**3. HD client only: copy the character window and world map fixes.** Skip this on a normal client: one of the two files is a changed copy of the HD client's own character window, and would give a normal client the wrong window size. From inside the `AddOns` folder, in Command Prompt or PowerShell:

```
xcopy /I "_HDClient-fix\FrameXML" "..\FrameXML"
```

If the game is running, close it and start it again: `/reload` does not pick up new files. Details are under [HD client fixes](#hd-client-fixes).

**4. Start the game.** To update later, close the game and run `git pull` in the `AddOns` folder. If the pull changes files in `_WDM-patch`, do step 2 again (unless you skipped it), and the same for `_HDClient-fix` and step 3. If it says untracked files would be overwritten, delete the files it lists and run it again.

## Requirements

**WDM** and **AtlasLootRevival** use Trimitor's Classic & TBC dungeon map patch. The enUS files are included in [`_WDM-patch/enUS`](_WDM-patch/enUS) and go into `World of Warcraft\Data\enUS\` (step 2 above):

- `patch-enUS-M.MPQ`: the main patch with the Classic and TBC dungeon maps.
- `patch-enUS-N.MPQ`: optional cave and mine maps (beta).

For other client languages, get `patch-<locale>-M.MPQ` and `patch-<locale>-N.MPQ` from **[Trimitor/WDM-patch](https://github.com/Trimitor/WDM-patch)** (Releases) and put them in `Data\<locale>\`. WDM's original source is [Trimitor/WDM-addons](https://github.com/Trimitor/WDM-addons). Without the map patch, AtlasLootRevival still works, but its Classic and TBC instances show no map.

## HD client fixes

**Character window:** [`_HDClient-fix/FrameXML/CharacterFrame.lua`](_HDClient-fix/FrameXML/CharacterFrame.lua) is for 3.3.5a HD clients whose `patch-enUS-9.MPQ` resizes the character window (its `CharacterFrame.lua` has a function called `characterframe_toggle_size`). On those clients, opening or closing the character window in combat could show "Interface action failed because of an AddOn", for example with the HD client's own UnitFrameLayers addon. The window is now resized before the code that addons can affect, so the game no longer blocks it. Nothing else is changed.

**World map:** [`_HDClient-fix/FrameXML/WorldMapFrame.lua`](_HDClient-fix/FrameXML/WorldMapFrame.lua) is Blizzard's own file from `patch-enUS-3.MPQ` with two lines changed. Ticking or unticking "Show Quest Objectives" on the world map in combat could show the same message. The HD client's CompactRaidFrame addon leaves values behind in Blizzard's shared dropdown menu, and the map read them at login, which later made the game block the map in combat. The two calls that could pass this on now go through Blizzard's `securecall`, which keeps it away from the map. Tested in game.

Both go into `World of Warcraft\Interface\FrameXML\` (step 3 above). To undo one, delete its file from that folder and restart the game.

## Disclaimer

- **I don't own any of these addons** (except QuestsInChains, made here). All credit and rights belong to their original authors, listed above, and to the creators of the font and data added to some of them. Thank you to every one of them for their work.
- QuestsInChains uses quest data from Questie-335 (GPL) and AtlasQuest (GPL), and takes its look from QuestWeaver by the QuestWeaver Team; none of QuestWeaver's code or files are included.
- The changes here are a **hobby project**, made for personal use and shared as-is, without any warranty.
- This repository is not affiliated with or endorsed by the addon authors or Blizzard Entertainment. World of Warcraft is a trademark of Blizzard Entertainment.
- Each addon keeps its original license, and added parts keep theirs: AtlasLootRevival's WotLK data comes from GPL-licensed sources (AtlasLoot Enhanced, Questie), and TinyPad's Roboto Mono font is under the SIL Open Font License. MinimapButtonBag-Reborn itself is public domain (Unlicense). Where an addon ships without a license, all rights remain with its author.
- **If you are an author** and want your addon removed or credited differently, please open an issue and it will be taken care of.
