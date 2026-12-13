"""Save this PC's addon options into _Settings, without private data.

    python export.py                                  one account/realm/character
    python export.py --account A --realm R --character C

Run it with the game closed: WoW writes the options when you log out.
Needs Python 3 with lupa (README, "Developer tools").

Only the files and variables listed below are copied, so progress, caches and
other players' names stay out. Anything not listed is reported; add it here if
it holds options. Character and realm names become {{CHARACTER}} and
{{REALM}}, which setup.ps1 fills in again.
"""

import argparse
import pathlib
import re
import shutil
import sys

from lupa.lua51 import LuaRuntime, lua_type

HERE = pathlib.Path(__file__).resolve().parent


class Empty:
    """Marker: keep the key, but with an empty table."""


# ---------------------------------------------------------------------------
# What to save. Each variable maps to None (copy whole) or a cleaning function.


def emptied(*keys):
    def clean(table):
        for key in keys:
            if key in table:
                table[key] = {}
        return table

    return clean


def without(*keys):
    def clean(table):
        for key in keys:
            table.pop(key, None)
        return table

    return clean


def atlasloot_wishlist(table):
    table["Shared"] = {}
    for name in table.get("Own", {}):
        table["Own"][name] = {}
    return table


def atlasquest(table):
    # Ticked-off quests are progress, not options.
    for options in table.values():
        if isinstance(options, dict):
            for key in [k for k in options if str(k).startswith("AQFinishedQuest")]:
                del options[key]
            if "AQAutoFinished" in options:
                options["AQAutoFinished"] = {}
    return table


def shopping_lists(lists):
    for entry in lists.values():
        if entry.get("isRecents"):
            entry["items"] = {}
    return lists


def ignore_list(table):
    emptied("ignoreList", "notes", "dateList", "factionList", "typeList",
            "expList", "delList", "syncInfo")(table)
    for key in ("filterCount", "filterBlockedLast"):
        table[key] = {i: 0 for i in table.get(key, {})}
    table["filterBlocked"] = {i: {} for i in table.get("filterBlocked", {})}
    table["filterTotal"] = 0
    return table


def postal(table):
    # The address book holds other players' names.
    for scope in ("profiles", "global"):
        entries = table.get(scope, {})
        for entry in entries.values() if scope == "profiles" else [entries]:
            if isinstance(entry, dict) and isinstance(entry.get("BlackBook"), dict):
                emptied("contacts", "recent", "alts")(entry["BlackBook"])
    return table


def questie(table):
    # Most of this file is a database cache that Questie rebuilds by itself.
    active = set(table.get("profileKeys", {}).values()) | {"Default"}
    profiles = {
        name: without("dailyResetTime", "weeklyResetTime", "isInitialLogin")(profile)
        for name, profile in table.get("profiles", {}).items()
        if name in active
    }
    kept = ("tutorialObjectiveTypeChosen", "journeyKeybindDefaultApplied")
    return {
        "profileKeys": table.get("profileKeys", {}),
        "profiles": profiles,
        "global": {k: v for k, v in table.get("global", {}).items() if k in kept},
    }


ACCOUNT = {
    "ACP": {"ACP_Data": None},
    "AtlasLoot": {"AtlasLootDB": None, "AtlasLootWishList": atlasloot_wishlist},
    "AtlasLootFu": {"AtlasLootFuDB": None},
    "AtlasLootRevival": {"AtlasLootRevivalDB": None},
    "AtlasQuest": {"AtlasQuest_Options": atlasquest},
    "Attune": {"Attune_DB": emptied("toons", "logs", "raidPlans", "survey")},
    "Auctionator": {
        "AUCTIONATOR_SAVEDVARS": None,
        "AUCTIONATOR_SHOPPING_LISTS": shopping_lists,
        "AUCTIONATOR_STACKING_PREFS": None,
        "AUCTIONATOR_SCAN_MINLEVEL": None,
        "AUCTIONATOR_DB_MAXITEM_AGE": None,
        "AUCTIONATOR_DB_MAXHIST_AGE": None,
        "AUCTIONATOR_DB_MAXHIST_DAYS": None,
    },
    "GlobalIgnoreList": {"GlobalIgnoreDB": ignore_list},
    "MBB": {"MBB_FirstRun": None, "MBB_DB": None, "MBB_GlobalOptions": None},
    "Postal": {"Postal3DB": postal},
    "Questie-335": {"QuestieConfig": questie},
    "QuestsInChains": {"QuestsInChainsDB": None},
    "TinyDPS": {"tdps": None},
    "TinyPad": {"TinyPadSettings": None},  # not TinyPadPages: your notes
    "WDM": {"WDMdb": None},
}

