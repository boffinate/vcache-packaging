#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[ $# -eq 3 ] || die "usage: fetch-upstream-varnish.sh <engine> <target> <workdir>"
ENGINE=$1 TARGET=$2
WORKDIR=$(prepare_workdir "$3")
TAG="upstream-$ENGINE-$TARGET"
python3 "$REPO_ROOT/tools/matrix.py" env --engine "$ENGINE" --target "$TARGET" > "$WORKDIR/tmp/$TAG.env"
. "$WORKDIR/tmp/$TAG.env"
[ "$ENGINE_PACKAGE_PROVIDER" = upstream ] || die "catalog must select the official provider"
assert_target_platform "$TARGET_PLATFORM"
printf "TAG='%s'\nPKGFMT='%s'\n" "$TAG" "$TARGET_FORMAT" >> "$WORKDIR/tmp/$TAG.env"
write_inner_prologue "$WORKDIR/tmp/$TAG.sh" "$TAG"
cat >> "$WORKDIR/tmp/$TAG.sh" <<'INNER'
. /repo/scripts/upstream-varnish.sh
repository
step official-sdk
case "$PKGFMT" in
deb)
  UPSTREAM_VERSION=$(apt-cache madison varnish | awk -v prefix="$ENGINE_VERSION-" '$3 ~ ("^" prefix) && /packages.varnish-software.com/ {print $3; exit}')
  apt_install_retry python3 pkg-config
  ;;
rpm)
  UPSTREAM_VERSION=$(dnf repoquery --repoid=varnish --qf '%{version}-%{release}' varnish | sort -Vu | awk -v prefix="$ENGINE_VERSION-" 'index($0,prefix)==1' | tail -1)
  dnf_install_retry python3 pkgconf-pkg-config
  ;;
esac
[ -n "$UPSTREAM_VERSION" ] || die "official repository offers no varnish $ENGINE_VERSION"
install_upstream_sdk
OUT="/work/artifacts/engine-$ENGINE_ID-$TARGET_ID"
mkdir -p "$OUT"
python3 /repo/tools/upstream_varnish.py capture --format "$PKGFMT" --engine "$ENGINE_ID" --target "$TARGET_ID" --metadata "$OUT/upstream.json"
INNER
run_in_container "$TARGET_IMAGE" "$TARGET_PLATFORM" "$WORKDIR" "$TAG.sh" "$WORKDIR/logs/$TAG.log"
emit_result "$WORKDIR" "$ENGINE_ID" "$ENGINE_ID" "$TARGET" engine "$ENGINE_VERSION" "" pass 'official runtime/SDK acquired; no engine packages produced'
