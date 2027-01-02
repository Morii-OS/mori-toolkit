#!/usr/bin/env bash
# Checks what scripts/fetch-gn.sh and scripts/fetch-skia.sh refuse.
#
# Each case below is a download or a checkout that must NOT be believed, against
# fixtures this script makes, so that the checks are shown to be doing something:
# a tampered artifact, a revision that has moved, a size that does not match, a
# pin that is missing or broken, an archive that holds no GN, all have to end
# with no GN binary placed anywhere a build could run it. Two cases are
# deliberately accepted downloads, because a check that had silently stopped
# applying would otherwise read as a passing test.
#
# Nothing here reaches the network: the download host is a server on 127.0.0.1
# started below and the Skia hosts are local git repositories.
set -Eeuo pipefail

# A shell that cannot set the requested locale says so on stderr in a line that
# reads like a tool failure, which is what crashed() looks for.
export LC_ALL=C

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
case "$(uname -s)" in Darwin) os=mac ;; Linux) os=linux ;; *) os=other ;; esac
case "$(uname -m)" in x86_64|amd64) cpu=amd64 ;; aarch64|arm64) cpu=arm64 ;; *) cpu=other ;; esac
platform="$os-$cpu"
gn_name=gn
if [[ "$os" == windows ]]; then gn_name=gn.exe; fi

work="$(mktemp -d)"
server=
stop() { if [[ -n "$server" ]]; then kill "$server" 2>/dev/null || true; fi; }
trap 'stop; rm -rf "$work"' EXIT

pass=0 fail=0
ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
bad() { fail=$((fail + 1)); printf 'FAIL %s\n' "$1"; if [[ -n "${2:-}" ]]; then printf '     %s\n' "$2"; fi; }

# A refusal has to be the script saying no, not a tool falling over on the way:
# otherwise a check that had stopped being reachable still reads as one that
# worked. These are the ways that happens here.
CRASHES='unbound variable|syntax error|command not found|Traceback|uninitialized|cannot open'
crashed() { printf '%s\n' "$1" | grep -qE "$CRASHES"; }

# ran <name> <pass|fail> <needle in its output> <command> [args...]
ran() {
  local name=$1 expect=$2 needle=$3
  shift 3
  local out status
  out="$("$@" 2>&1)" && status=0 || status=$?
  if crashed "$out"; then
    bad "$name: stopped on a shell error, not on a refusal" "$(printf '%s\n' "$out" | grep -m1 -E "$CRASHES")"
    return
  fi
  if [[ "$expect" == pass && $status -ne 0 ]]; then
    bad "$name: expected it to be accepted, exit $status" "$(printf '%s\n' "$out" | tail -1)"
    return
  fi
  if [[ "$expect" == fail && $status -eq 0 ]]; then
    bad "$name: expected it to be refused, but it was accepted"
    return
  fi
  if [[ -n "$needle" && "$out" != *"$needle"* ]]; then
    bad "$name: stopped for some other reason" "wanted: $needle"
    printf '     got: %s\n' "$(printf '%s\n' "$out" | tail -1)"
    return
  fi
  ok "$name"
}

# holds <name> <path> [absent] : the GN binary must not be left behind on a refusal
holds() {
  local name=$1 path=$2 want=${3:-there}
  if [[ "$want" == absent ]] && [[ -e "$path" ]]; then
    bad "$name: refused, yet $path is in place for a build to run"
  elif [[ "$want" == there ]] && [[ ! -s "$path" ]]; then
    bad "$name: accepted, yet $path is missing or empty"
  else
    ok "$name: $path $(if [[ "$want" == absent ]]; then echo 'not left behind'; else echo 'in place'; fi)"
  fi
}

# ------------------------------------------------------------- the GN fixture
mkdir -p "$work/www"
python3 - "$work/www" "$gn_name" <<'PY'
import json, os, sys, zipfile
root, name = sys.argv[1], sys.argv[2]
gn = b'#!/bin/sh\nprintf "gn fixture\n"\n'
with open(os.path.join(root, name), 'wb') as file:
    file.write(gn)