CHARACTER = {
    "Atlas": {"AtlasOptions": None},
    "AtlasLoot": {
        "AtlasLootCharDB": emptied("SearchResult"),
        "AtlasLootFilterDB": None,
    },
    "Attune": {"AttuneLastViewed": None, "TreeExpandStatus": None},
    "Auctionator": {
        name: None
        for name in (
            "AUCTIONATOR_SHOW_ST_PRICE", "AUCTIONATOR_ENABLE_ALT",
            "AUCTIONATOR_OPEN_FIRST", "AUCTIONATOR_OPEN_BUY",
            "AUCTIONATOR_OPEN_ALL_BAGS", "AUCTIONATOR_DEF_DURATION",
            "AUCTIONATOR_SHOW_TIPS", "AUCTIONATOR_V_TIPS",
            "AUCTIONATOR_A_TIPS", "AUCTIONATOR_D_TIPS",
            "AUCTIONATOR_SHIFT_TIPS", "AUCTIONATOR_DE_DETAILS_TIPS",
            "AUCTIONATOR_DEFTAB",
        )
    },
    "MBB": {"MBB_Options": None, "MBB_Exclude": None},
}

# Files with nothing to save: the game's own, or only progress and runtime data.
IGNORED_ACCOUNT = {"Blizzard_CombatLog"}
IGNORED_CHARACTER = {"Blizzard_TimeManager", "GlobalIgnoreList", "Questie-335",
                     "QuestsInChains", "TinyDPS"}

# Plain files: which addons are ticked, moved frame positions, key bindings.
PLAIN_ACCOUNT = ["bindings-cache.wtf"]
PLAIN_CHARACTER = ["AddOns.txt", "layout-local.txt", "bindings-cache.wtf"]


# ---------------------------------------------------------------------------
# Lua in, Lua out


def to_python(value):
    if lua_type(value) == "table":
        return {to_python(k): to_python(v) for k, v in value.items()}
    if isinstance(value, float) and value.is_integer():
        return int(value)
    if lua_type(value) is not None:
        raise ValueError("cannot save a Lua " + lua_type(value))
    return value


def quote(text):
    for old, new in (("\\", "\\\\"), ('"', '\\"'), ("\n", "\\n"),
                     ("\r", "\\r"), ("\0", "\\000")):
        text = text.replace(old, new)
    return f'"{text}"'


def literal(value, depth=0):
    if value is True or value is False:
        return "true" if value else "false"
    if isinstance(value, str):
        return quote(value)
    if isinstance(value, (int, float)):
        return repr(value) if isinstance(value, int) else f"{value:.17g}"
    pad = "\t" * (depth + 1)
    keys = sorted(value, key=lambda k: (isinstance(k, str), k))
    lines = [f"{pad}[{literal(k)}] = {literal(value[k], depth + 1)},\n" for k in keys]
    return "{\n" + "".join(lines) + "\t" * depth + "}"


def anonymise(value, names):
    """Replace exact character/realm strings, in keys and values."""
    if isinstance(value, dict):
        return {anonymise(k, names): anonymise(v, names) for k, v in value.items()}
    return names.get(value, value) if isinstance(value, str) else value


# ---------------------------------------------------------------------------


def find_character(wow, args):
    found = [
        (account.name, realm.name, char.name)
        for account in (wow / "WTF" / "Account").iterdir() if account.is_dir()
        for realm in account.iterdir() if realm.is_dir() and realm.name != "SavedVariables"
        for char in realm.iterdir() if char.is_dir()
    ]
    wanted = [
        f for f in found
        if (not args.account or f[0].lower() == args.account.lower())
        and (not args.realm or f[1].lower() == args.realm.lower())
        and (not args.character or f[2].lower() == args.character.lower())
    ]
    if len(wanted) != 1:
        listing = "\n".join("  " + " / ".join(f) for f in found) or "  (none)"
        sys.exit("Pick one with --account, --realm and --character:\n" + listing)
    return wanted[0]


