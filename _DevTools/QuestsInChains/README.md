# QuestsInChains data generator

`gen_data.py` writes the `QuestsInChains_Data` addon (all WotLK quests, zones and sections) from the
Questie-335 addon in this repository. It runs Questie's own database code in Lua 5.1 through
[lupa](https://pypi.org/project/lupa/) (`questie_env.lua` fakes the few WoW APIs it touches), so the
data includes Questie's corrections and blacklist exactly as Questie applies them in game.

Requirements: Python 3 with `pip install lupa` (2.x, which includes Lua 5.1).

Regenerate (from this folder):

    python gen_data.py            # write ../../QuestsInChains_Data, then check it
    python gen_data.py --check    # load the written files in TOC order and check them only
    python gen_data.py --compare  # compare with the 1.3 Data.lua (git rev 8fe290b), write nothing

Besides Questie's blacklist, the data leaves out the quests nobody can take (`INTERNAL_QUESTS`: the
dungeon finder's tracking quests, the Argent Tournament's markers, test and removed quests). The
one-time world events Questie hides (the AQ War Effort, the Scourge Invasion) are world events here.
The QuestSorts no class, profession or event section takes (Tournament, Legendary, ...) are zones
with a negative ID, and the quests of no list at all are the zone "Other quests" (ID 0).

The output is deterministic: the same Questie-335 gives byte-identical files. After a Questie-335
update, bump `QUESTIE_VERSION` in `gen_data.py`, regenerate, and commit the changed data files.
The instance table (AtlasQuest slots) is copied from the old `QuestsInChains/Data.lua`, read with
`git show 8fe290b:QuestsInChains/Data.lua` when that file is no longer in the tree.

## Tests

`run_tests.py` runs the addon's Lua in a WoW 3.3.5a stand-in (`harness/`, Lua 5.1 through lupa, the
same requirement as above) and drives it like a player: it clicks, hovers, types, scrolls, drags and
fires events. No game client is needed.

    python run_tests.py                  # every tests_*.lua in this folder
    python run_tests.py tests_v1.lua     # one file
    python run_tests.py -k search        # only tests whose name contains "search"
    python run_tests.py --isolate        # each test in a fresh Lua state (catches order dependence)
    python run_tests.py --list           # list the tests
    python run_tests.py -v               # also show harness warnings of passing tests

Each test prints `PASS` or `FAIL` with the Lua traceback. The exit code is 0 when all pass, 1 when a
test fails and 2 when a test file cannot be set up.

`tests_v1.lua` holds smoke tests of version 1.3 (a copy in `harness/fixtures/qic13`, taken from git).
They cover loading, login, `/qic`, every instance in the menu, a click on every list row, `Chain.Build`
for every quest on both factions, details, search, resizing and status changes.

The 2.0 tests run with the real generated data (`QuestsInChains_Data`), each file as another character:

- `tests_v2.lua`: a level 18 human warrior in Westfall on first login. The data loads only when
  needed, and exactly once. The data's references and sections resolve, and the instances and 1.3's
  quests are unchanged. Every category and section opens from its menu. The file also checks:
  - row colours, steps and clicks (rows, cards, details rows)
  - search, including section rows that open their section
  - the progress bar, My class/race, Hide completed and sorting
  - saved-variable migration and validation, the slash commands and the Chain buttons
  - TomTom waypoints (AddZWaypoint's c, z, x, y) and the breadcrumb, reputation and event lines
  - 1.3's instance behaviour, ported from `tests_v1.lua`
  - "Available now" against every rule of the spec, cross-checked over all quests
  - `Chain.Build` for every quest, resizing, and the measurements: lines starting `PERF`.
- `tests_v2_horde.lua`: a level 30 tauren druid with 1.3's saved variables (version 1). It checks the
  migration, the Chain button before the data loads, every section on the Horde side, "Available now"
  and a level up.
- `tests_v2_dk.lua`: a level 58 blood elf death knight in the Scarlet Enclave, with version 2 saved
  variables that name sections the data does not have.
- `tests_v2_draenei.lua`: a level 62 draenei paladin in Shattrath City after a /reload, with a quest
  under a collapsed quest log header and the character's saved memory of it. It checks the
  reputations of factions the character has not met (the Aldor and the Scryers by race, the factions
  that start below neutral, collapsed reputation headers), the one-time world events (the AQ War
  Effort, the Scourge Invasion), that quests nobody can take are not in the data, and level 80's
  "Available now".
- `tests_v2_nodata.lua`: the data addon disabled. The window opens empty and says why, and every
  later try says it again (at most once every 3 seconds).

`v2_lib.lua` is the helpers these files share. Some of them restate the spec's rules (which rows a
section shows, why a quest is not "Available now") so the tests can compare the addon against them.
A test file loads it with `local L = H.LoadLib("v2_lib.lua", ns)`. `H.LoadLib(name, ...)` runs a Lua
file from the test file's folder in the tests' environment, and tracebacks show its lines.

