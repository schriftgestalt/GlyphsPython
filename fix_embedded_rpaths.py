#!/usr/bin/env python3
"""Make a relocatable Python.framework loadable when embedded in a foreign host.

relocatable-python rewrites internal libraries to reference @rpath/Versions/...
but only adds an LC_RPATH (via @executable_path) to executables. That works when
Python is launched via its own bin/python3, but not when the framework is
embedded in another app (e.g. Glyphs): the host executable's rpaths don't point
at the framework, so dependencies like @rpath/Versions/3.14/lib/libssl.3.dylib
fail to load ("import ssl" -> Library not loaded: @rpath/.../libssl.3.dylib).

This script adds a @loader_path-relative LC_RPATH (pointing at the framework
root) to every dylib/.so that has @rpath/ dependencies, then re-signs each
file ad-hoc (install_name_tool invalidates the signature, which Apple Silicon
dyld rejects). @loader_path resolves relative to each file itself, so libraries
find their siblings no matter which executable loads the framework.

The build-time equivalent lives in relocatable-python/locallibs/relocatablizer.py
(relocatablize now adds these rpaths automatically); this standalone script is
for fixing frameworks built with an unpatched relocatable-python.

Usage: ./fix_embedded_rpaths.py [Python.framework]
"""
import os
import subprocess
import sys

OTOOL = "/usr/bin/otool"
INSTALL_NAME_TOOL = "/usr/bin/install_name_tool"
CODESIGN = "/usr/bin/codesign"


def framework_dir(path):
    p = path
    while len(p) > 1:
        if p.endswith(".framework"):
            return p
        p = os.path.dirname(p)
    return ""


def has_rpath_deps(f):
    out = subprocess.check_output([OTOOL, "-L", f]).decode()
    return any("@rpath/Versions" in line for line in out.splitlines()[1:])


def get_rpaths(f):
    out = subprocess.check_output([OTOOL, "-l", f]).decode().splitlines()
    rpaths = []
    for i, line in enumerate(out):
        if "cmd LC_RPATH" in line and i + 2 < len(out):
            rp = out[i + 2].strip()
            if rp.startswith("path "):
                rp = rp[5:]
            tail = rp.find(" (offset ")
            if tail != -1:
                rp = rp[:tail]
            rpaths.append(rp)
    return rpaths


def resign(f):
    """Re-sign ad-hoc so the modified binary loads on Apple Silicon."""
    subprocess.call([CODESIGN, "--remove-signature", f],
                    stderr=subprocess.DEVNULL)
    subprocess.check_call([CODESIGN, "-s", "-", "-f", f])


def fix(framework_path):
    fw = os.path.abspath(framework_path)
    if not fw.endswith(".framework"):
        sys.exit("%s is not a .framework" % framework_path)
    changed = 0
    for dirpath, _dirs, files in os.walk(fw):
        for name in files:
            f = os.path.join(dirpath, name)
            if os.path.islink(f):
                continue
            if not (name.endswith(".so") or name.endswith(".dylib")):
                continue
            if not has_rpath_deps(f):
                continue
            # @rpath resolves relative to the framework root; point loader_path
            # back to it.
            rel = os.path.relpath(fw, os.path.dirname(f))
            rpath = os.path.join("@loader_path", rel)
            # install_name_tool may store an equivalent rpath with a trailing
            # slash; compare slash-insensitively so re-runs are idempotent.
            existing = {rp.rstrip("/") for rp in get_rpaths(f)}
            if rpath.rstrip("/") in existing:
                continue
            subprocess.check_call([INSTALL_NAME_TOOL, "-add_rpath", rpath, f])
            resign(f)
            print("added %s -> %s" % (rpath, os.path.relpath(f, fw)))
            changed += 1
    print("\n%d file(s) updated." % changed)


if __name__ == "__main__":
    fix(sys.argv[1] if len(sys.argv) > 1 else "Python.framework")
