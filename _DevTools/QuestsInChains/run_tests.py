"""Runs Lua test files of QuestsInChains inside the WoW 3.3.5a harness (harness/, Lua 5.1 via lupa).

Usage (from anywhere):
    python run_tests.py                  # every tests_*.lua next to this script
    python run_tests.py tests_v1.lua     # one file
    python run_tests.py -k search        # only tests whose name contains "search"
    python run_tests.py --isolate        # every test in a fresh Lua state (the file's top level runs again)
    python run_tests.py --list           # list the tests

Prints PASS/FAIL per test (with the Lua traceback of a failure) and exits with 1 when a test fails
(2 when a test file cannot even be set up).
"""
import argparse
import glob
import os
import sys
import time

try:
    from lupa import lua51
except ImportError:  # pragma: no cover
    sys.stderr.write("lupa is missing: pip install lupa (it brings Lua 5.1 as lupa.lua51)\n")
    sys.exit(2)

HERE = os.path.dirname(os.path.abspath(__file__))
HARNESS = os.path.join(HERE, "harness")
REPO = os.path.abspath(os.path.join(HERE, "..", ".."))


def lua_path(p):
    return os.path.abspath(p).replace("\\", "/")


def addon_folders():
    """The addon folders of the repo (a folder with <name>.toc), in the client's order (by name)."""
    out = []
    for name in sorted(os.listdir(REPO), key=str.lower):
        if os.path.isfile(os.path.join(REPO, name, name + ".toc")):
            out.append(name)
    return out


def text(v):
    if v is None:
        return ""
    if isinstance(v, bytes):
        return v.decode("utf-8", "replace")
    return str(v)


def echo(s):
    print("      | " + text(s))


class Runtime:
    """One Lua state with the harness loaded."""

    def __init__(self, folders):
        self.lua = lua51.LuaRuntime(unpack_returned_tuples=True, encoding=None)
        boot = self.lua.eval(b"function(path, ...) local f, e = loadfile(path) if not f then error(e, 0) end return f(...) end")
        folders_tbl = self.lua.table_from([f.encode("utf-8") for f in folders])
        self.H = boot(lua_path(os.path.join(HARNESS, "init.lua")).encode("utf-8"),
                      lua_path(HARNESS).encode("utf-8"), lua_path(REPO).encode("utf-8"), folders_tbl, echo)

    def load(self, path):
        ok, err = self.H[b"LoadTestFile"](lua_path(path).encode("utf-8"), os.path.basename(path).encode("utf-8"))
        return bool(ok), text(err)

    def names(self):
        t = self.H[b"TestNames"]()
        return [text(t[i]) for i in range(1, len(t) + 1)]

    def run(self, i):
        ok, err, secs, warn = self.H[b"RunTest"](i)
        return bool(ok), text(err), float(secs or 0), text(warn)


def indent(s, n=6):
    pad = " " * n
    return "\n".join(pad + line for line in s.splitlines())


def run_file(path, args, folders):
    name = os.path.basename(path)
    print(name)
    t0 = time.time()
    rt = Runtime(folders)
    ok, err = rt.load(path)
    if not ok:
        print("  SETUP FAILED")
        print(indent(err))
        return 0, 1, True
    names = rt.names()
    selected = [(i + 1, n) for i, n in enumerate(names) if not args.k or args.k.lower() in n.lower()]
    if args.list:
        for _, n in selected:
            print("  " + n)
        return 0, 0, False
    passed = failed = 0
    for idx, (i, n) in enumerate(selected):
        if args.isolate and idx > 0:
            rt = Runtime(folders)
            ok, err = rt.load(path)
            if not ok:
                print("  FAIL  " + n + " (setup failed in a fresh state)")
                print(indent(err))
                failed += 1
                continue
        ok, err, secs, warn = rt.run(i)
        if ok:
            passed += 1
            print("  PASS  %s (%.2fs)" % (n, secs))
        else:
            failed += 1
            print("  FAIL  %s (%.2fs)" % (n, secs))
            print(indent(err))
        if warn and (args.verbose or not ok):
            print(indent("warnings:\n" + warn))
        sys.stdout.flush()
    print("  %d passed, %d failed (%.1fs)" % (passed, failed, time.time() - t0))
    return passed, failed, False


def main():
    ap = argparse.ArgumentParser(description="Run QuestsInChains Lua tests in the WoW 3.3.5a harness.")
    ap.add_argument("files", nargs="*", help="test files (default: tests_*.lua next to this script)")
    ap.add_argument("-k", metavar="TEXT", help="only tests whose name contains TEXT")
    ap.add_argument("--isolate", action="store_true", help="run every test in a fresh Lua state")
    ap.add_argument("--list", action="store_true", help="list the tests and exit")
    ap.add_argument("-v", "--verbose", action="store_true", help="show warnings of passing tests too")
    args = ap.parse_args()
    files = args.files or sorted(glob.glob(os.path.join(HERE, "tests_*.lua")))
    if not files:
        print("no test files")
        return 2
    folders = addon_folders()
    total_p = total_f = 0
    setup_failed = False
    for f in files:
        if not os.path.isfile(f) and os.path.isfile(os.path.join(HERE, f)):
            f = os.path.join(HERE, f)
        p, fl, sf = run_file(f, args, folders)
        total_p += p
        total_f += fl
        setup_failed = setup_failed or sf
    if len(files) > 1 and not args.list:
        print("total: %d passed, %d failed" % (total_p, total_f))
    if setup_failed:
        return 2
    return 1 if total_f else 0


if __name__ == "__main__":
    sys.exit(main())