with zipfile.ZipFile(os.path.join(root, 'gn.zip'), 'w') as package:
    package.writestr('.cipdpkg/manifest.json',
                     json.dumps({'package_name': 'gn/gn/' + root, 'install_mode': 'copy'}).encode())
    package.writestr(name, gn)
with zipfile.ZipFile(os.path.join(root, 'no-gn.zip'), 'w') as package:
    package.writestr('something-else', b'nothing here to run')
PY

hash_of() { sha256sum < "$1" | cut -d' ' -f1; }
size_of() { wc -c < "$1" | tr -d '[:space:]'; }
archive_sha="$(hash_of "$work/www/gn.zip")" archive_bytes="$(size_of "$work/www/gn.zip")"
gn_sha="$(hash_of "$work/www/$gn_name")" gn_bytes="$(size_of "$work/www/$gn_name")"
nogn_sha="$(hash_of "$work/www/no-gn.zip")" nogn_bytes="$(size_of "$work/www/no-gn.zip")"
revision=1111111111111111111111111111111111111111
moved=2222222222222222222222222222222222222222

# The checksums file the fixture would pass with, then the broken ones made from
# it, each by one edit so what was changed is the thing under test.
printf 'revision %s\npin %s %s %s %s %s\n' \
    "$revision" "$platform" "$archive_sha" "$archive_bytes" "$gn_sha" "$gn_bytes" > "$work/pins"
sed "s/^pin $platform .*/pin other-platform $archive_sha $archive_bytes $gn_sha $gn_bytes/" \
    "$work/pins" > "$work/pins-other-platform"
sed "s/^pin $platform \([^ ]*\) \([^ ]*\) /pin $platform $archive_sha $((archive_bytes + 1)) /" \
    "$work/pins" > "$work/pins-bad-archive-size"
sed "s/^pin $platform \([^ ]*\) \([^ ]*\) \([^ ]*\) /pin $platform ${archive_sha%?} $archive_bytes $gn_sha /" \
    "$work/pins" > "$work/pins-bad-hex"
sed "s/^pin $platform .*/pin $platform $nogn_sha $nogn_bytes $gn_sha $gn_bytes/" \
    "$work/pins" > "$work/pins-no-gn-inside"
# A record whose two halves disagree: the archive named here is the fixture's, but
# the binary supposedly inside it is not, so the file about to be installed is the
# one thing the record does not describe.
sed "s/^pin $platform .*/pin $platform $archive_sha $archive_bytes $(printf '3%.0s' $(seq 64)) $gn_bytes/" \
    "$work/pins" > "$work/pins-wrong-binary"
sed "s/^pin $platform .*/pin $platform $archive_sha $archive_bytes $gn_sha $((gn_bytes + 1))/" \
    "$work/pins" > "$work/pins-wrong-binary-size"
printf 'pin %s %s %s %s %s\n' "$platform" "$archive_sha" "$archive_bytes" "$gn_sha" "$gn_bytes" \
    > "$work/pins-no-revision"

# fake_skia <dir> [revision] [lines] : the tree fetch-gn.sh is handed. With zero
# lines there is a bin/fetch-gn that names no revision at all.
fake_skia() {
  local dir=$1 rev=${2:-$revision} lines=${3:-1}
  mkdir -p "$dir/bin"
  : > "$dir/bin/fetch-gn"
  local i
  for ((i = 1; i <= lines; i++)); do printf "  rev = '%s'\n" "$rev" >> "$dir/bin/fetch-gn"; done
}

