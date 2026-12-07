#!/usr/bin/env python3
"""gen_data.py: generates the QuestsInChains_Data addon from Questie-335's WotLK database.

Questie's own Lua builds the database (lupa, Lua 5.1): the WotLK DB strings, the classic/TBC/WotLK and
AzerothCore correction files and the blacklist, the way Questie does it in game (QuestieInit's
loadFullDatabase -> QuestieCorrections:Initialize). questie_env.lua next to this file fakes the WoW API
those files touch. The instance table (AtlasQuest's slots) is copied from QuestsInChains 1.3's Data.lua
(read from git), which is also the regression oracle of --compare.

    python gen_data.py            write QuestsInChains_Data/ and check it
    python gen_data.py --compare  compare the records with QuestsInChains 1.3's Data.lua
    python gen_data.py --check    only check the files in QuestsInChains_Data/
"""
import math
import os
import subprocess
import sys
import time
from collections import defaultdict

from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))  # the AddOns folder (the repository)
QUESTIE = os.path.join(ROOT, "Questie-335")
OUT_DIR = os.path.join(ROOT, "QuestsInChains_Data")
TOC_NAME = "QuestsInChains_Data.toc"
QUESTIE_VERSION = "9.9.4-335"
# QuestsInChains 1.3, the last version with the generated Data.lua (the source of ns.instances)
OLD_DATA_REV = "8fe290b"
OLD_DATA_PATH = "QuestsInChains/Data.lua"

DATA_VERSION = 2
CHUNK = 400            # quests per QuestsInChains_LoadData function (Lua 5.1's per-function limits)
QUESTS_PER_FILE = 2000

# QuestieCorrections' expansion flags (blacklist and QuestieEvent values)
TBC_ONLY, CLASSIC_ONLY, WOTLK_ONLY, TBC_AND_WOTLK, CLASSIC_AND_TBC = 1, 2, 3, 4, 7
HIDE_ON_MAP = "HIDE_ON_MAP"
# the one-time world events Questie keeps in tables of their own (QuestieQuestBlacklist), hidden in
# game unless its options show them (showAQWarEffortQuests, showScourgeInvasionQuests): their quests
# are world event quests here, so "Available now" leaves them out and World events lists them
ONE_TIME_EVENTS = (("AQWarEffortQuests", "Ahn'Qiraj War Effort"), ("ScourgeInvasionQuests", "Scourge Invasion"))
# quests nobody can take: the client's tracking quests of the dungeon finder and the world event
# dungeons, the Argent Tournament's marker quests, test and removed quests. Questie keeps them (no
# quest giver: it never shows them); no quest of the data refers to them.
INTERNAL_QUESTS = (set(range(24788, 24792)) | set(range(24881, 24897)) | {24922, 24923} | set(range(25482, 25485))
                   | {13686, 13687, 13700, 13701, 14200}  # Argent Tournament markers
                   | {10383, 25306}                       # "This is a Breadcrumb!", "You're In The Army Gnow!"
                   | {11558})                             # Dangerous Love: Love is in the Air before 3.3
INTERNAL_PREFIX = "ZZOLD"   # Blizzard's prefix of removed quests
DESIGNER_ISLAND = 151       # the developers' test zone


# ---------------------------------------------------------------- running Questie's Lua
# in Questie-335.toc order: the files the database needs (the rest is UI and runtime)
QUESTIE_FILES = """
Modules/QuestieCompat.lua
Compat/Compat.lua
Compat/Corrections.lua
Compat/FactionId.lua
Compat/UiMapData.lua
Compat/AzerothCoreQuestAvailabilityConditions.lua
Compat/AzerothCoreQuestCorrections.lua
Compat/AzerothCoreItemCorrections.lua
Compat/AzerothCoreNPCCorrections.lua
Compat/AzerothCoreObjectCorrections.lua
Database/Zones/zoneTables.lua
Database/Zones/zoneDB.lua
Database/Wotlk/wotlkItemDB.lua
Database/Wotlk/wotlkNpcDB.lua
Database/Wotlk/wotlkObjectDB.lua
Database/Wotlk/wotlkQuestDB.lua
Database/QuestieDB.lua
Database/questDB.lua
Database/objectDB.lua
Database/npcDB.lua
Database/itemDB.lua
Database/Constants.lua
Database/Corrections/AutoTableUpdates.lua
Database/Corrections/QuestieCorrections.lua
Database/Corrections/QuestieItemBlacklist.lua
Database/Corrections/QuestieNPCBlacklist.lua
Database/Corrections/QuestieQuestBlacklist.lua
Database/Corrections/QuestieEvent.lua
Database/Corrections/Automatic/itemStartFixes.lua
Database/Corrections/Automatic/classicQuestReputationFixes.lua
Database/Corrections/classicQuestFixes.lua
Database/Corrections/classicNPCFixes.lua
Database/Corrections/classicItemFixes.lua
Database/Corrections/classicObjectFixes.lua
Database/Corrections/tbcQuestFixes.lua
Database/Corrections/tbcNPCFixes.lua
Database/Corrections/tbcItemFixes.lua
Database/Corrections/tbcObjectFixes.lua
Database/Corrections/wotlkQuestFixes.lua
Database/Corrections/wotlkNPCFixes.lua
Database/Corrections/wotlkItemFixes.lua
Database/Corrections/wotlkObjectFixes.lua
Localization/l10n.lua
Localization/lookups/lookupQuestCategories.lua
Localization/lookups/lookupZones.lua
Modules/QuestieProfessions.lua
Modules/Phasing.lua
Modules/Quest/IsleOfQuelDanas.lua
""".split()

# QuestieInit's loadFullDatabase: the DB strings, then the corrections and the blacklist
INIT_LUA = """
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
for _, key in ipairs({ "npcData", "objectData", "questData", "itemData" }) do
    QuestieDB[key] = assert(loadstring(QuestieDB[key]))()
end
QIC_FACTION = "Alliance"
QuestieLoader:ImportModule("QuestieCorrections"):Initialize()
"""

# the per-faction quest fixes QuestieCorrections:MinimalInit applies as overrides for the player's
# faction, for both factions
FACTION_FIXES_LUA = """
local function fixes(faction)
    QIC_FACTION = faction
    local out = {}
    for _, name in ipairs({ "QuestieQuestFixes", "QuestieTBCQuestFixes" }) do
        for id, data in pairs(QuestieLoader:ImportModule(name):LoadFactionFixes()) do
            out[id] = out[id] or {}
            for k, v in pairs(data) do out[id][k] = v end
        end
    end
    return out
end
QIC_FACTION_FIXES = { A = fixes("Alliance"), H = fixes("Horde") }
QIC_FACTION = "Alliance"
"""


