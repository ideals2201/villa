#!/usr/bin/env bash
# collect_runtime_deps.sh — print the apt packages that provide every shared
# library the installed VC3D binaries need at runtime, one per line.
#
# Run inside the Docker `build` stage, AFTER
#   cmake --install ... --component vc_runtime
# while both the install tree and the build-time dpkg metadata are present.
# The output feeds `apt-get install` in the slim runtime stage, so the runtime
# library set is *derived* from what the binaries actually link — it can't
# drift from scripts/install_build_deps.sh the way a hand-kept list would.
#
# For every ELF object found it records:
#   * the object's own owning package — this is how dlopen'd Qt plugins
#     (e.g. the xcb platform plugin) get pulled in, since ldd never lists them
#   * the owning package of every shared library ldd resolves for it
# Shared libs under the install prefix (our own vc_* .so) are skipped — they
# are copied into the runtime image directly, not installed via apt.

set -euo pipefail

prefix="${VC_INSTALL_PREFIX:-/usr/local}"

# Scan our installed binaries/libs, plus Qt's plugin tree: platform plugins
# (libqxcb.so, etc.) are dlopen'd, so they never appear in ldd output.
scan_dirs=("$prefix/bin" "$prefix/lib")
for d in /usr/lib/*/qt6/plugins /usr/lib/qt6/plugins; do
    [[ -d "$d" ]] && scan_dirs+=("$d")
done

declare -A packages

owning_pkg() {  # path -> owning apt package name (empty if not dpkg-owned)
    local p pkg
    # On merged-/usr systems ldd reports /lib/... but dpkg records the file
    # under its real /usr/lib/... path, so try the path as-is, then resolved.
    for p in "$1" "$(realpath -m "$1")" "/usr$1"; do
        # Skip "diversion by <pkg> from/to:" lines (printed for diverted files
        # like libc) — only the real "<pkg>: <path>" line names the owner.
        pkg=$(dpkg -S "$p" 2>/dev/null | grep -v '^diversion ' | head -n1 | cut -d: -f1) || true
        [[ -n "$pkg" ]] && { printf '%s\n' "$pkg"; return 0; }
    done
    # Not dpkg-owned (e.g. our own /usr/local binaries) — succeed with no
    # output so `set -e` doesn't abort the caller's `pkg=$(owning_pkg ...)`.
    return 0
}

while IFS= read -r -d '' f; do
    # Only ELF objects carry shared-library dependencies.
    file -b "$f" | grep -q ELF || continue

    # The object's own package (no-op for our un-owned /usr/local binaries).
    pkg=$(owning_pkg "$f")
    [[ -n "$pkg" ]] && packages["$pkg"]=1

    # Every shared lib ldd resolves for it.
    while read -r lib; do
        [[ "$lib" == /* ]] || continue                 # skip sonames / "not found"
        case "$lib" in "$prefix"/*) continue ;; esac    # skip our own vc_* libs
        pkg=$(owning_pkg "$lib")
        [[ -n "$pkg" ]] && packages["$pkg"]=1
    done < <(ldd "$f" 2>/dev/null | awk '/=>/ {print $3} $1 ~ /^\// {print $1}')
done < <(find "${scan_dirs[@]}" -type f -print0 2>/dev/null)

printf '%s\n' "${!packages[@]}" | sort -u
