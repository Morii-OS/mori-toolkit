#!/usr/bin/env bash
# Puts a checked GN binary into a Skia checkout, the way Skia's own bin/fetch-gn
# does but only after the download has been verified:
#
#   * scripts/gn-checksums.txt names the revision and the SHA-256 of every
#     artifact, and bin/fetch-gn's own revision has to be the pinned one, so a
#     Skia that starts asking for different GN stops rather than following it;
#   * the downloaded archive has to hash to its pin, be its pinned size, and
#     come from a URL that names the same hash (CIPD serves its packages from
#     store/SHA256/<hash>), which is upstream's own identifier for these bytes;
#   * the binary taken out of the archive has to hash to its own pin, which is
#     the file a build runs;
#   * anything not pinned — a platform, a revision, a pins file that is missing
#     or malformed — stops the fetch with an error instead of falling back to an
#     unchecked download.
#
# Nothing reaches the checkout before it has been checked: the archive and the
# extracted binary are made in a temporary directory that is removed on exit, so
# a failure leaves no GN binary behind for a build to run.
#
# MORI_GN_URLS (space separated download bases, each ending where "/gn/gn"
# begins) and MORI_GN_PINS exist so the tests can point this at a fixture.
set -Eeuo pipefail

SKIA_DIR="${1:?usage: fetch-gn.sh SKIA-DIR}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PINS="${MORI_GN_PINS:-$SCRIPT_DIR/gn-checksums.txt}"
URLS="${MORI_GN_URLS:-https://chrome-infra-packages.appspot.com/dl}"
ATTEMPTS="${MORI_FETCH_ATTEMPTS:-3}"
[[ "$ATTEMPTS" =~ ^[1-9]$ ]] || { echo "MORI_FETCH_ATTEMPTS must be a digit, using 3" >&2; ATTEMPTS=3; }

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die() { log "gn: $*"; exit 1; }
sha() { sha256sum < "$1" | cut -d' ' -f1; }
bytes() { wc -c < "$1" | tr -d '[:space:]'; }

# The same machine names bin/fetch-gn builds its URL from, written out here
# because this script has to know which pin to look up before running upstream.
case "$(uname -s)" in
  Darwin) os=mac ;;
  Linux) os=linux ;;
  MINGW*|MSYS*|CYGWIN*) os=windows ;;
  *) die "gn-checksums.txt has nothing to check a GN for $(uname -s) against" ;;
esac
case "$(uname -m)" in
  x86_64|amd64) cpu=amd64 ;;
  aarch64|arm64) cpu=arm64 ;;
  *) die "gn-checksums.txt has nothing to check a GN for $(uname -m) against" ;;
esac
platform="$os-$cpu"
gn_name=gn
if [[ "$os" == windows ]]; then gn_name=gn.exe; fi

[[ -f "$SKIA_DIR/bin/fetch-gn" ]] \
    || die "$SKIA_DIR/bin/fetch-gn is not there, so which GN the build wants is unknown"
[[ -s "$PINS" ]] || die "no checksums at $PINS, so nothing can be verified: not fetching"