def new_lua():
    return lua51.LuaRuntime(unpack_returned_tuples=True)


def run_chunk(L, src, name, *args):
    loader = L.eval("function(src, name) local f, e = loadstring(src, name) if not f then error(e, 0) end return f end")
    return loader(src, name)(*args)


def run_file(L, path, *args):
    with open(path, "rb") as f:
        src = f.read()
    return run_chunk(L, src, "@" + os.path.relpath(path, ROOT).replace("\\", "/"), *args)


def to_py(v):
    """A Lua value as Python: a table with the keys 1..n becomes a list, other tables dicts."""
    if lua51.lua_type(v) == "table":
        items = list(v.items())
        n = len(items)
        if n and all(isinstance(k, int) for k, _ in items) and {k for k, _ in items} == set(range(1, n + 1)):
            return [to_py(v[i]) for i in range(1, n + 1)]
        return {k: to_py(x) for k, x in items}
    return v


def as_map(v):
    """A table as {key: value} (to_py made a list of a table keyed 1..n, e.g. spawns in zone 1)."""
    if v is None:
        return {}
    if isinstance(v, list):
        return {i + 1: x for i, x in enumerate(v)}
    return v


def field(rec, i):
    """Field i (1-based) of a Questie record (a list, or a dict when it has nil holes)."""
    if rec is None:
        return None
    if isinstance(rec, dict):
        return rec.get(i)
    return rec[i - 1] if i <= len(rec) else None


class Questie:
    """Questie's corrected WotLK database and lookups, as Python data."""

    def __init__(self):
        t0 = time.time()
        L = new_lua()
        self.L = L
        run_file(L, os.path.join(HERE, "questie_env.lua"))
        for f in QUESTIE_FILES:
            # a file of an addon gets (addonName, addonTable) as its ...
            run_file(L, os.path.join(QUESTIE, f), "Questie-335", L.table())
        L.execute(INIT_LUA)
        L.execute(FACTION_FIXES_LUA)
        mod = L.eval("QIC_MODULES")
        db = mod["QuestieDB"]
        self.db = db
        self.qk = to_py(db.questKeys)
        self.nk = to_py(db.npcKeys)
        self.ok = to_py(db.objectKeys)
        self.quests = {k: to_py(v) for k, v in db.questData.items()}
        self.hidden = to_py(mod["QuestieCorrections"].hiddenQuests)
        blacklist = mod["QuestieQuestBlacklist"]
        self.one_time = {}  # questID -> the name of its one-time world event
        for table, name in ONE_TIME_EVENTS:
            for qid, v in (to_py(blacklist[table]) or {}).items():
                if v:
                    self.one_time.setdefault(qid, name)
        self.faction_fixes = to_py(L.eval("QIC_FACTION_FIXES"))
        self.sort_keys = to_py(db.sortKeys)
        l10n = mod["l10n"]
        self.zone_lookup = to_py(l10n.zoneLookup)
        self.category_lookup = to_py(l10n.questCategoryLookup)
        zp = mod["ZoneDB"].private
        self.area_to_uimap = to_py(zp.areaIdToUiMapId)
        self.dungeons = to_py(zp.dungeons)
        self.subzone_parent = to_py(zp.subZoneToParentZone)
        compat = L.eval("QuestieCompat")
        self.uimap = to_py(compat.UiMapData)
        self.faction_id = to_py(compat.FactionId)
        ev = mod["QuestieEvent"]
        self.event_quests = to_py(ev.eventQuests)
        self.event_dates = to_py(ev.eventDates)
        self.prof_keys = to_py(mod["QuestieProfessions"].professionKeys)
        self._cache = {}
        self.merge_faction_fixes()
        self.find_quest_set()
        self.load_time = time.time() - t0

    def merge_faction_fixes(self):
        """Questie applies its per-faction quest fixes for the player's faction only. The data serves
        both: a fix both factions share is applied; the next quest in the chain and the breadcrumb
        target are kept for either faction (nextQuestInChain 2967 for the Horde and 2977 for the
        Alliance make nx = {2967, 2977}); other one-sided fixes (starters, a reputation reward) keep
        the base value."""
        a, h = self.faction_fixes["A"], self.faction_fixes["H"]
        chain_keys = (self.qk["nextQuestInChain"], self.qk["breadcrumbForQuestId"])
        self.either = {}  # [questID][key] = the IDs of either faction
        for qid in set(a) | set(h):
            if qid not in self.quests:
                continue
            q = self.quests[qid] = as_map(self.quests[qid])
            fa, fh = a.get(qid) or {}, h.get(qid) or {}
            for key in set(fa) | set(fh):
                if key in chain_keys:
                    self.either.setdefault(qid, {})[key] = sorted({v for v in (q.get(key), fa.get(key), fh.get(key)) if v})
                elif key in fa and key in fh and fa[key] == fh[key]:
                    q[key] = fa[key]

    def find_quest_set(self):
        """self.ids: the quests of the data, those with a name that are not blacklisted. The blacklist
        (QuestieCorrections.hiddenQuests: QuestieQuestBlacklist with its expansion flags resolved for
        WotLK, the WotLK auto blacklist, the final Isle of Quel'Danas phase and the 3.3.5 additions)
        hides the world event quests too until QuestieEvent shows them while their event runs; those
        QuestieEvent shows in WotLK count as not blacklisted. HIDE_ON_MAP only hides map pins. Quests nobody can take (INTERNAL_QUESTS, the ZZOLD ones and
        Designer Island's) are left out as well."""
        self.events = {}  # questID -> QuestieEvent's event name
        for e in self.event_quests:
            e = as_map(e)
            hide = e.get(5)
            # QuestieEvent's _IsEventQuestVisible on a WotLK client
            if hide is True or hide in (WOTLK_ONLY, TBC_AND_WOTLK):
                continue
            self.events[e[2]] = e[1]
        self.ids = {qid for qid in self.quests if self.q(qid, "name") and not self.is_blacklisted(qid)}

    def is_internal(self, qid):
        name = self.q(qid, "name") or ""
        return qid in INTERNAL_QUESTS or name.startswith(INTERNAL_PREFIX) or self.q(qid, "zoneOrSort") == DESIGNER_ISLAND

    def is_blacklisted(self, qid):
        if self.is_internal(qid):
            return True
        hide = self.hidden.get(qid)
        return bool(hide) and hide != HIDE_ON_MAP and qid not in self.events

    def entry(self, table, i):
        key = (table, i)
        if key not in self._cache:
            self._cache[key] = to_py(self.db[table][i])
        return self._cache[key]

    def q(self, qid, key):
        return field(self.quests.get(qid), self.qk[key])