What the harness has:

- `harness/bit.lua`: a pure-Lua `bit` library (band, bor, bxor, bnot, lshift, rshift, arshift, mod).
- `harness/widgets.lua`: frames, textures, font strings, buttons, check buttons, edit boxes, scroll
  frames, sliders and status bars, plus a layout engine. Anchors resolve to screen rectangles on a
  1366x768 UIParent, and `SetClampedToScreen` is honoured. Hit testing follows strata, frame level
  and scroll-frame clipping. `click` fails when another frame covers the target.
- `harness/framexml.lua`: the default UI's templates and helpers (UIPanelButtonTemplate,
  UICheckButtonTemplate, InputBoxTemplate, UIPanelScrollFrameTemplate, FauxScrollFrame_*,
  GameTooltip, UISpecialFrames, CloseMenus, CloseAllWindows and others).
- `harness/wowapi.lua`: the game state and the API for it: player, zones and map, quest log,
  completed quests (`QueryQuestsCompleted`), items, skills, factions, chat, CVars and the clock.
  The default frames are here too (ChatFrame1, Minimap, QuestLogFrame), and a fake TomTom
  (`H.InstallTomTom()`).
- `harness/loader.lua`: TOC parsing and loading with the varargs `(name, ns)`, saved variables,
  `Bindings.xml`, `LoadAddOn` with dependencies and disabled addons, events, `OnUpdate` and timers.
- `harness/testlib.lua`: the functions a test file sees, listed below.

Rules of the stand-in world:

- Calling a global the harness does not define fails with an error that names the missing API.
  Reading one gives `nil`, so optional addons can be detected.
- Errors in script handlers are caught as in the game and fail the test at its next action.

A test file boots the game with `H.Boot{ addons = {...}, paths = {...}, player = {...}, saved = {...},
completed = {...}, questLog = {...}, tomtom = true }`, then declares tests:

    test("name", function()
        slash("/qic")
        click(SomeButton); hover(f); wheel(f, -1); drag(f, dx, dy)
        type(editBox, "text"); press(editBox, "ENTER"); escape()
        fire("QUEST_LOG_UPDATE"); tick(); advance(2.5)
        has(visibleText(frame), "Deadmines"); eq(a, b); ok(cond, "message")
    end)

These actions work on the player's state:

- `H.SetLevel`, `H.SetZone`, `H.AcceptQuest`, `H.CompleteQuest`
- `H.SetQuestLog`, `H.SetCompleted`, `H.OpenQuestLog`
- `H.SetSkills`, `H.SetFactions`, `H.SetShift`

The harness only approximates the game in places:

- Text width is estimated as 0.55 x font size per character.
- The UI scale is not applied.
- `OnSizeChanged` and scroll-range updates arrive after the action, not inside it.
- `GetQuestGreenRange` is an approximation of the client's table.

Do not trust layout pixels to the last unit.
