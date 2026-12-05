#!/usr/bin/env python3
"""Static check: everything the addon touches exists in the target client.

For every Lua file in CastCoach/ this verifies that

  * each global read or written (taken from LuaJIT's bytecode listing, so
    comments and strings cannot fool it) is Lua's own, documented by
    Blizzard, defined in Blizzard's UI source, or the addon's own;
  * each `C_Namespace.Function` and `Enum.Name.Value` is documented;
  * each event passed to ns:On(...) is a documented event.

    python3 tools/check_api.py [/path/to/wow-ui-source]

With the UI source path, globals that Blizzard does not document (frames,
fonts, FrameXML helpers) are looked up in that source; without it they are
checked against the list recorded below from build 1.60.1.71139.
"""

import os
import re
import subprocess
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ADDON = os.path.join(ROOT, "CastCoach")
INDEX = os.path.join(ROOT, "tests", "api_index.lua")

# Lua 5.1 as WoW exposes it (no io, os, debug, require, dofile).
LUA = {
    "_G", "assert", "error", "getmetatable", "ipairs", "math", "next", "pairs",
    "pcall", "print", "rawequal", "rawget", "rawset", "select", "setmetatable",
    "string", "table", "tonumber", "tostring", "type", "unpack", "xpcall",
}

# Defined by this addon (saved variables, slash commands, compartment hook).
OWN = re.compile(r"^(CastCoach\w*|SLASH_CASTCOACH\d)$")

# Undocumented globals, each confirmed in Blizzard's own Forever UI source
# (build 1.60.1.71139). "probe" entries are only used behind an existence
# check, so the addon runs whether or not the client has them.
FRAMEXML = {
    "ChatFontNormal": "font object",
    "CreateFrame": "widget constructor",
    "DEFAULT_CHAT_FRAME": "chat frame",
    "Enum": "enum table",
    "GameFontNormalLarge": "font object",
    "SlashCmdList": "slash command registry",
    "UIParent": "root frame",
    "UISpecialFrames": "ESC-closable frames",
    "date": "WoW alias of os.date",
    "geterrorhandler": "error handler accessor",
    "issecretvalue": "secret value test",
    "strtrim": "string helper",
    "time": "WoW alias of os.time",
    "tinsert": "alias of table.insert",
}
PROBES = {"GetSpellBaseCooldown", "GetGameMessageInfo"}


def load_index():
    text = open(INDEX, encoding="utf-8").read()
    sections = {}
    for key in ("globals", "methods", "events"):
        body = re.search(r"^\t%s = \{\n(.*?)^\t\},$" % key, text, re.S | re.M).group(1)
        sections[key] = set(re.findall(r'\["([^"]+)"\]', body))
    enums = {}
    body = re.search(r"^\tenums = \{\n(.*?)^\t\},$", text, re.S | re.M).group(1)
    for name, values in re.findall(r"^\t\t(\w+) = \{(.*?)\},$", body, re.M):
        enums[name] = set(re.findall(r"(\w+) = -?\d+", values))
    build = re.search(r'build = "([^"]*)"', text).group(1)
    return sections, enums, build


def lua_files():
    for folder, _, names in os.walk(ADDON):
        for name in sorted(names):
            if name.endswith(".lua"):
                yield os.path.join(folder, name)


def bytecode_globals(path):
    listing = subprocess.run(["luajit", "-bl", path], capture_output=True, text=True, check=True).stdout
    return set(re.findall(r'G(?:GET|SET)\s+\d+\s+\d+\s+; "([^"]+)"', listing))


def strip_comments(source):
    return re.sub(r"--[^\n]*", "", source)


def in_ui_source(root, name):
    """True if Blizzard's own Lua uses `name` as a global identifier."""
    interface = os.path.join(root, "Interface")
    found = subprocess.run(
        ["grep", "-rlw", "--include=*.lua", "-m", "1", name, interface],
        capture_output=True, text=True,
    ).stdout.strip()
    return bool(found)


def main():
    ui_source = sys.argv[1] if len(sys.argv) > 1 else None
    sections, enums, build = load_index()
    documented = sections["globals"]
    namespaces = {g.split(".")[0] for g in documented if "." in g}
    problems = []
    counts = {"globals": 0, "functions": 0, "enums": 0, "events": 0}

    for path in lua_files():
        rel = os.path.relpath(path, ROOT)
        source = strip_comments(open(path, encoding="utf-8").read())

        for name in sorted(bytecode_globals(path)):
            counts["globals"] += 1
            if name in LUA or OWN.match(name) or name in documented or name in namespaces:
                continue
            if name in FRAMEXML or name in PROBES:
                if ui_source and name not in PROBES and not in_ui_source(ui_source, name):
                    problems.append("%s: global %s is not in the UI source" % (rel, name))
                continue
            problems.append("%s: unknown global %s" % (rel, name))

        for namespace, function in sorted(set(re.findall(r"\b(C_\w+)\.(\w+)", source))):
            counts["functions"] += 1
            if namespace + "." + function not in documented:
                problems.append("%s: %s.%s is not documented" % (rel, namespace, function))

        for enum, value in sorted(set(re.findall(r"\bEnum\.(\w+)\.(\w+)", source))):
            counts["enums"] += 1
            if value not in enums.get(enum, ()):
                problems.append("%s: Enum.%s.%s does not exist" % (rel, enum, value))

        for event in sorted(set(re.findall(r'ns:On\(\s*"([A-Z0-9_]+)"', source))):
            counts["events"] += 1
            if event not in sections["events"]:
                problems.append("%s: event %s does not exist" % (rel, event))

    print("client build %s: checked %d global uses, %d namespaced functions, %d enum values, %d events" % (
        build, counts["globals"], counts["functions"], counts["enums"], counts["events"]))
    if ui_source:
        print("undocumented globals verified against " + ui_source)
    if problems:
        print("\n".join(problems))
        sys.exit(1)
    print("all present in the client")


if __name__ == "__main__":
    main()