# ---------------------------------------------------------------- quest records
ALL_ALLIANCE, ALL_HORDE = 1101, 690
ALL_CLASSES = 1535
QUEST_FLAGS_DAILY, QUEST_FLAGS_WEEKLY = 4096, 32768
SPECIAL_REPEATABLE = 1
BATTLEGROUNDS = {2597, 3277, 3358, 3820, 4384, 4710}  # AV, WSG, AB, EotS, SotA, IoC
HELLFIRE_CITADEL = 3535
# the raids among ZoneDB's dungeons (Questie has no raid flag for an area)
RAIDS = {1977, 2159, 2677, 2717, 3428, 3429, 3456, 3457, 3606, 3607, 3805, 3836, 3845, 3923, 3959, 4075,
         4273, 4493, 4500, 4603, 4722, 4812, 4987}
# the order of a record's fields (the old Data.lua's, the new ones last)
FIELD_ORDER = ["n", "lv", "rl", "fa", "rc", "cl", "zn", "zk", "pre", "ps", "one", "bc", "ex", "lead", "xo",
               "nx", "bf", "st", "en", "ob", "rep", "rp", "sk", "dy", "wk", "mr", "xr", "ev"]
NEW_FIELDS = {"mr", "xr", "ev"}

# ns.CLASS_LIST's order, with UnitClass's file names and Questie's class QuestSort keys
CLASSES = [(1, "WARRIOR", "Warrior", "WARRIOR"), (2, "PALADIN", "Paladin", "PALADIN"),
           (4, "HUNTER", "Hunter", "HUNTER"), (8, "ROGUE", "Rogue", "ROGUE"), (16, "PRIEST", "Priest", "PRIEST"),
           (32, "DEATHKNIGHT", "Death Knight", "DEATHKNIGHT"), (64, "SHAMAN", "Shaman", "SHAMAN"),
           (128, "MAGE", "Mage", "MAGE"), (256, "WARLOCK", "Warlock", "WARLOCK"), (1024, "DRUID", "Druid", "DRUID")]
# ns.PROFESSION_NAME's skill lines (Riding only gets a section when quests require it)
PROFESSIONS = {171: "Alchemy", 164: "Blacksmithing", 333: "Enchanting", 202: "Engineering", 182: "Herbalism",
               773: "Inscription", 755: "Jewelcrafting", 165: "Leatherworking", 186: "Mining", 393: "Skinning",
               197: "Tailoring", 185: "Cooking", 129: "First Aid", 356: "Fishing", 762: "Riding"}
# the profession QuestSort keys of QuestieDB.sortKeys -> skill line (QuestieProfessions.professionKeys)
PROFESSION_SORTS = {"HERBALISM": "HERBALISM", "FISHING": "FISHING", "BLACKSMITHING": "BLACKSMITHING",
                    "ALCHEMY": "ALCHEMY", "LEATHERWORKING": "LEATHERWORKING", "ENGINEERING": "ENGINEERING",
                    "TAILORING": "TAILORING", "COOKING": "COOKING", "FIRST_AID": "FIRST_AID",
                    "INSCRIPTION": "INSCRIPTION", "JEWELCRAFTING": "JEWELCRAFTING"}
# the holiday QuestSort keys (their quests are world event quests even when QuestieEvent lacks them).
# SEASONAL is no event of its own: each of its quests belongs to a holiday (QuestieEvent's, else
# EVENT_OVERRIDES; event_names stops on one without).
HOLIDAY_SORTS = ["LUNAR_FESTIVAL", "LOVE_IS_IN_THE_AIR", "NOBLEGARDEN", "CHILDRENS_WEEK", "MIDSUMMER",
                 "BREWFEST", "HARVEST_FESTIVAL", "HALLOWS_END", "DAY_OF_THE_DEAD", "PILGRIMS_BOUNTY",
                 "WINTER_VEIL", "DARKMOON_FAIRE"]
SEASONAL_SORT = "SEASONAL"
EVENT_OVERRIDES = {11976: "Midsummer"}  # Ice Shards: turned in to Luma Skymother (Ahune)
# the enUS names of factions QuestieCompat.FactionId might lack (it has every one used today)
EXTRA_FACTION_NAMES = {}
FACTION_MIN_QUESTS = 10
# a class mask makes a quest a class quest only when it is this narrow: a quest closed to one class
# (all but death knights: the twin of the death knights' own version) is no class quest
CLASS_QUEST_MAX_CLASSES = 3
# NPCs that Questie's AzerothCore corrections move into the Deeprun Tram, though they stand in or at
# Blackrock Mountain: the place of Questie's classic fixes (area, x, y; no coordinates: None)
NPC_PLACE_FIXES = {8888: (46, 28.96, 28.93),    # Franclorn Forgewright: Burning Steppes
                   14387: (46, 26.4, 24.45),    # Lothos Riftwaker: Burning Steppes
                   16033: (25, None, None)}     # Bodley: inside Blackrock Mountain (no world map zone)
DEEPRUN_TRAM_QUESTS = {6661, 6662}  # the only quests that start or end in the Deeprun Tram
# the continents of ns.CONTINENTS by Questie's continent uiMapIDs (Compat/UiMapData.lua)
CONTINENT_UIMAPS = {1415: 1, 1414: 2, 1945: 3, 113: 4}
OTHER_CONTINENT = 5
# the zone of the quests no other list has (instance quests AtlasQuest does not list, quests without a
# zone): every quest is in some list, so a search result or /qic <id> always has a list to show
OTHER_ZONE_ID, OTHER_ZONE_NAME = 0, "Other quests"
# dungeon entrance areas that have no uiMap in Questie (Blackrock Mountain, Caverns of Time, Auchindoun)
CONTINENT_OVERRIDES = {25: 1, 1941: 2, 3688: 3}


class Coord(float):
    """A map coordinate: always written with one decimal."""


def coord(v):
    """A map coordinate as Questie reads it in game, to one decimal: its DB compiler stores a spawn as
    floor(v * 40.90) (Database/compiler.lua, the "spawnlist" writer) and divides by 40.90 again."""
    return Coord("%.1f" % (math.floor(v * 40.90) / 40.90))


