#!/bin/sh
#
# Full packaging of a relocatable Python.framework for embedding in Glyphs.
#
#   1. move any existing Python.framework aside (dated backup)
#   2. build a fresh relocatable framework
#   3. pip-install the modules we ship
#   4. certifi post-processing (drop in sitecustomize.py so ssl finds certs)
#   5. strip the bits we don't need
#
# Usage: ./cleanup.sh [python-version]
#        ./cleanup.sh            # uses the default version below
#        ./cleanup.sh 3.14.6     # build a specific version

set -e

# --- config -----------------------------------------------------------------
PYTHON_VERSION="${1:-3.14.6}"                 # full x.y.z
OS_VERSION="11"
PIP_PACKAGES="pyobjc brotli pytest certifi"
SHORT_VERSION="$(echo "$PYTHON_VERSION" | cut -d. -f1,2)"   # -> 3.14

FRAMEWORK="./Python.framework"
BUNDLE="$FRAMEWORK/Versions/Current"
PY="$BUNDLE/lib/python$SHORT_VERSION"          # .../lib/python3.14
LIB="$BUNDLE/lib"

# --- 1. move existing framework aside ---------------------------------------
if [ -d "$FRAMEWORK" ]; then
	backup="Python.framework.$(date +%Y-%m-%d-%H%M%S)"
	echo "==> Moving existing framework to $backup"
	mv "$FRAMEWORK" "$backup"
fi

# --- 2. build the relocatable framework -------------------------------------
# The patched relocatable-python adds @loader_path rpaths to the internal
# dylibs at build time, so libssl/libcrypto etc. resolve when the framework is
# embedded in a host app (no need to run fix_embedded_rpaths.py afterwards).
echo "==> Building relocatable Python $PYTHON_VERSION"
python3 relocatable-python/make_relocatable_python_framework.py \
	--python-version "$PYTHON_VERSION" \
	--destination . \
	--os-version "$OS_VERSION"

# --- 3. install the modules we ship -----------------------------------------
# Run before cleanup: bin/python3 relaunches through Resources/Python.app,
# which step 5 deletes.
echo "==> Installing: $PIP_PACKAGES"
"$BUNDLE/bin/python3" -m pip install --upgrade $PIP_PACKAGES

# --- 4. certifi post-processing ---------------------------------------------
# This framework has no CA store, and OpenSSL's compiled-in path is an absolute
# path from the build machine. sitecustomize runs at interpreter startup and
# points ssl at certifi's bundle, so certificate verification works.
echo "==> Writing sitecustomize.py (SSL_CERT_FILE -> certifi)"
cat > "$PY/site-packages/sitecustomize.py" <<'PYEOF'
"""Point OpenSSL at certifi's CA bundle.

This relocatable framework has no CA certificate store of its own, and the path
OpenSSL was compiled with is an absolute path from the build machine that does
not exist on target machines. Without this, ssl certificate verification fails
with "unable to get local issuer certificate".

sitecustomize is imported automatically at interpreter startup (as long as the
site module runs), before any user code, so setting SSL_CERT_FILE here makes
ssl.create_default_context() pick up the bundle. setdefault() means an
explicitly configured SSL_CERT_FILE (e.g. from the host app) still wins.
"""
import os

try:
    import certifi
except ImportError:
    pass
else:
    os.environ.setdefault("SSL_CERT_FILE", certifi.where())
PYEOF

# --- 5. strip what we don't need --------------------------------------------
echo "==> Cleaning up"

# other framework versions (keep only the one we built + the Current symlink)
for v in "$FRAMEWORK"/Versions/*; do
	name="$(basename "$v")"
	[ "$name" = "Current" ] && continue
	[ "$name" = "$SHORT_VERSION" ] && continue
	rm -rf "$v"
done

# caches and debug symbols
find "$FRAMEWORK" -type d -name '__pycache__' -exec rm -rf {} +
find "$LIB" -type d -name '*.dSYM' -exec rm -rf {} +

# app scaffolding we don't launch
rm -rf "$BUNDLE/Resources/English.lproj"
# rm -rf "$BUNDLE/Resources/Python.app"
rm -rf "$BUNDLE/share"
rm -rf "$BUNDLE/Frameworks"

# stdlib bits we don't need
rm -rf "$PY/test"
rm -rf "$PY/idlelib"
rm -rf "$PY/distutils"          # gone in 3.12+, harmless if absent

# packages we don't ship
rm -rf "$PY/site-packages/setuptools"
rm -rf "$PY/site-packages/PyObjCTest"
rm -rf "$PY/site-packages/pygments"

# Tcl/Tk runtime (no GUI). Globbed by version and checked in both lib dirs.
for d in "$PY" "$LIB"; do
	rm -rf "$d"/tcl8 "$d"/tcl8.6 "$d"/tk8.6
	rm -f  "$d"/Tk.tiff "$d"/Tk.icns "$d"/tkConfig.sh "$d"/tclConfig.sh
	rm -f  "$d"/libtk*.dylib "$d"/libtcl*.dylib
	rm -f  "$d"/libtclstub*.a "$d"/libtkstub*.a
done

echo "==> Done. Framework is at $FRAMEWORK"