# ------------------------------------------------------- the download host
python3 - "$work" > "$work/port" <<'PY' &
import hashlib, http.server, os, sys
root = sys.argv[1]
good = open(os.path.join(root, 'www', 'gn.zip'), 'rb').read()
no_gn = open(os.path.join(root, 'www', 'no-gn.zip'), 'rb').read()
named = hashlib.sha256(good).hexdigest()
# One byte of the archive changed, so it is the length that was measured and only
# the hash that says otherwise.
flipped = good[:-5] + bytes([good[-5] ^ 0xFF]) + good[-4:]

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    hits = 0

    def log_message(self, *args):
        pass

    def reply(self, body):
        self.send_response(200)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        parts = [p for p in self.path.split('?')[0].split('/') if p]
        scene, path = (parts[0] if parts else ''), '/'.join(parts[1:])
        # How many package requests have been made, so that a script which says it
        # stopped on its record can be shown to have made no download at all.
        if scene == 'count':
            return self.reply(str(Handler.hits).encode())
        Handler.hits += 1
        if path.startswith('dl/gn/gn/'):
            if scene == 'mislabel':
                # Names the bytes by a hash that is not the one measured.
                return self.redirect('/%s/store/SHA256/%s' % (scene, 'f' * 64))
            if scene == 'no-gn-inside':
                return self.redirect('/%s/store/SHA256/%s' % (scene, hashlib.sha256(no_gn).hexdigest()))
            return self.redirect('/%s/store/SHA256/%s' % (scene, named))
        if not path.startswith('store/SHA256/'):
            return self.send_error(404, 'not a package')
        if scene == 'absent':
            return self.send_error(404, 'nothing published here')
        if scene == 'empty':
            return self.reply(b'')
        if scene == 'tampered':
            return self.reply(good + b'and one more file than was measured')
        if scene == 'flipped':
            return self.reply(flipped)
        if scene == 'no-gn-inside':
            return self.reply(no_gn)
        self.reply(good)

    def redirect(self, path):
        self.send_response(302)
        self.send_header('Location', path)
        self.send_header('Content-Length', '0')
        self.end_headers()

server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
print(server.server_address[1], flush=True)
server.serve_forever()
PY
server=$!
for _ in $(seq 40); do
  if [[ -s "$work/port" ]]; then break; fi
  sleep 0.25
done
if [[ ! -s "$work/port" ]]; then echo "the fixture download host never started"; exit 1; fi
base="http://127.0.0.1:$(cat "$work/port")"
closed="http://127.0.0.1:1/dl"

# Fetch one case into its own Skia-shaped directory.
# gn_case <name> <pass|fail> <needle> <scene> <pins> [skia-revision] [extra args...]
gn_case() {
  local name=$1 expect=$2 needle=$3 scene=$4 pins=$5 uprev=${6:-$revision}
  shift 5
  local dir
  dir="$work/case-$(printf '%s' "$name" | tr -cs '[:alnum:]' '-')"
  rm -rf "$dir"; mkdir -p "$dir"
  fake_skia "$dir/skia" "$uprev" "${1:-1}"
  local out
  out="$(MORI_GN_URLS="$base/$scene/dl" MORI_GN_PINS="$pins" \
        bash "$REPO/scripts/fetch-gn.sh" "$dir/skia" 2>&1)" && local status=0 || local status=$?
  if crashed "$out"; then
    bad "$name: stopped on a shell error, not on a refusal" "$(printf '%s\n' "$out" | grep -m1 -E "$CRASHES")"
  elif [[ "$expect" == pass && $status -ne 0 ]]; then
    bad "$name: expected it to be accepted, exit $status" "$(printf '%s\n' "$out" | tail -1)"
  elif [[ "$expect" == fail && $status -eq 0 ]]; then
    bad "$name: expected it to be refused, but it was accepted"
  elif [[ -n "$needle" && "$out" != *"$needle"* ]]; then
    bad "$name: stopped for some other reason" "wanted: $needle"
    printf '     got: %s\n' "$(printf '%s\n' "$out" | tail -1)"
  else
    ok "$name"
  fi
  printf '%s' "$out" > "$dir/log"
  echo "$dir" > "$work/last-dir"
}