class Builder:
    def __init__(self, qz):
        self.qz = qz
        self.area_name = {}
        for _, areas in sorted(qz.zone_lookup.items()):
            for aid, name in areas.items():
                self.area_name.setdefault(aid, name)
        # instances the zone lookup lacks (Zul'Gurub, Pit of Saron, ...): ZoneDB's dungeon names
        for aid, d in qz.dungeons.items():
            self.area_name.setdefault(aid, field(d, 1))
        self.faction_name = {fid: name for name, fid in qz.faction_id.items()}
        self.faction_name.update(EXTRA_FACTION_NAMES)
        # area -> the kind of an instance: d(ungeon), r(aid), b(attleground)
        self.zone_kind = {}
        for aid, d in qz.dungeons.items():
            kind = "r" if aid in RAIDS else "d"
            self.zone_kind[aid] = kind
            alt = field(d, 2)
            # an instance's alternative area (e.g. Zul'Farrak 978 for 1176) is the same instance, except
            # Hellfire Citadel, the whole complex around the Shattered Halls
            if alt and alt != HELLFIRE_CITADEL:
                self.zone_kind.setdefault(alt, kind)
        for aid in BATTLEGROUNDS:
            self.zone_kind[aid] = "b"
        self.start_area = {}  # questID -> the area of its quest giver (for the continent of a QuestSort)
        # lead: the quests whose next quest in the chain is this one
        self.leads = defaultdict(list)
        for qid in sorted(qz.ids):
            for nx in self.chain_ids(qid, "nextQuestInChain"):
                self.leads[nx].append(qid)

    # -------------------------------------------------------- helpers
    def ids_of(self, qid, key):
        v = self.qz.q(qid, key)
        if v is None or v == 0:
            return []
        if isinstance(v, int):
            return [v]
        return [x for _, x in sorted(as_map(v).items())]

    def chain_ids(self, qid, key):
        """nextQuestInChain / breadcrumbForQuestId with both factions' fixes."""
        either = self.qz.either.get(qid, {}).get(self.qz.qk[key])
        return either if either is not None else self.ids_of(qid, key)

    def zone_name(self, zone):
        if not zone:
            return None
        if zone > 0:
            return self.area_name.get(zone)
        return self.qz.category_lookup.get(zone)

    def faction(self, fid):
        name = self.faction_name.get(fid)
        if not name:
            raise SystemExit("no enUS name for faction %d: add it to EXTRA_FACTION_NAMES" % fid)
        return name

    # -------------------------------------------------------- one quest
    def parents(self, qid, r):
        """The chain fields. Every list is sorted and holds quests of the data only (blacklisted quests
        are left out), except xo (exclusive quests that exist and are not blacklisted but are not in
        the data). A quest is a parent once: bc and lead leave out the quests pre/one have."""
        ids = self.qz.ids
        known = lambda xs: sorted({x for x in xs if x in ids})
        pre = self.ids_of(qid, "preQuestGroup")
        out = {"pre": known(abs(x) for x in pre),
               # negative preQuestGroup entries skip the exclusiveTo check (QuestieDB:IsPreQuestGroupFulfilled)
               "ps": known(-x for x in pre if x < 0),
               "one": known(self.ids_of(qid, "preQuestSingle"))}
        seen = set(out["pre"]) | set(out["one"])
        out["bc"] = [x for x in known(self.ids_of(qid, "breadcrumbs")) if x not in seen]
        seen |= set(out["bc"])
        ex = self.ids_of(qid, "exclusiveTo")
        out["ex"] = known(ex)
        out["lead"] = [x for x in known(self.leads.get(qid, [])) if x not in seen]
        out["xo"] = sorted({x for x in ex if x not in ids and self.qz.q(x, "name") and not self.qz.is_blacklisted(x)})
        out["nx"] = known(self.chain_ids(qid, "nextQuestInChain"))
        out["bf"] = known(self.chain_ids(qid, "breadcrumbForQuestId"))
        for k, v in out.items():
            if v:
                r[k] = v

    def place(self, by, quest_zone):
        """{"npc"|"obj"|"item", name, zone, x, y} of a quest's starter or ender, and the area of that
        zone (None for none); None, None without a place.

        NPCs before objects before items; among them one spawned in the quest's zone, else the first
        one spawned anywhere (not, say, the removed Lady Katrana Prestor) in its main zone. The first
        spawn there that is not an instance spawn ({-1, -1}) gives the coordinates. NPC_PLACE_FIXES
        replaces the zone and coordinates of a few NPCs."""
        lists = as_map(by)
        for kind, tag, table, spawn_key, zone_key in ((1, "npc", "npcData", 7, 9), (2, "obj", "objectData", 4, 5),
                                                     (3, "item", "itemData", None, None)):
            recs = [(i, rec) for i, rec in ((i, self.qz.entry(table, i)) for i in lists.get(kind) or [])
                    if rec and field(rec, 1)]
            if not recs:
                continue
            if kind == 3:
                return [tag, field(recs[0][1], 1)], None
            spawned = [r for r in recs if as_map(field(r[1], spawn_key))]
            local = [r for r in spawned if quest_zone in as_map(field(r[1], spawn_key))]
            rid, rec = (local or spawned or recs)[0]
            out = [tag, field(rec, 1)]
            spawns = as_map(field(rec, spawn_key))
            main = field(rec, zone_key)
            if local:
                zone = quest_zone
            else:
                zone = main if main in spawns or not spawns else sorted(spawns)[0]
            fix = NPC_PLACE_FIXES.get(rid) if kind == 1 else None
            if fix:
                zone, spawns = fix[0], {fix[0]: [fix[1:]]} if fix[1] is not None else {}
            zn = self.zone_name(zone) if zone and zone > 0 else None
            if zn:
                out.append(zn)
                for c in spawns.get(zone) or []:
                    if c[0] >= 0 and c[1] >= 0:
                        out += [coord(c[0]), coord(c[1])]
                        break
            return out, (zone if zn else None)
        return None, None

    def rep_entry(self, v):
        return [field(v, 1), field(v, 2), self.faction(field(v, 1))]

    def record(self, qid):
        qz = self.qz
        q = qz.quests[qid]
        g = lambda key: field(q, qz.qk[key])
        r = {"n": g("name")}
        lv, rl = g("questLevel"), g("requiredLevel")
        if lv and lv > 0:
            r["lv"] = lv
        if rl and rl > 0:
            r["rl"] = rl
        races = g("requiredRaces") or 0
        # fa: a quest of one faction; rc: the races when they are not all of that faction (or all)
        if races and races != ALL_ALLIANCE | ALL_HORDE:
            if races & ALL_ALLIANCE and not races & ALL_HORDE:
                r["fa"] = "A"
            elif races & ALL_HORDE and not races & ALL_ALLIANCE:
                r["fa"] = "H"
            if races not in (ALL_ALLIANCE, ALL_HORDE):
                r["rc"] = races
        cls = g("requiredClasses") or 0
        if cls and cls != ALL_CLASSES:
            r["cl"] = cls
        zone = g("zoneOrSort")
        zn = self.zone_name(zone)
        if zn:
            r["zn"] = zn
            if zone in self.zone_kind:
                r["zk"] = self.zone_kind[zone]
        self.parents(qid, r)
        (st, start_area), (en, _) = self.place(g("startedBy"), zone), self.place(g("finishedBy"), zone)
        if start_area:
            self.start_area[qid] = start_area
        if st:
            r["st"] = st
        if en:
            r["en"] = en
        texts = g("objectivesText")
        if texts:
            ob = "\n".join(t for _, t in sorted(as_map(texts).items()))
            if ob:
                r["ob"] = ob
        rep = g("reputationReward")
        if rep:
            r["rep"] = [self.rep_entry(x) for x in rep]
        flags, special = g("questFlags") or 0, g("specialFlags") or 0
        if special & SPECIAL_REPEATABLE:
            r["rp"] = 1
        skill = g("requiredSkill")
        if skill and field(skill, 1):
            r["sk"] = [field(skill, 1), field(skill, 2) or 0]
        if flags & QUEST_FLAGS_DAILY:
            r["dy"] = 1
        if flags & QUEST_FLAGS_WEEKLY:
            r["wk"] = 1
        for key, name in (("mr", "requiredMinRep"), ("xr", "requiredMaxRep")):
            v = g(name)
            if v and field(v, 1):
                r[key] = self.rep_entry(v)
        return r


