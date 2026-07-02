#!/bin/sh
# Repoint lib-dynload deps from @rpath to @loader_path for bundled libs in
# Python.framework/Versions/X.XX/lib/. Required for Glyphs 4 where Python is
# installed under Application Support and the app rpath does not reach it.
#
# Glyphs 3.11 uses @loader_path for _ssl (forum #30108). Empirical import
# tests in Glyphs 4 also require _curses, _curses_panel, and _zstd.
# _hashlib works with @rpath and is left unchanged. _tkinter is stripped by
# cleanup.sh and is out of scope.
#
# Usage:
#   ./fix_linkage.sh
#       Fix ./Python.framework in this repo (post-build).
#   ./fix_linkage.sh /path/to/Python.framework
#       Fix an existing framework in place.
#   ./fix_linkage.sh "$HOME/Library/Application Support/Glyphs 4/Repositories/Python"
#       Fix the Glyphs 4 Plugin Manager install (parent dir is accepted too).
#
# Optional env: PYTHON_VERSION=3.14 (auto-detected from Versions/Current if unset)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Modules that fail import in Glyphs 4 with @rpath -> Versions/X.XX/lib/...
MODULES="_ssl _curses _curses_panel _zstd"

# Bundled dylibs under Versions/X.XX/lib/ (referenced from lib-dynload)
BUNDLED_LIBS="
	libssl.3.dylib
	libcrypto.3.dylib
	libncurses.6.dylib
	libpanel.6.dylib
	libzstd.1.5.7.dylib
"

usage() {
	cat <<EOF
Usage: $(basename "$0") [INSTALL_PATH]

  No argument:
    Fix ${SCRIPT_DIR}/Python.framework (repo build tree).

  INSTALL_PATH:
    Path to Python.framework, or a parent directory that contains it
    (e.g. Glyphs 4 Plugin Manager Python repo folder).

  Environment:
    PYTHON_VERSION   Override version (default: read Versions/Current)

Examples:
  $(basename "$0")
  $(basename "$0") "./Python.framework"
  $(basename "$0") "\$HOME/Library/Application Support/Glyphs 4/Repositories/Python"
EOF
}

resolve_path() {
	local raw="$1"
	case "$raw" in
	"~") printf '%s\n' "$HOME" ;;
	"~/"*) printf '%s\n' "${HOME}${raw#~}" ;;
	*) printf '%s\n' "$raw" ;;
	esac
}

resolve_framework_root() {
	local input resolved
	input="$(resolve_path "$1")"

	if [ ! -e "$input" ]; then
		echo "error: path does not exist: ${input}" >&2
		exit 1
	fi

	if [ -d "$input/Versions" ]; then
		resolved="$(cd "$(dirname "$input")" && pwd)/$(basename "$input")"
		printf '%s\n' "$resolved"
		return 0
	fi

	if [ -d "$input/Python.framework/Versions" ]; then
		resolved="$(cd "$input" && pwd)/Python.framework"
		printf '%s\n' "$resolved"
		return 0
	fi

	echo "error: not a Python.framework (or parent install dir): ${input}" >&2
	echo "       expected .../Python.framework or .../Repositories/Python" >&2
	exit 1
}

detect_python_version() {
	local fw_root="$1"

	if [ -n "${PYTHON_VERSION:-}" ]; then
		printf '%s\n' "$PYTHON_VERSION"
		return 0
	fi

	if [ -L "${fw_root}/Versions/Current" ]; then
		basename "$(readlink "${fw_root}/Versions/Current")"
		return 0
	fi

	echo "error: set PYTHON_VERSION or ensure Versions/Current exists under ${fw_root}" >&2
	exit 1
}

fix_module() {
	local mod="$1"
	local dyn="$2"
	local ver="$3"
	local tag="${ver/./}"
	local so="${dyn}/${mod}.cpython-${tag}-darwin.so"

	if [ ! -f "$so" ]; then
		echo "warning: skipping missing module ${so}" >&2
		return 0
	fi

	echo "Fixing ${so}..."
	for lib in ${BUNDLED_LIBS}; do
		install_name_tool -change "@rpath/Versions/${ver}/lib/${lib}" \
			"@loader_path/../../${lib}" "$so" 2>/dev/null || true
	done
	codesign --force --sign - "$so"
}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
	usage
	exit 0
fi

if [ "$#" -gt 1 ]; then
	usage >&2
	exit 1
fi

if [ "$#" -eq 1 ]; then
	FW_ROOT="$(resolve_framework_root "$1")"
else
	FW_ROOT="${SCRIPT_DIR}/Python.framework"
fi

if [ ! -d "$FW_ROOT" ]; then
	echo "error: framework not found at ${FW_ROOT}" >&2
	exit 1
fi

VER="$(detect_python_version "$FW_ROOT")"
TAG="${VER/./}"
FW="${FW_ROOT}/Versions/${VER}"
DYN="${FW}/lib/python${VER}/lib-dynload"

if [ ! -d "$DYN" ]; then
	echo "error: lib-dynload not found at ${DYN}" >&2
	exit 1
fi

echo "Framework: ${FW_ROOT}"
echo "Version:   ${VER}"
echo "Dynload:   ${DYN}"
echo

for mod in ${MODULES}; do
	fix_module "$mod" "$DYN" "$VER"
done

echo
echo "Done. Verify with:"
echo "  otool -L ${DYN}/_ssl.cpython-${TAG}-darwin.so"
echo "  otool -L ${DYN}/_curses.cpython-${TAG}-darwin.so"
echo "  otool -L ${DYN}/_zstd.cpython-${TAG}-darwin.so"