# ------------------------------------------------------------------- the cases
# Accepted: the archive, the URL it is served from and the binary inside it all
# match what was measured.
gn_case "a checked GN is installed" pass "got checked GN" good "$work/pins"
dir="$(cat "$work/last-dir")"
holds "and bin/gn is the checked binary" "$dir/skia/bin/gn"
if [[ -s "$dir/skia/bin/gn" ]]; then
  if [[ "$(hash_of "$dir/skia/bin/gn")" == "$gn_sha" ]]; then
    ok "and it is the file that was measured, by its own hash"
  else
    bad "bin/gn is not the pinned binary" "$(hash_of "$dir/skia/bin/gn")"
  fi
fi
if grep -q "^archive-sha256=$archive_sha" "$dir/skia/../gn.provenance" 2>/dev/null \
   && grep -q "^url=$base/good/dl/gn/gn/" "$dir/skia/../gn.provenance"; then
  ok "and where it came from and what it hashes to are recorded next to it"
else
  bad "gn.provenance does not record the download" "$(cat "$dir/skia/../gn.provenance" 2>/dev/null)"
fi

gn_case "a tampered archive is refused" fail "not using it" tampered "$work/pins"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

# The same archive with one byte changed: the length matches what was measured, so
# only the hash says this is not the file that was looked at.
gn_case "an archive changed in one byte is refused" fail "not using it" flipped "$work/pins"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

gn_case "an archive named by a different hash is refused" fail "not using it" mislabel "$work/pins"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

gn_case "an archive that holds no GN is refused" fail "does not hold $gn_name" no-gn-inside "$work/pins-no-gn-inside"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

gn_case "a host that serves nothing is refused" fail "served nothing" empty "$work/pins"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

gn_case "a host that does not have the package is refused" fail "no host served" absent "$work/pins"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

# The binary inside an archive that is itself the measured one: what is about to be
# installed has to be the file the record describes, not just its container.
gn_case "a GN that is not the recorded binary is refused" fail "not using it" good "$work/pins-wrong-binary"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

gn_case "a GN of the wrong length is refused" fail "not using it" good "$work/pins-wrong-binary-size"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

# Refusals that come from the record rather than from the download. The host in
# front of them would serve the pinned package, so a script that went on to fetch
# anyway is visible here as requests made and a binary installed, not just as an
# exit status that happens to be wrong for some other reason.
# record_case <name> <needle> <pins> [revision asked for by Skia] [revision lines]
record_case() {
  local name=$1 needle=$2 pins=$3 uprev=${4:-$revision} lines=${5:-1}
  local dir
  dir="$work/record-$(printf '%s' "$name" | tr -cs '[:alnum:]' '-')"
  rm -rf "$dir"; fake_skia "$dir/skia" "$uprev" "$lines"
  local before after
  before="$(curl -fsS "$base/count")"
  ran "$name" fail "$needle" env MORI_GN_URLS="$base/good/dl" MORI_GN_PINS="$pins" \
      bash "$REPO/scripts/fetch-gn.sh" "$dir/skia"
  after="$(curl -fsS "$base/count")"
  if [[ "$before" == "$after" && ! -e "$dir/skia/bin/gn" ]]; then
    ok "$name: it stopped before asking the host for anything"
  else
    bad "$name: went on to fetch" "$((after - before)) requests, bin/gn $([[ -e "$dir/skia/bin/gn" ]] && echo installed || echo absent)"
  fi
}

record_case "a missing checksums file stops the fetch" "nothing can be verified" "$work/does-not-exist"
record_case "a machine with no pin stops the fetch" "no pin for $platform" "$work/pins-other-platform"
record_case "a pin with no revision stops the fetch" "revision lines, expected exactly one" "$work/pins-no-revision"
record_case "a truncated hash stops the fetch" "expected two SHA-256 sums and two sizes" "$work/pins-bad-hex"
record_case "Skia asking for another GN revision stops the fetch" "has only verified $revision" "$work/pins" "$moved"
record_case "a bin/fetch-gn this script cannot read stops the fetch" "names 0 revisions" "$work/pins" "$revision" 0
record_case "two revisions in bin/fetch-gn stop the fetch" "names 2 revisions" "$work/pins" "$revision" 2
ran "a Skia with no bin/fetch-gn stops the fetch" fail "is not there" \
    env MORI_GN_URLS="$base/good/dl" MORI_GN_PINS="$work/pins" \
    bash "$REPO/scripts/fetch-gn.sh" "$work/nofetchgn"