# ---------------------------------------------------------------- lists (zones and sections)
def level_of(r):
    return r.get("lv") or r.get("rl")


CHAIN_PARENTS = ("pre", "one", "lead", "bc")


def list_parents(ids, recs):
    """[questID] = its parents inside the list (ids: a set)."""
    return {i: [p for k in CHAIN_PARENTS for p in recs[i].get(k, []) if p in ids and p != i] for i in ids}


def chains_of(ids, parents):
    """The chains of a list: its quests grouped into weakly connected components over the parent
    edges inside the list, as {smallest ID: [questIDs]}."""
    root = {i: i for i in ids}

    def find(i):
        while root[i] != i:
            root[i] = root[root[i]]
            i = root[i]
        return i

    for i in ids:
        for p in parents[i]:
            a, b = find(i), find(p)
            if a != b:
                root[max(a, b)] = min(a, b)
    chains = defaultdict(list)
    for i in ids:
        chains[find(i)].append(i)
    return chains


def level_range(ids, recs):
    """"lo-hi" of a list's levels (lv, else rl): the 10th and 90th percentile, so a few odd quests
    (a level 1 escort in a level 70 zone) do not stretch it. A chain counts once, with its lowest
    level: one long chain (five level 44 quests in Westfall) is one odd quest, not five. "lo" when
    both ends are equal."""
    ids = set(ids)
    levels = []
    for chain in chains_of(ids, list_parents(ids, recs)).values():
        ls = [l for l in (level_of(recs[i]) for i in chain) if l]
        if ls:
            levels.append(min(ls))
    levels.sort()
    if not levels:
        return None
    n = len(levels)
    lo, hi = levels[int(round((n - 1) * 0.1))], levels[int(round((n - 1) * 0.9))]
    return str(lo) if lo == hi else "%d-%d" % (lo, hi)


def chain_order(ids, recs):
    """The chain order of a list: the quests grouped into chains (weakly connected over the parent
    edges inside the list), the chains by their lowest level, then lowest ID; inside a chain by depth
    (the longest path from a root), then level, then ID. Quests without a level sort last."""
    ids = set(ids)
    parents = list_parents(ids, recs)
    depth = {}

    def depth_of(i):
        # iterative longest path; an edge back into the path (a cycle) is ignored
        stack, on_path = [(i, iter(parents[i]))], {i}
        best = {i: 0}
        while stack:
            node, it = stack[-1]
            p = next(it, None)
            if p is None:
                stack.pop()
                on_path.discard(node)
                depth[node] = best[node]
                if stack:
                    parent_node = stack[-1][0]
                    best[parent_node] = max(best[parent_node], depth[node] + 1)
                continue
            if p in depth:
                best[node] = max(best[node], depth[p] + 1)
            elif p not in on_path:
                on_path.add(p)
                best[p] = 0
                stack.append((p, iter(parents[p])))
        return depth[i]

    for i in sorted(ids):
        if i not in depth:
            depth_of(i)
    lvl = lambda i: level_of(recs[i]) or 999
    ordered = sorted(chains_of(ids, parents).values(), key=lambda c: (min(lvl(i) for i in c), min(c)))
    out = []
    for c in ordered:
        out += sorted(c, key=lambda i: (depth[i], lvl(i), i))
    return out


def slug(name):
    s = "".join(ch.lower() if ch.isalnum() else ("" if ch == "'" else "_") for ch in name)
    while "__" in s:
        s = s.replace("__", "_")
    return s.strip("_")