# The revision upstream asks CIPD for, and the one that has been checked here.
# Anything other than exactly one revision in the one form is a script this one
# does not understand, so it stops rather than guessing.
mapfile -t revisions < <(awk -F"'" '/^[[:space:]]*rev[[:space:]]*=/ { print $2 }' "$SKIA_DIR/bin/fetch-gn")
if (( ${#revisions[@]} != 1 )); then
  die "$SKIA_DIR/bin/fetch-gn names ${#revisions[@]} revisions, expected the one it asks CIPD for"
fi
upstream="${revisions[0]}"
[[ "$upstream" =~ ^[0-9a-f]{40}$ ]] \
    || die "$SKIA_DIR/bin/fetch-gn names '$upstream', which is not a git revision"

mapfile -t records < <(awk '$1 == "revision" { print $2 }' "$PINS")
if (( ${#records[@]} != 1 )); then
  die "$PINS names ${#records[@]} revision lines, expected exactly one"
fi
pinned="${records[0]}"
[[ "$pinned" =~ ^[0-9a-f]{40}$ ]] || die "$PINS pins '$pinned', which is not a git revision"
if [[ "$upstream" != "$pinned" ]]; then
  die "the Skia tree asks for GN $upstream but $PINS has only verified $pinned: measure the new package and record it before building"
fi

mapfile -t fields < <(awk -v p="$platform" '$1 == "pin" && $2 == p { print $3; print $4; print $5; print $6 }' "$PINS")
if (( ${#fields[@]} > 4 )); then
  die "$PINS holds more than one pin for $platform, so which GN to check against is ambiguous"
fi
if (( ${#fields[@]} != 4 )); then
  die "$PINS has no pin for $platform: not fetching a GN that cannot be checked"
fi
archive_sha=${fields[0]} archive_bytes=${fields[1]} gn_sha=${fields[2]} gn_bytes=${fields[3]}
if [[ ! "$archive_sha" =~ ^[0-9a-f]{64}$ || ! "$gn_sha" =~ ^[0-9a-f]{64}$ \
   || ! "$archive_bytes" =~ ^[1-9][0-9]*$ || ! "$gn_bytes" =~ ^[1-9][0-9]*$ ]]; then
  die "$PINS's pin for $platform reads '$archive_sha $archive_bytes $gn_sha $gn_bytes', expected two SHA-256 sums and two sizes"
fi

tmp=
# Whether what is in the checkout is already known not to be the verified GN. If
# it is not and no verified one can be fetched, the one that was there has to go:
# a build that cannot find GN stops, where a build that finds an unchecked one
# would run it.
stale=false
cleanup() {
  local status=$?
  if [[ -n "$tmp" ]]; then rm -rf "$tmp"; fi
  if (( status != 0 )) && [[ "$stale" == true ]]; then
    rm -f "$SKIA_DIR/bin/$gn_name" "$SKIA_DIR/third_party/gn/$gn_name"
    log "removed the unchecked bin/$gn_name, because no verified GN for $platform could be fetched"
  fi
}
trap cleanup EXIT

tmp="$(mktemp -d)"

if [[ -f "$SKIA_DIR/bin/$gn_name" ]]; then
  if [[ "$(sha "$SKIA_DIR/bin/$gn_name")" == "$gn_sha" ]]; then
    log "bin/$gn_name is already the checked $platform GN $pinned, keeping it"
    exit 0
  fi
  stale=true
  log "bin/$gn_name is not the checked $platform GN $pinned, replacing it"
fi

archive="$tmp/gn.zip"
member="$tmp/$gn_name"

for base in $URLS; do
  url="$base/gn/gn/$platform/+/git_revision:$pinned"
  log "fetching $platform GN $pinned from $base"
  rm -f "$archive"
  if ! effective="$(curl --fail --silent --show-error --location --max-redirs 5 \
              --retry "$ATTEMPTS" --retry-delay 5 --connect-timeout 20 --max-time 900 \
              --write-out '%{url_effective}' --output "$archive" "$url")"; then
    log "$base would not serve GN $pinned for $platform"
    continue
  fi
  if [[ ! -s "$archive" ]]; then
    die "$base served nothing for GN $pinned for $platform"
  fi

  got="$(sha "$archive")"
  [[ "$got" == "$archive_sha" ]] \
      || die "$base served GN $pinned for $platform as $got, $PINS expects $archive_sha: not using it"
  size="$(bytes "$archive")"
  [[ "$size" == "$archive_bytes" ]] \
      || die "$base served $size bytes of GN for $platform, $PINS expects $archive_bytes: not using it"

  # Google's host names the object by its hash in the URL it redirects to. A
  # host that names these bytes by a different hash is not serving what was
  # measured, so this is checked even though the archive has just hashed right.
  named="$(printf '%s\n' "$effective" | sed -n 's#.*/store/SHA256/\([0-9a-f]\{64\}\).*#\1#p')"
  if [[ -n "$named" && "$named" != "$archive_sha" ]]; then
    die "$base serves these bytes as $named in $effective but $PINS measured $archive_sha: not using it"
  fi

  # Only the one member is taken out, and it is written by this script under the
  # name it wants, so a member cannot land anywhere else.
  python3 - "$archive" "$gn_name" "$member" <<'PY' || die "$base's archive does not hold $gn_name"
import sys, zipfile
archive, name, out = sys.argv[1:4]
try:
    with zipfile.ZipFile(archive) as package:
        if name not in package.namelist():
            sys.exit(1)
        data = package.read(name)
except Exception:
    sys.exit(1)
with open(out, 'wb') as file:
    file.write(data)
PY
  got="$(sha "$member")"
  [[ "$got" == "$gn_sha" ]] \
      || die "$base's GN $pinned for $platform is $got, $PINS expects $gn_sha: not using it"
  size="$(bytes "$member")"
  [[ "$size" == "$gn_bytes" ]] \
      || die "$base's GN $pinned for $platform is $size bytes, $PINS expects $gn_bytes: not using it"

  mkdir -p "$SKIA_DIR/bin" "$SKIA_DIR/third_party/gn"
  install -m 0755 "$member" "$SKIA_DIR/bin/$gn_name"
  # bin/fetch-gn also leaves a copy where depot_tools' gn wrapper looks for it.
  install -m 0755 "$member" "$SKIA_DIR/third_party/gn/$gn_name"

  # Next to the checkout, as skia.provenance is, so the vendored tree stays
  # exactly what upstream published. The bucket path is recorded without the
  # query, which is a time-limited signature for the fetch rather than part of
  # where the package lives.
  {
    printf 'platform=%s\n' "$platform"
    printf 'package=gn/gn/%s\n' "$platform"
    printf 'revision=%s\n' "$pinned"
    printf 'url=%s\n' "$url"
    printf 'served-from=%s\n' "${effective%%\?*}"
    printf 'archive-sha256=%s\narchive-bytes=%s\n' "$archive_sha" "$archive_bytes"
    printf '%s-sha256=%s\n%s-bytes=%s\n' "$gn_name" "$gn_sha" "$gn_name" "$gn_bytes"
    printf 'checked-against=%s\n' "$PINS"
    printf 'fetched=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  } > "$(dirname "$SKIA_DIR")/gn.provenance"

  log "got checked GN $pinned for $platform from $base"
  exit 0
done

die "no host served a GN for $platform that could be checked: $URLS"
