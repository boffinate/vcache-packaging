#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[ $# -eq 3 ] || die "usage: probe-upstream-varnish-revisions.sh <engine> <Debian-target> <workdir>"
ENGINE=$1 TARGET=$2
WORKDIR=$(prepare_workdir "$3")
TAG="upstream-revisions-$TARGET"
python3 "$REPO_ROOT/tools/matrix.py" env --engine "$ENGINE" --vmod cachetag --target "$TARGET" > "$WORKDIR/tmp/$TAG.env"
. "$WORKDIR/tmp/$TAG.env"
[ "$TARGET_FORMAT" = deb ] || die "real revision probe currently requires APT"
assert_target_platform "$TARGET_PLATFORM"
printf "TAG='%s'\nPKGFMT='deb'\n" "$TAG" >> "$WORKDIR/tmp/$TAG.env"
write_inner_prologue "$WORKDIR/tmp/$TAG.sh" "$TAG"
cat >> "$WORKDIR/tmp/$TAG.sh" <<'INNER'
. /repo/scripts/upstream-overlay-common.sh
repository
apt_install_retry python3
apt-cache madison varnish | awk '/packages.varnish-software.com/ {print $3}' | sort -V > /tmp/versions
python3 - "$ENGINE_VERSION" <<'PY'
import sys
from pathlib import Path
from collections import defaultdict
versions = defaultdict(list)
for v in Path('/tmp/versions').read_text().splitlines():
    source = v.split('-')[0]
    if source.rsplit('.', 1)[0] == sys.argv[1].rsplit('.', 1)[0]:
        versions[source].append(v)
pairs = [v for v in versions.values() if len(v) > 1]
if not pairs:
    raise SystemExit('No real packaging revision pair available')
pair = pairs[-1]
Path('/work/tmp/revision-pair.env').write_text(f"EARLIER='{pair[0]}'\nLATER='{pair[-1]}'\n")
PY
INNER
run_in_container "$TARGET_IMAGE" "$TARGET_PLATFORM" "$WORKDIR" "$TAG.sh" "$WORKDIR/logs/$TAG-discovery.log"
. "$WORKDIR/tmp/revision-pair.env"
OVERLAY_UPSTREAM_VERSION=$EARLIER "$REPO_ROOT/scripts/probe-upstream-varnish-overlay.sh" "$ENGINE" "$TARGET" "$WORKDIR/earlier"
BUILD_TAG="upstream-overlay-$ENGINE-$TARGET"
for strategy in exact source abi; do
  cp "$WORKDIR/earlier/tmp/$BUILD_TAG.env" "$WORKDIR/tmp/$TAG.env"
  printf "EARLIER='%s'\nLATER='%s'\nSTRATEGY='%s'\nBUILD_TAG='%s'\n" "$EARLIER" "$LATER" "$strategy" "$BUILD_TAG" >> "$WORKDIR/tmp/$TAG.env"
  write_inner_prologue "$WORKDIR/tmp/$TAG-upgrade.sh" "$TAG"
  cat >> "$WORKDIR/tmp/$TAG-upgrade.sh" <<'INNER'
. /repo/scripts/upstream-overlay-common.sh
repository
. /work/earlier/tmp/$BUILD_TAG-cohort.env
apt_install_retry /work/earlier/packages/$BUILD_TAG/$STRATEGY/*.deb python3 "varnish=$EARLIER"
BEFORE=$(sha256sum "$VMOD_DIR/libvmod_cachetag.so")
python3 /repo/tools/upstream_overlay_runtime.py
if [ "$STRATEGY" = exact ]; then
  if apt-get -y --no-remove install "varnish=$LATER"; then die "exact pin unexpectedly allowed revision upgrade"; fi
  test "$(dpkg-query -W -f='${Version}' varnish)" = "$EARLIER"
  RESULT='revision upgrade refused; earlier engine retained'
else
  apt_install_retry "varnish=$LATER"
  test "$(dpkg-query -W -f='${Version}' varnish)" = "$LATER"
  dpkg-query -W -f='${Provides}' varnish | grep -F "$STRICT_ABI"
  test "$BEFORE" = "$(sha256sum "$VMOD_DIR/libvmod_cachetag.so")"
  python3 /repo/tools/upstream_overlay_runtime.py
  RESULT='revision upgraded; unchanged module passed runtime test'
fi
printf 'PASS %s: %s -> %s: %s; module SHA256 %s\n' "$STRATEGY" "$EARLIER" "$LATER" "$RESULT" "$BEFORE"
INNER
  run_in_container "$TARGET_IMAGE" "$TARGET_PLATFORM" "$WORKDIR" "$TAG-upgrade.sh" "$WORKDIR/logs/$TAG-$strategy.log"
done