class Lists:
    """ns.zones and ns.sections over the records."""

    def __init__(self, qz, b, recs, instance_ids):
        self.qz, self.b, self.recs = qz, b, recs
        self.instance_ids = instance_ids  # the quests of AtlasQuest's instance lists
        self.sections = {"class": self.make_classes(), "profession": self.make_professions(),
                         "event": self.make_events(), "faction": self.make_factions()}
        self.zones = self.make_zones()

    def entry(self, key, name, ids, extra=None):
        e = {"key": key, "name": name}
        if extra:
            e.update(extra)
        e["lr"] = level_range(ids, self.recs)
        e["q"] = chain_order(ids, self.recs)
        return e

    def continent(self, area):
        """1..4 from the zone's map (an area without one: its parent zone's), 5 for the rest."""
        if area in CONTINENT_OVERRIDES:
            return CONTINENT_OVERRIDES[area]
        seen = set()
        while area and area not in seen:
            seen.add(area)
            ui = self.qz.area_to_uimap.get(area)
            hops = 0
            while ui and hops < 10:
                if ui in CONTINENT_UIMAPS:
                    return CONTINENT_UIMAPS[ui]
                ui = (self.qz.uimap.get(ui) or {}).get("parentMapID")
                hops += 1
            area = self.qz.subzone_parent.get(area)
        return OTHER_CONTINENT

    def make_zones(self):
        """The zones (zoneOrSort > 0, not an instance), and as zones too the QuestSorts whose quests no
        class, profession or event section lists (Tournament, Ahn'Qiraj War, Special, Reputation,
        Legendary, ...: id = the QuestSort, negative; the name is the quests' zn), on the continent
        of most of their quest givers. Last, under Other, the quests no list has (OTHER_ZONE_NAME)."""
        taken = {i for kind in ("class", "profession", "event") for e in self.sections[kind] for i in e["q"]}
        by_zone = defaultdict(list)
        for qid in self.recs:
            z = self.qz.q(qid, "zoneOrSort")
            if not (z and self.b.zone_name(z)):
                continue
            if (z > 0 and z not in self.b.zone_kind) or (z < 0 and qid not in taken):
                by_zone[z].append(qid)
        zones = []
        for z, ids in by_zone.items():
            e = {"id": z, "name": self.b.zone_name(z), "cont": self.continent(z) if z > 0 else self.sort_continent(ids)}
            e["lr"] = level_range(ids, self.recs)
            e["q"] = chain_order(ids, self.recs)
            zones.append(e)
        listed = set(self.instance_ids) | taken | {i for e in zones for i in e["q"]}
        listed |= {i for e in self.sections["faction"] for i in e["q"]}
        rest = [i for i in self.recs if i not in listed]
        if rest:
            zones.append({"id": OTHER_ZONE_ID, "name": OTHER_ZONE_NAME, "cont": OTHER_CONTINENT,
                          "lr": level_range(rest, self.recs), "q": chain_order(rest, self.recs)})
        zones.sort(key=lambda e: (e["cont"], e["name"], e["id"]))
        return zones

    def sort_continent(self, ids):
        """The continent of a QuestSort's quests: the one most of their quest givers are on (the
        lowest on a tie), else Other."""
        count = defaultdict(int)
        for i in ids:
            area = self.b.start_area.get(i)
            if area:
                count[self.continent(area)] += 1
        count.pop(OTHER_CONTINENT, None)
        if not count:
            return OTHER_CONTINENT
        return min(count, key=lambda c: (-count[c], c))

    def sort_of(self, qid):
        return self.qz.q(qid, "zoneOrSort") or 0

    def make_classes(self):
        sk = self.qz.sort_keys
        out = []
        narrow = lambda cl: bin(cl & ALL_CLASSES).count("1") <= CLASS_QUEST_MAX_CLASSES
        for bit, key, name, sort_key in CLASSES:
            ids = [i for i, r in self.recs.items()
                   if (r.get("cl") and r["cl"] & bit and narrow(r["cl"])) or self.sort_of(i) == sk[sort_key]]
            out.append(self.entry(key, name, ids))
        return out

    def make_professions(self):
        sk, pk = self.qz.sort_keys, self.qz.prof_keys
        sorts = {sk[s]: pk[p] for s, p in PROFESSION_SORTS.items()}
        out = []
        for skill, name in sorted(PROFESSIONS.items(), key=lambda x: x[1]):
            ids = [i for i, r in self.recs.items() if (r.get("sk") and r["sk"][0] == skill)
                   or sorts.get(self.sort_of(i)) == skill]
            if ids or skill != pk["RIDING"]:
                out.append(self.entry(skill, name, ids))
        return out

    def event_names(self):
        """questID -> event name: QuestieEvent's quests, EVENT_OVERRIDES, the holiday QuestSort
        categories, then the one-time events (the AQ War Effort, the Scourge Invasion) with the quests
        that only they lead to (the zombie infestation's follow-ups in the capitals)."""
        names = {i: self.qz.events[i] for i in self.recs if i in self.qz.events}
        for i, n in EVENT_OVERRIDES.items():
            if i in self.recs:
                names.setdefault(i, n)
        holiday = {self.qz.sort_keys[k] for k in HOLIDAY_SORTS}
        seasonal = self.qz.sort_keys[SEASONAL_SORT]
        for i in sorted(self.recs):
            s = self.sort_of(i)
            if i not in names and s in holiday:
                names[i] = self.qz.category_lookup[s]
            elif i not in names and s == seasonal:
                raise SystemExit("quest %d of the Seasonal QuestSort has no event: add it to EVENT_OVERRIDES" % i)
        one_time = {i: n for i, n in self.qz.one_time.items() if i in self.recs and i not in names}
        while True:
            more = {}
            for i, r in self.recs.items():
                ps = [p for k in CHAIN_PARENTS for p in r.get(k, [])]
                if i not in names and i not in one_time and ps and all(p in one_time for p in ps):
                    if len({one_time[p] for p in ps}) == 1:
                        more[i] = one_time[ps[0]]
            if not more:
                break
            one_time.update(more)
        names.update(one_time)
        return names

    def make_events(self):
        names = self.event_names()
        by_event = defaultdict(list)
        for i, n in names.items():
            by_event[n].append(i)
            self.recs[i]["ev"] = True

        def calendar(name):
            # QuestieEvent's dates ("d/m"): the year's holidays from the Lunar Festival on; the
            # events without dates (Darkmoon Faire, fishing contests, ...) after them by name
            d = self.qz.event_dates.get(name)
            if not d:
                return (1, 0, 0, name)
            day, month = (int(x) for x in d["startDate"].split("/"))
            return (0, month, day, name)

        return [self.entry(slug(n), n, by_event[n]) for n in sorted(by_event, key=calendar)]

    def make_factions(self):
        by_faction = defaultdict(set)
        for i, r in self.recs.items():
            for fid, value, _ in r.get("rep", []):
                if value > 0:
                    by_faction[fid].add(i)
        out = [self.entry(fid, self.b.faction(fid), sorted(ids)) for fid, ids in by_faction.items()
               if len(ids) >= FACTION_MIN_QUESTS]
        out.sort(key=lambda e: (e["name"], e["key"]))
        return out


# ---------------------------------------------------------------- Lua output
def lua_str(s):
    out = ['"']
    for ch in s:
        o = ord(ch)
        if ch == '"':
            out.append('\\"')
        elif ch == "\\":
            out.append("\\\\")
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\r":
            out.append("\\r")
        elif o < 32 or o == 127:
            out.append("\\%03d" % o)
        else:
            out.append(ch)
    out.append('"')
    return "".join(out)


def lua_val(v):
    if v is True:
        return "true"
    if v is False:
        return "false"
    if isinstance(v, str):
        return lua_str(v)
    if isinstance(v, Coord):
        return "%.1f" % v
    if isinstance(v, int):
        return str(v)
    if isinstance(v, float):
        return str(int(v)) if v.is_integer() else repr(v)
    if isinstance(v, (list, tuple)):
        return "{" + ",".join(lua_val(x) for x in v) + "}"
    if isinstance(v, dict):
        return "{" + ",".join("%s=%s" % (k, lua_val(x)) for k, x in v.items()) + "}"
    raise TypeError(repr(v))


def record_text(r, keys=None):
    return "{" + ",".join("%s=%s" % (k, lua_val(r[k])) for k in FIELD_ORDER if k in r and (keys is None or k in keys)) + "}"


INSTANCE_ORDER = ["aq", "name", "exp", "kind", "lr", "ml"]


def instance_text(i, inst):
    head = ",".join("%s=%s" % (k, lua_val(inst[k])) for k in INSTANCE_ORDER if k in inst)
    sides = ",\n".join(" %s=%s" % (side, lua_val(inst[side])) for side in ("a", "h") if side in inst)
    return "I[%d]={%s,\n%s}" % (i, head, sides)