# A pin that only says something the download can contradict is checked against
# the download, so this one does reach the host; what matters is that the bytes
# are then not used.
gn_case "a pin whose archive size is wrong is refused" fail "expects $((archive_bytes + 1))" good "$work/pins-bad-archive-size"
dir="$(cat "$work/last-dir")"
holds "with no GN left where a build would run it" "$dir/skia/bin/gn" absent

# An already-installed GN that hashes right is kept without asking a host, so a
# rebuild does not depend on the download being reachable. A GN that hashes wrong
# is the one case where something already in the checkout has to be removed: the
# build would otherwise run a binary nothing has checked.
fake_skia "$work/keep/skia"
cp "$work/www/$gn_name" "$work/keep/skia/bin/gn"
chmod 0755 "$work/keep/skia/bin/gn"
ran "the checked GN already in place is kept without a download" pass "already the checked" \
    env MORI_GN_URLS="$closed" MORI_GN_PINS="$work/pins" \
    bash "$REPO/scripts/fetch-gn.sh" "$work/keep/skia"
holds "and it is still the checked binary" "$work/keep/skia/bin/gn"
printf 'not gn\n' > "$work/keep/skia/bin/gn"
ran "a GN that is not the checked one is refused when it cannot be replaced" fail "no host served" \
    env MORI_GN_URLS="$closed" MORI_GN_PINS="$work/pins" \
    bash "$REPO/scripts/fetch-gn.sh" "$work/keep/skia"
holds "and the unchecked binary is taken out of the checkout" "$work/keep/skia/bin/gn" absent

# ------------------------------------------------------------ the Skia checkout
# fetch-skia.sh runs from a copy of scripts/ with its pins moved one at a time, so
# what is refused is the pin or the tree and not something else, and so its
# third_party/ is a temporary directory rather than a real checkout.
skia_scripts="$work/tree/scripts"
mkdir -p "$skia_scripts"
cp "$REPO/scripts/fetch-skia.sh" "$REPO/scripts/fetch-gn.sh" \
   "$REPO/scripts/gn-checksums.txt" "$skia_scripts/"

# commit <dir> <files...> : a repository with the named files, printing its
# revision and tree.
commit() {
  local dir=$1
  shift
  mkdir -p "$dir/bin"
  printf "  rev = '%s'\n" "$revision" > "$dir/bin/fetch-gn"
  local file
  for file in "$@"; do
    mkdir -p "$dir/$(dirname "$file")"
    printf 'not the real %s\n' "$file" > "$dir/$file"
  done
  git -C "$dir" init --quiet --initial-branch=main
  git -C "$dir" -c user.email=fetch@tests.invalid -c user.name=fetch add -A
  git -C "$dir" -c user.email=fetch@tests.invalid -c user.name=fetch commit --quiet -m fixture
  printf '%s %s\n' "$(git -C "$dir" rev-parse HEAD)" "$(git -C "$dir" rev-parse 'HEAD^{tree}')"
}

complete_host="$work/skia-host"
read -r complete_revision complete_tree < <(commit "$complete_host" BUILD.gn include/core/SkCanvas.h)

# The same files except the one the build also starts from.
short_host="$work/skia-host-short"
read -r short_revision short_tree < <(commit "$short_host" BUILD.gn)