def export_scope(source, target, wanted, ignored, names, unknown):
    for path in sorted(source.glob("*.lua")):
        addon = path.stem
        if addon in ignored:
            continue
        if addon not in wanted:
            unknown.append(f"{path.parent.parent.name}\\{path.name} (whole file)")
            continue
        lua = LuaRuntime(encoding="latin-1")
        before = set(lua.globals().keys())
        lua.execute(path.read_bytes().decode("latin-1"))
        chunks = []
        for name, clean in wanted[addon].items():
            raw = lua.globals()[name]
            if raw is None:
                continue
            value = to_python(raw)
            if clean:
                value = clean(value)
            chunks.append(f"{name} = {literal(anonymise(value, names))}\n")
        known = set(wanted[addon]) | DROPPED.get(addon, set())
        for name in set(lua.globals().keys()) - before - known:
            unknown.append(f"{addon}: {name}")
        if chunks:
            target.mkdir(parents=True, exist_ok=True)
            (target / path.name).write_bytes(("\n" + "".join(chunks)).encode("latin-1"))


# Variables left out on purpose (progress, history, caches, notes).
DROPPED = {
    "AtlasLoot": {"AtlasLootOptions"},
    "Attune": {"AttuneCompletedQuests"},
    "Auctionator": {
        "AUCTIONATOR_PRICING_HISTORY", "AUCTIONATOR_PRICE_DATABASE",
        "AUCTIONATOR_LAST_SCAN_TIME", "AUCTIONATOR_TOONS",
        "AUCTIONATOR_DC_PAUSE", "AUCTIONATOR_DE_DATA", "AUCTIONATOR_DE_DATA_BAK",
    },
    "Questie-335": {"QuestieProfilerEnabled", "QuestieConfigCharacter"},
    "TinyPad": {"TinyPadPages"},
}


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--wow-root", type=pathlib.Path)
    parser.add_argument("--account")
    parser.add_argument("--realm")
    parser.add_argument("--character")
    args = parser.parse_args()

    wow = args.wow_root or next(
        (p for p in HERE.parents if (p / "WTF" / "Account").is_dir()), None)
    if not wow:
        sys.exit("No WTF\\Account folder found; pass --wow-root.")
    account, realm, char = find_character(wow, args)

    # The files are read byte for byte, so compare names as UTF-8 bytes.
    def raw(text):
        return text.encode("utf-8").decode("latin-1")

    names = {
        raw(f"{char} - {realm}"): "{{CHARACTER}} - {{REALM}}",
        raw(f"{char}-{realm}"): "{{CHARACTER}}-{{REALM}}",
        raw(char): "{{CHARACTER}}",
        raw(realm): "{{REALM}}",
    }

    account_dir = wow / "WTF" / "Account" / account
    char_dir = account_dir / realm / char
    for sub in ("account", "character"):
        shutil.rmtree(HERE / sub, ignore_errors=True)

    unknown = []
    export_scope(account_dir / "SavedVariables", HERE / "account" / "SavedVariables",
                 ACCOUNT, IGNORED_ACCOUNT, names, unknown)
    export_scope(char_dir / "SavedVariables", HERE / "character" / "SavedVariables",
                 CHARACTER, IGNORED_CHARACTER, names, unknown)
    for source, target, files in (
        (account_dir, HERE / "account", PLAIN_ACCOUNT),
        (char_dir, HERE / "character", PLAIN_CHARACTER),
    ):
        for name in files:
            path = source / name
            if path.is_file() and path.stat().st_size:
                target.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, target / name)

    # Refuse to leave a private name behind.
    private = re.compile(
        rb"(?i)\b(" + b"|".join(re.escape(n.encode("utf-8")) for n in (account, char))
        + rb")\b")
    written = [p for sub in ("account", "character")
               for p in (HERE / sub).rglob("*") if p.is_file()]
    leaks = [p for p in written if private.search(p.read_bytes())]
    if leaks:
        for path in leaks:
            path.unlink()
        sys.exit("Removed, because they still named the account or character: "
                 + ", ".join(str(p.relative_to(HERE)) for p in leaks))

    print(f"saved {len(written)} files to {HERE}")
    for item in unknown:
        print("not saved, not listed in export.py:", item)


if __name__ == "__main__":
    main()
