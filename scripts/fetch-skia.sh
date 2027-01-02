#!/usr/bin/env bash
# Fetches the pinned Skia revision into third_party/skia, and the GN binary
# its build uses. FreeType, HarfBuzz, ICU and the image codecs come from the
# system, so none of Skia's own third-party checkouts are needed.
#
# Two hosts serve the pinned revision and both have to produce the same tree,
# so a mirror that disagrees fails the build rather than quietly changing what
# is compiled. Set MORI_SKIA_URLS to a space separated list to use other hosts,
# and MORI_FETCH_ATTEMPTS to how many times each host is tried.
set -Eeuo pipefail

SKIA_URLS=${MORI_SKIA_URLS:-https://skia.googlesource.com/skia https://github.com/google/skia}
SKIA_BRANCH=chrome/m156
SKIA_REVISION=ea1e651d7a105f5ca327dfd65d28957957279e2e
# The tree at SKIA_REVISION. Measured on skia.googlesource.com and confirmed
# identical on github.com/google/skia on 2026-12-25.
SKIA_TREE=7ffd1a5735f4784d13c9e1eda40dbf71dd021fd5
# Where a host is fetched into before it is believed. A failed blobless fetch
# leaves the host's URL in the repository config as the place to ask for the
# blobs, and a later checkout then goes back to that dead host for them, so
# every attempt gets a repository of its own that is thrown away on failure.
WORK=.skia-fetch

# A count of attempts per host, outside that range the default is used so a
# mistyped environment variable cannot mean "never retry" or "retry forever".
ATTEMPTS=${MORI_FETCH_ATTEMPTS:-3}
[[ "$ATTEMPTS" =~ ^[1-9]$ ]] || { echo "MORI_FETCH_ATTEMPTS must be a digit, using 3" >&2; ATTEMPTS=3; }

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mkdir -p "$SCRIPT_DIR/../third_party"
cd "$SCRIPT_DIR/../third_party"

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

# Both pins have to be there in the form git reports them, because everything
# below decides what to believe by comparing against them: a blank or a typo has
# to stop the fetch, and must never read as "any revision will do".
if [[ ! "$SKIA_REVISION" =~ ^[0-9a-f]{40}$ ]]; then
  log "$SKIA_BRANCH revision '$SKIA_REVISION' is not a git object id: not fetching"
  exit 1
fi
if [[ ! "$SKIA_TREE" =~ ^[0-9a-f]{40}$ ]]; then
  log "$SKIA_BRANCH tree '$SKIA_TREE' is not a git object id: not fetching"
  exit 1
fi

# try_host <url>: one host, at most $ATTEMPTS tries with a growing pause.
# Ends with the revision in $WORK, or removes it. Returns 2 for a host that
# serves the commit as the wrong tree, which is not worth retrying.
try_host() {
  local url=$1 attempt tree
  for ((attempt = 1; attempt <= ATTEMPTS; attempt++)); do
    rm -rf "$WORK"
    if git init --quiet --initial-branch=main "$WORK" \
        && ( cd "$WORK" && git fetch --quiet --filter=blob:none --depth 1 "$url" "$SKIA_REVISION" ) \
        && tree=$(git -C "$WORK" rev-parse "$SKIA_REVISION^{tree}"); then
      if [[ "$tree" != "$SKIA_TREE" ]]; then
        log "$url serves $SKIA_REVISION as tree $tree, expected $SKIA_TREE; not using it"
        rm -rf "$WORK"
        return 2
      fi
      return 0
    fi
    log "$url: attempt $attempt of $ATTEMPTS failed"
    rm -rf "$WORK"
    (( attempt < ATTEMPTS )) && sleep $(( attempt * 15 ))
  done
  return 1
}

if [[ "$(git -C skia rev-parse --verify --quiet HEAD 2>/dev/null)" != "$SKIA_REVISION" ]]; then
  fetched_from=
  for url in $SKIA_URLS; do
    log "fetching $SKIA_BRANCH ($SKIA_REVISION) from $url"
    try_host "$url" || continue
    rm -rf skia
    mv "$WORK" skia
    # Keep the host that served the checkout as origin, so the next maintenance
    # fetch and "git remote -v" say where these sources came from.
    git -C skia remote remove origin 2>/dev/null || true
    git -C skia remote add origin "$url"
    fetched_from=$url
    # Which host a checkout came from is recorded next to it, not inside it, so
    # the vendored tree stays exactly what upstream publishes.
    printf 'url=%s\nbranch=%s\nrevision=%s\ntree=%s\nfetched=%s\n' \
        "$url" "$SKIA_BRANCH" "$SKIA_REVISION" "$SKIA_TREE" \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > skia.provenance
    log "got $SKIA_REVISION from $url"
    break
  done
  rm -rf "$WORK"
  [[ -n "$fetched_from" ]] || { log "no host served $SKIA_REVISION: $SKIA_URLS"; exit 1; }
fi

cd skia
# `git sparse-checkout set --cone <dirs>` does not understand the flag on every
# git this runs under — measured on 2.34.1, where `--cone` becomes the first
# pattern, the tree comes out half-written and every command still reports
# success. `init --cone` followed by `set <dirs>` means the same thing on old
# and new git.
git sparse-checkout init --cone
git sparse-checkout set bin build_overrides experimental/ffmpeg gn include modules src \
    third_party
git checkout --quiet --detach "$SKIA_REVISION"

# A checkout can leave files out and still report success when the objects were
# fetched without their blobs and the host holding them is unreachable, so the
# two files the build starts from are checked before anything is believed.
for file in BUILD.gn include/core/SkCanvas.h; do
  [[ -s "$file" ]] || { log "$SKIA_REVISION is incomplete, $file is missing"; exit 1; }
done

# GN is a prebuilt binary, from a URL that resolves to whatever Google currently
# publishes under that revision and with no check of its own, so it comes through
# scripts/fetch-gn.sh, which compares it against scripts/gn-checksums.txt and
# leaves nothing in bin/ that it has not verified. Upstream's bin/fetch-gn is
# still what names the revision; fetch-gn.sh stops if that is not the pinned one.
"$SCRIPT_DIR/fetch-gn.sh" "$PWD"