def list_entry_text(e, keys):
    return "{" + ",".join("%s=%s" % (k, lua_val(e[k])) for k in keys if e.get(k) is not None) + "}"


# ---------------------------------------------------------------- the old data (1.3)
def old_data_source():
    path = os.path.join(ROOT, OLD_DATA_PATH)
    if os.path.exists(path):
        with open(path, "rb") as f:
            return f.read()
    return subprocess.run(["git", "-C", ROOT, "show", "%s:%s" % (OLD_DATA_REV, OLD_DATA_PATH)],
                          check=True, capture_output=True).stdout


def load_old_data():
    """QuestsInChains 1.3's Data.lua (it reads its namespace from ...): its source and namespace."""
    src = old_data_source()
    L = new_lua()
    ns = L.table()
    run_chunk(L, src, "@" + OLD_DATA_PATH, "QuestsInChains", ns)
    return src.decode("utf-8"), {"quests": {k: to_py(v) for k, v in ns.quests.items()},
                                 "instances": to_py(ns.instances), "xnames": to_py(ns.xnames)}


# ---------------------------------------------------------------- generating
def instance_quests(instances):
    """The quests of AtlasQuest's instance lists (the instance table of 1.3's Data.lua)."""
    return {s[1] for inst in instances for side in ("a", "h") for s in inst.get(side, []) if len(s) > 1 and s[1]}


def build():
    qz = Questie()
    b = Builder(qz)
    _, old = load_old_data()
    t0 = time.time()
    recs = {qid: b.record(qid) for qid in sorted(qz.ids)}
    lists = Lists(qz, b, recs, instance_quests(old["instances"]))
    xnames = {}
    for r in recs.values():
        for x in r.get("xo", []):
            xnames[x] = qz.q(x, "name")
    print("Questie loaded in %.1fs, %d records built in %.1fs" % (qz.load_time, len(recs), time.time() - t0))
    return qz, b, recs, lists, xnames


HEADER = ("-- Generated by _DevTools/QuestsInChains/gen_data.py from Questie-335 %s and AtlasQuest data; do not edit.\n"
          "-- Sources: Questie-335 %s (WotLK database with its corrections and blacklist), the instance table\n"
          "-- (AtlasQuest 4.4.3 enUS, Atlas 1.17.0) of QuestsInChains 1.3.\n") % (QUESTIE_VERSION, QUESTIE_VERSION)


def chunked(seq, n):
    return [seq[i:i + n] for i in range(0, len(seq), n)]


def write_files(recs, lists, xnames, instances):
    files = {}
    # Instances.lua: the version, the AtlasQuest instances, the names of referenced quests not in the data
    lines = [HEADER + "-- %d instances.\n" % len(instances), "QuestsInChains_LoadData(function(ns)",
             "ns.DATA_VERSION = %d" % DATA_VERSION, "local I = ns.instances"]
    for i, inst in enumerate(instances, 1):
        lines.append(instance_text(i, inst))
    lines.append("local X = ns.xnames")
    for x in sorted(xnames):
        lines.append("X[%d]=%s" % (x, lua_str(xnames[x])))
    lines.append("end)")
    files["Instances.lua"] = "\n".join(lines) + "\n"
    # Quests<n>.lua
    ids = sorted(recs)
    for n, part in enumerate(chunked(ids, QUESTS_PER_FILE), 1):
        lines = [HEADER + "-- Quests %d to %d (%d of %d).\n" % (part[0], part[-1], len(part), len(ids))]
        for chunk in chunked(part, CHUNK):
            lines.append("QuestsInChains_LoadData(function(ns)")
            lines.append("local Q = ns.quests")
            for qid in chunk:
                lines.append("Q[%d]=%s" % (qid, record_text(recs[qid])))
            lines.append("end)")
        files["Quests%d.lua" % n] = "\n".join(lines) + "\n"
    # Sections.lua: the zones by continent, then the class/profession/event/faction sections
    lines = [HEADER + "-- %d zones; sections: %s.\n" % (len(lists.zones), ", ".join(
        "%d %s" % (len(v), k) for k, v in lists.sections.items()))]
    for cont in sorted({z["cont"] for z in lists.zones}):
        lines += ["QuestsInChains_LoadData(function(ns)", "local Z = ns.zones"]
        for z in lists.zones:
            if z["cont"] == cont:
                lines.append("Z[#Z + 1]=" + list_entry_text(z, ("id", "name", "cont", "lr", "q")))
        lines.append("end)")
    for kind in ("class", "profession", "event", "faction"):
        lines += ["QuestsInChains_LoadData(function(ns)", "local S = ns.sections.%s" % kind]
        for e in lists.sections[kind]:
            lines.append("S[#S + 1]=" + list_entry_text(e, ("key", "name", "lr", "q")))
        lines.append("end)")
    files["Sections.lua"] = "\n".join(lines) + "\n"
    order = ["Instances.lua"] + ["Quests%d.lua" % n for n in range(1, len(chunked(ids, QUESTS_PER_FILE)) + 1)] + ["Sections.lua"]
    toc = ["## Interface: 30300", "## Title: Quests in Chains (data)",
           "## Notes: The quest data of Quests in Chains. Loaded when its window first opens.",
           "## Author: wotlk-335a-ports", "## Version: 2.0.0", "## Dependencies: QuestsInChains",
           "## LoadOnDemand: 1", ""] + order
    files[TOC_NAME] = "\n".join(toc) + "\n"
    os.makedirs(OUT_DIR, exist_ok=True)
    for name in os.listdir(OUT_DIR):
        if name.endswith(".lua") and name not in files:
            os.remove(os.path.join(OUT_DIR, name))
    for name, text in files.items():
        with open(os.path.join(OUT_DIR, name), "w", encoding="utf-8", newline="\n") as f:
            f.write(text)
    print("wrote %s: %s" % (OUT_DIR, ", ".join(order)))


# ---------------------------------------------------------------- checking the output
CHECK_LUA = """
local ns = { quests = {}, instances = {}, zones = {}, xnames = {},
    sections = { class = {}, profession = {}, event = {}, faction = {} } }
function QuestsInChains_LoadData(fn) fn(ns) end
return ns
"""