# skia_case <name> <pass|fail> <needle> <revision pin> <tree pin> <host> <GN scene>
skia_case() {
  local name=$1 expect=$2 needle=$3 rev=$4 tree=$5 host=$6 scene=$7
  local case_dir
  case_dir="$work/skia-case-$(printf '%s' "$name" | tr -cs '[:alnum:]' '-')"
  rm -rf "$case_dir"; mkdir -p "$case_dir/scripts"
  cp -r "$skia_scripts/." "$case_dir/scripts/"
  sed -e "s/^SKIA_REVISION=.*/SKIA_REVISION=$rev/" \
      -e "s/^SKIA_TREE=.*/SKIA_TREE=$tree/" "$skia_scripts/fetch-skia.sh" \
      > "$case_dir/scripts/fetch-skia.sh"
  local out status
  out="$(MORI_SKIA_URLS="$host" MORI_FETCH_ATTEMPTS=1 \
        MORI_GN_URLS="$base/$scene/dl" MORI_GN_PINS="$work/pins" \
        bash "$case_dir/scripts/fetch-skia.sh" 2>&1)" && status=0 || status=$?
  echo "$case_dir" > "$work/last-skia-dir"
  if crashed "$out"; then
    bad "$name: stopped on a shell error, not on a refusal" "$(printf '%s\n' "$out" | grep -m1 -E "$CRASHES")"
  elif [[ "$expect" == pass && $status -ne 0 ]]; then
    bad "$name: expected the checkout to be accepted, exit $status" "$(printf '%s\n' "$out" | tail -1)"
  elif [[ "$expect" == fail && $status -eq 0 ]]; then
    bad "$name: expected the checkout to be refused, but it was accepted"
  elif [[ -n "$needle" && "$out" != *"$needle"* ]]; then
    bad "$name: stopped for some other reason" "wanted: $needle"
    printf '     got: %s\n' "$(printf '%s\n' "$out" | tail -1)"
  else
    ok "$name"
  fi
}

skia_case "a host serving the revision as another tree is not used" fail \
    "not using it" "$complete_revision" "$moved" "$complete_host" good
skia_case "a pin that is not an object id stops the fetch" fail \
    "is not a git object id" "$complete_revision" "" "$complete_host" good
skia_case "a revision pin that is not an object id stops the fetch" fail \
    "is not a git object id" "" "$complete_tree" "$complete_host" good
skia_case "a checkout missing a file the build starts from is refused" fail \
    "is incomplete" "$short_revision" "$short_tree" "$short_host" good

# The whole path, end to end: the tree is verified, the checkout is made, and the
# GN comes from the fixture host with its hashes checked.
skia_case "a host serving the pinned tree is used, with a checked GN" pass \
    "got checked GN" "$complete_revision" "$complete_tree" "$complete_host" good
case_dir="$(cat "$work/last-skia-dir")"
skia="$case_dir/third_party/skia"
if [[ "$(git -C "$skia" rev-parse HEAD 2>/dev/null)" == "$complete_revision" \
   && "$(git -C "$skia" rev-parse 'HEAD^{tree}')" == "$complete_tree" ]]; then
  ok "and what is checked out is the revision and tree that were pinned"
else
  bad "the checkout is not the pinned tree" "$(git -C "$skia" rev-parse HEAD 2>/dev/null)"
fi
if grep -q "^tree=$complete_tree" "$case_dir/third_party/skia.provenance" 2>/dev/null; then
  ok "and where the sources came from is recorded next to them"
else
  bad "skia.provenance does not record the tree" "$(cat "$case_dir/third_party/skia.provenance" 2>/dev/null)"
fi
if [[ -s "$skia/bin/gn" && "$(hash_of "$skia/bin/gn")" == "$gn_sha" ]]; then
  ok "and the GN in it is the checked one"
else
  bad "bin/gn is not the checked GN" "$(hash_of "$skia/bin/gn" 2>/dev/null)"
fi

# A tree that verifies but a GN that does not: the sources may be there, the
# binary the build runs has to not be.
skia_case "a checked tree still refuses an unchecked GN" fail \
    "not using it" "$complete_revision" "$complete_tree" "$complete_host" tampered
case_dir="$(cat "$work/last-skia-dir")"
holds "so no GN is left in that checkout" "$case_dir/third_party/skia/bin/gn" absent

printf '\n%d accepted, %d refused wrongly\n' "$pass" "$fail"
if (( fail > 0 )); then exit 1; fi
