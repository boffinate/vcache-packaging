#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[ $# -eq 3 ] || die "usage: probe-upstream-varnish-revisions.sh <engine> <target> <workdir>"
ENGINE=$1 TARGET=$2
WORKDIR=$(prepare_workdir "$3")
TAG="upstream-revisions-$TARGET"
python3 "$REPO_ROOT/tools/matrix.py" env --engine "$ENGINE" --vmod cachetag --target "$TARGET" > "$WORKDIR/tmp/$TAG.env"
. "$WORKDIR/tmp/$TAG.env"
[ "$ENGINE_FAMILY:$ENGINE_KIND" = varnish:release ] || die "select a release Varnish engine"
assert_target_platform "$TARGET_PLATFORM"
printf "TAG='%s'\nPKGFMT='%s'\n" "$TAG" "$TARGET_FORMAT" >> "$WORKDIR/tmp/$TAG.env"
write_inner_prologue "$WORKDIR/tmp/$TAG.sh" "$TAG"
cat >> "$WORKDIR/tmp/$TAG.sh" <<'INNER'
. /repo/scripts/upstream-overlay-common.sh
repository
case "$PKGFMT" in
deb)
  apt_install_retry python3
  apt-cache madison varnish | awk '/packages.varnish-software.com/ {print $3}' | sort -Vu > /tmp/versions
  ;;
rpm)
  dnf_install_retry python3
  dnf repoquery --repoid=varnish --qf '%{version}-%{release}' varnish | sort -Vu > /tmp/versions
  ;;
esac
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
. /work/tmp/revision-pair.env
cp /work/tmp/revision-pair.env "$EVIDENCE/revision-pair.txt"
if [ "$PKGFMT" = rpm ]; then
  step revision-abi-comparison
  dnf_install_retry "varnish-$EARLIER"
  test "$(rpm -q --qf '%{VERSION}-%{RELEASE}' varnish)" = "$EARLIER"
  rpm -q --provides varnish > "$EVIDENCE/earlier-provides.txt"
  dnf -y upgrade "varnish-$LATER"
  test "$(rpm -q --qf '%{VERSION}-%{RELEASE}' varnish)" = "$LATER"
  rpm -q --provides varnish > "$EVIDENCE/later-provides.txt"
  BEFORE_ABI=$(grep -E '^varnishd\(abi\)\([^)]+\) = ' "$EVIDENCE/earlier-provides.txt")
  AFTER_ABI=$(grep -E '^varnishd\(abi\)\([^)]+\) = ' "$EVIDENCE/later-provides.txt")
  [ -n "$BEFORE_ABI" ] && [ "$(printf '%s\n' "$BEFORE_ABI" | wc -l)" -eq 1 ] || die "missing or ambiguous strict ABI"
  [ "$BEFORE_ABI" = "$AFTER_ABI" ] || die "selected real RPM revisions do not retain the same strict ABI"
  printf '%s and %s provide %s\n' "$EARLIER" "$LATER" "$BEFORE_ABI" > "$EVIDENCE/revision-abi.txt"
fi
INNER
run_in_container "$TARGET_IMAGE" "$TARGET_PLATFORM" "$WORKDIR" "$TAG.sh" "$WORKDIR/logs/$TAG-discovery.log"
. "$WORKDIR/tmp/revision-pair.env"
OVERLAY_UPSTREAM_VERSION=$EARLIER "$REPO_ROOT/scripts/probe-upstream-varnish-overlay.sh" "$ENGINE" "$TARGET" "$WORKDIR/earlier"
BUILD_TAG="upstream-overlay-$ENGINE-$TARGET"
SUMMARY="$WORKDIR/logs/$TAG/revision-summary.txt"
: > "$SUMMARY"
for strategy in exact source abi; do
  cp "$WORKDIR/earlier/tmp/$BUILD_TAG.env" "$WORKDIR/tmp/$TAG.env"
  printf "EARLIER='%s'\nLATER='%s'\nSTRATEGY='%s'\nBUILD_TAG='%s'\nREVISION_TAG='%s'\n" "$EARLIER" "$LATER" "$strategy" "$BUILD_TAG" "$TAG" >> "$WORKDIR/tmp/$TAG.env"
  write_inner_prologue "$WORKDIR/tmp/$TAG-upgrade.sh" "$TAG"
  cat >> "$WORKDIR/tmp/$TAG-upgrade.sh" <<'INNER'
. /repo/scripts/upstream-overlay-common.sh
repository
. /work/earlier/tmp/$BUILD_TAG-cohort.env
step revision-runtime-install
case "$PKGFMT" in
deb) apt_install_retry /work/earlier/packages/$BUILD_TAG/$STRATEGY/*.deb python3 "varnish=$EARLIER" ;;
rpm)
  dnf_install_retry /work/earlier/packages/$BUILD_TAG/$STRATEGY/*.rpm python3 "varnish-$EARLIER"
  ! rpm -q varnish-devel
  rpm -q --requires varnish-overlay-vmod-cachetag
  ;;
esac
installed_version() {
  case "$PKGFMT" in
  deb) dpkg-query -W -f='${Version}' varnish ;;
  rpm) rpm -q --qf '%{VERSION}-%{RELEASE}' varnish ;;
  esac
}
test "$(installed_version)" = "$EARLIER"
BEFORE=$(sha256sum "$VMOD_DIR/libvmod_cachetag.so")
python3 /repo/tools/upstream_overlay_runtime.py
step revision-upgrade
if [ "$STRATEGY" = exact ]; then
  case "$PKGFMT" in
  deb) if apt-get -y --no-remove install "varnish=$LATER"; then die "exact pin unexpectedly allowed revision upgrade"; fi ;;
  rpm) if dnf -y --best upgrade "varnish-$LATER"; then die "exact pin unexpectedly allowed revision upgrade"; fi ;;
  esac
  test "$(installed_version)" = "$EARLIER"
  RESULT='revision upgrade refused; earlier engine retained'
else
  case "$PKGFMT" in
  deb) apt_install_retry "varnish=$LATER" ;;
  rpm) dnf -y --best upgrade "varnish-$LATER" ;;
  esac
  test "$(installed_version)" = "$LATER"
  RESULT='revision upgraded; unchanged module passed runtime test'
fi
case "$PKGFMT" in
deb)
  dpkg-query -W -f='${Provides}' varnish | tr ',' '\n' | sed 's/^[[:space:]]*//' | grep -Fx "$STRICT_ABI"
  dpkg-query -W -f='${Depends}\n' varnish-overlay-vmod-cachetag
  ;;
rpm)
  rpm -q --provides varnish | grep -Fx "$STRICT_ABI"
  rpm -q --requires varnish-overlay-vmod-cachetag
  rpm -qa > "/work/logs/$REVISION_TAG/runtime-$STRATEGY-packages.txt"
  dnf check
  ;;
esac
test "$BEFORE" = "$(sha256sum "$VMOD_DIR/libvmod_cachetag.so")"
python3 /repo/tools/upstream_overlay_runtime.py
printf 'PASS %s: %s -> %s: %s; module SHA256 %s\n' "$STRATEGY" "$EARLIER" "$LATER" "$RESULT" "$BEFORE" \
  | tee -a "/work/logs/$REVISION_TAG/revision-summary.txt"
INNER
  run_in_container "$TARGET_IMAGE" "$TARGET_PLATFORM" "$WORKDIR" "$TAG-upgrade.sh" "$WORKDIR/logs/$TAG-$strategy.log"
done