def check():
    """Loads every file of the TOC in order, the way the game would, and checks the data."""
    with open(os.path.join(OUT_DIR, TOC_NAME), encoding="utf-8") as f:
        files = [l.strip() for l in f if l.strip() and not l.startswith("#")]
    L = new_lua()
    ns = L.execute(CHECK_LUA)
    t0 = time.time()
    size = 0
    for name in files:
        path = os.path.join(OUT_DIR, name)
        size += os.path.getsize(path)
        with open(path, "rb") as f:
            raw = f.read()
        assert b"\r" not in raw, name + ": CR in file"
        run_file(L, path, "QuestsInChains_Data", L.table())
    load_time = time.time() - t0
    quests = {k: to_py(v) for k, v in ns.quests.items()}
    instances, zones = to_py(ns.instances), to_py(ns.zones) or []
    sections = {k: to_py(v) or [] for k, v in ns.sections.items()}
    xnames = to_py(ns.xnames) or {}
    errors = []
    if ns.DATA_VERSION != DATA_VERSION:
        errors.append("DATA_VERSION %r" % ns.DATA_VERSION)
    for qid, q in quests.items():
        if not q.get("n"):
            errors.append("quest %d has no name" % qid)
        for k in ("pre", "ps", "one", "lead", "bc", "ex", "nx", "bf"):
            for x in q.get(k, []):
                if x not in quests:
                    errors.append("quest %d: %s %d is not in the data" % (qid, k, x))
        for x in q.get("xo", []):
            if x in quests or x not in xnames:
                errors.append("quest %d: xo %d" % (qid, x))
        for k in ("ps",):
            for x in q.get(k, []):
                if x not in q.get("pre", []):
                    errors.append("quest %d: ps %d not in pre" % (qid, x))
    for inst in instances:
        for side in ("a", "h"):
            for slot in inst.get(side, []):
                if slot[1] and slot[1] not in quests:
                    errors.append("instance %s: quest %r not in the data" % (inst["name"], slot[1]))
    lists = [("zone", z["name"], z) for z in zones] + [(k, e["name"], e) for k, v in sections.items() for e in v]
    for kind, name, e in lists:
        q = e.get("q", [])
        if len(set(q)) != len(q):
            errors.append("%s %s: duplicate quests" % (kind, name))
        for x in q:
            if x not in quests:
                errors.append("%s %s: quest %d not in the data" % (kind, name, x))
    for z in zones:
        for x in z["q"]:
            if quests[x].get("zn") != z["name"] and z["id"] != OTHER_ZONE_ID:
                errors.append("zone %s: quest %d has zn %r" % (z["name"], x, quests[x].get("zn")))
    # every quest is in a list: an instance's, a zone's (Other quests included) or a section's
    listed = instance_quests(instances) | {x for _, _, e in lists for x in e.get("q", [])}
    for qid in sorted(set(quests) - listed)[:20]:
        errors.append("quest %d is in no list" % qid)
    for qid, q in quests.items():
        # nobody can take these: left out
        if qid in INTERNAL_QUESTS or q["n"].startswith(INTERNAL_PREFIX) or q.get("zn") == "Designer Island":
            errors.append("quest %d is an internal quest" % qid)
        # the Blackrock Mountain NPCs are out of the Deeprun Tram (NPC_PLACE_FIXES)
        for k in ("st", "en"):
            p = q.get(k)
            if p and len(p) > 2 and p[2] == "Deeprun Tram" and qid not in DEEPRUN_TRAM_QUESTS:
                errors.append("quest %d: %s in the Deeprun Tram (%s)" % (qid, k, p[1]))
    names = [z["name"] for z in zones]
    dup = sorted({n for n in names if names.count(n) > 1})
    print("checked %d files (%.2f MB) in %.2fs: %d quests, %d instances, %d zones, sections %s, %d xnames"
          % (len(files), size / 1e6, load_time, len(quests), len(instances), len(zones),
             {k: len(v) for k, v in sections.items()}, len(xnames)))
    if dup:
        print("zone names used twice:", dup)
    for e in errors[:50]:
        print("ERROR", e)
    if errors:
        raise SystemExit("%d errors" % len(errors))
    return quests, zones, sections


# ---------------------------------------------------------------- comparing with 1.3
def compare(recs, instances_text_ok=True):
    """Compares every quest of the old Data.lua with the new record, field by field (and as text),
    and sorts the differences into classes."""
    src, old = load_old_data()
    old_q = old["quests"]
    old_ids = set(old_q)
    classes = defaultdict(list)
    text_same = 0
    old_lines = {}
    for line in src.splitlines():
        if line.startswith("Q["):
            old_lines[int(line[2:line.index("]")])] = line
    for qid, o in sorted(old_q.items()):
        r = recs.get(qid)
        if r is None:
            classes["quest missing in the new data"].append(qid)
            continue
        line = "Q[%d]=%s" % (qid, record_text(r, set(FIELD_ORDER) - NEW_FIELDS))
        if line == old_lines.get(qid):
            text_same += 1
        for k in set(o) | (set(r) - NEW_FIELDS):
            ov, nv = o.get(k), r.get(k)
            if ov == nv:
                continue
            if k in ("ex", "xo"):
                # exclusive quests the old data lacked (xo) are in the data now (ex)
                oe, ox = set(o.get("ex", [])), set(o.get("xo", []))
                ne, nx = set(r.get("ex", [])), set(r.get("xo", []))
                if oe | ox == ne | nx and ox - nx <= ne and all(x not in old_ids for x in ne - oe):
                    if k == "xo":
                        classes["xo -> ex: an exclusive quest the old data lacked is in the data now"].append(
                            (qid, sorted(ox - nx)))
                    continue
            if k in ("st", "en") and ov and len(ov) > 2 and ov[2] == "Deeprun Tram" and not (nv and nv[2:3] == ["Deeprun Tram"]):
                classes["%s: a Blackrock Mountain NPC out of the Deeprun Tram (NPC_PLACE_FIXES)" % k].append((qid, ov[1]))
                continue
            classes["field %s differs" % k].append((qid, ov, nv))
    print("old quests: %d, in the new data: %d, identical as text (old fields): %d"
          % (len(old_q), sum(1 for q in old_q if q in recs), text_same))
    for name, items in sorted(classes.items()):
        print("  %s: %d, e.g. %s" % (name, len(items), items[:3]))
    # the instance table must come out exactly as it was
    inst_old = src[src.index("add(function(I)\n") + len("add(function(I)\n"):]
    inst_old = inst_old[:inst_old.index("\nend)")]
    inst_new = "\n".join(instance_text(i, inst) for i, inst in enumerate(old["instances"], 1))
    print("instance table identical as text:", inst_old == inst_new)
    return classes


def main(argv):
    if "--check" in argv:
        check()
        return
    qz, b, recs, lists, xnames = build()
    if "--compare" in argv:
        compare(recs)
        return
    _, old = load_old_data()
    write_files(recs, lists, xnames, old["instances"])
    check()


if __name__ == "__main__":
    main(sys.argv[1:])
