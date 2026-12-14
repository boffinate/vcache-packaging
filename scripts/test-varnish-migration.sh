#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[ $# -eq 5 ] || die "usage: test-varnish-migration.sh <engine> <target> <legacy-packages> <new-cohort> <workdir>"
ENGINE=$1 TARGET=$2
LEGACY=$(cd "$3" && pwd)
COHORT=$(cd "$4" && pwd)
WORKDIR=$(prepare_workdir "$5")
case "$LEGACY:$COHORT" in "$WORKDIR/"*:"$WORKDIR/"*) ;; *) die "migration inputs must be inside workdir" ;; esac
TAG="migration-$TARGET"
python3 "$REPO_ROOT/tools/matrix.py" env --engine "$ENGINE" --target "$TARGET" > "$WORKDIR/tmp/$TAG.env"
. "$WORKDIR/tmp/$TAG.env"
assert_target_platform "$TARGET_PLATFORM"
python3 "$REPO_ROOT/tools/upstream_varnish.py" env --engine "$ENGINE" --target "$TARGET" --metadata "$COHORT/upstream.json" >> "$WORKDIR/tmp/$TAG.env"
printf "TAG='%s'\nPKGFMT='%s'\nLEGACY='/work/%s'\nCOHORT='/work/%s'\n" "$TAG" "$TARGET_FORMAT" "${LEGACY#"$WORKDIR"/}" "${COHORT#"$WORKDIR"/}" >> "$WORKDIR/tmp/$TAG.env"
python3 - "$LEGACY" <<'PY'
import hashlib
from pathlib import Path
import sys
root = Path(sys.argv[1])
sums = dict(line.split('  ', 1)[::-1] for line in (root / 'SHA256SUMS').read_text().splitlines())
for path in root.iterdir():
    if path.suffix in ('.deb', '.rpm'):
        if hashlib.sha256(path.read_bytes()).hexdigest() != sums.get(path.name):
            raise SystemExit(f'legacy release checksum mismatch: {path.name}')
PY
write_inner_prologue "$WORKDIR/tmp/$TAG.sh" "$TAG"
cat >> "$WORKDIR/tmp/$TAG.sh" <<'INNER'
. /repo/scripts/upstream-varnish.sh
repository
step legacy-cohort
case "$PKGFMT" in
deb)
  apt_install_retry "$LEGACY"/*.deb python3
  BEFORE=$(dpkg-query -W -f='${Version}' varnish)
  dpkg --compare-versions "$UPSTREAM_VERSION" le "$BEFORE"
  NEW=$(select_native_package deb varnish-vmod-cachetag "$COHORT"/*.deb)
  if apt-get -y --no-remove install "$NEW"; then die "unplanned migration unexpectedly succeeded with old pinned cfg installed"; fi
  test "$(dpkg-query -W -f='${Version}' varnish)" = "$BEFORE"
  step explicit-migration
  apt_install_retry --reinstall --allow-downgrades "varnish=$UPSTREAM_VERSION" "$NEW" varnish-vmod-cfg- vmod-cfg
  test "$(dpkg-query -W -f='${Version}' varnish)" = "$UPSTREAM_VERSION"
  if dpkg-query -W -f='${Status}' varnish-vmod-cfg 2>/dev/null | grep -q 'install ok installed'; then die "old cfg still installed"; fi
  dpkg-query -W -f='${Provides}' varnish | tr ',' '\n' | sed 's/^[[:space:]]*//' | grep -Fx "$STRICT_ABI"
  apt-get check
  test -z "$(dpkg --audit)"
  dpkg-query -W > "/work/logs/$TAG-packages.txt"
  ;;
rpm)
  dnf_install_retry "$LEGACY"/*.rpm python3
  BEFORE=$(rpm -q --qf '%{VERSION}-%{RELEASE}' varnish)
  test "$(rpm --eval "%[v\"$UPSTREAM_VERSION\" <= v\"$BEFORE\" ? 1 : 0]")" = 1
  NEW=$(select_native_package rpm varnish-vmod-cachetag "$COHORT"/*.rpm)
  if dnf -y --best install "$NEW"; then
    test "$BEFORE" = "$UPSTREAM_VERSION"
    rpm -q --provides varnish | grep -Fx "$STRICT_ABI"
    printf 'OBSERVED: DNF reinstalled the official engine at the same NEVRA to satisfy its ABI capability.\n'
    load_upstream_modules cachetag
    python3 /repo/tools/upstream_overlay_runtime.py
  fi
  test "$(rpm -q --qf '%{VERSION}-%{RELEASE}' varnish)" = "$BEFORE"
  step explicit-migration
  if [ "$BEFORE" = "$UPSTREAM_VERSION" ]; then
    # DNF shell must load local RPMs before queuing any other transaction jobs.
    printf 'install %s vmod-cfg\nremove varnish-vmod-cfg\nreinstall varnish-%s\nrun\nexit\n' "$NEW" "$UPSTREAM_VERSION" | dnf -y shell
  else
    dnf -y --allowerasing install "varnish-$UPSTREAM_VERSION" "$NEW" vmod-cfg
  fi
  test "$(rpm -q --qf '%{VERSION}-%{RELEASE}' varnish)" = "$UPSTREAM_VERSION"
  if rpm -q varnish-vmod-cfg; then die "old cfg still installed"; fi
  rpm -q --provides varnish | grep -Fx "$STRICT_ABI"
  dnf check
  rpm -qa > "/work/logs/$TAG-packages.txt"
  ;;
esac
step migrated-runtime
load_upstream_modules cachetag cfg
python3 /repo/tools/upstream_overlay_runtime.py
printf 'PASS: migrated real engine %s -> %s; upgraded cachetag and replaced third-party cfg with official vmod-cfg\n' "$BEFORE" "$UPSTREAM_VERSION"
INNER
run_in_container "$TARGET_IMAGE" "$TARGET_PLATFORM" "$WORKDIR" "$TAG.sh" "$WORKDIR/logs/$TAG.log"
