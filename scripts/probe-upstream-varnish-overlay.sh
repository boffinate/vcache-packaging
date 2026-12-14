#!/usr/bin/env bash
set -euo pipefail
. "$(dirname "$0")/lib.sh"
[ $# -eq 3 ] || die "usage: probe-upstream-varnish-overlay.sh <engine-id> <target> <workdir>"
ENGINE_ID=$1 TARGET=$2
WORKDIR=$(prepare_workdir "$3")
TAG="upstream-overlay-$ENGINE_ID-$TARGET"
ENVFILE="$WORKDIR/tmp/$TAG.env"
python3 "$REPO_ROOT/tools/matrix.py" env --engine "$ENGINE_ID" --vmod cachetag --target "$TARGET" > "$ENVFILE"
. "$ENVFILE"
[ "$ENGINE_FAMILY:$ENGINE_KIND" = varnish:release ] || die "select a release Varnish engine"
assert_target_platform "$TARGET_PLATFORM"
# Optional historical cohort selection exercises real packaging revisions without changing source pins.
case "${OVERLAY_UPSTREAM_VERSION:-}" in *[!a-zA-Z0-9.~+:_-]*) die "invalid upstream version" ;; esac
printf "TAG='%s'\nPKGFMT='%s'\nOVERLAY_UPSTREAM_VERSION='%s'\n" "$TAG" "$TARGET_FORMAT" "${OVERLAY_UPSTREAM_VERSION:-}" >> "$ENVFILE"
for phase in build runtime solver; do
  INNER="$WORKDIR/tmp/$TAG-$phase.sh"
  write_inner_prologue "$INNER" "$TAG"
  printf '. /repo/scripts/upstream-overlay-common.sh\n%s_overlay\n' "$phase" >> "$INNER"
  run_in_container "$TARGET_IMAGE" "$TARGET_PLATFORM" "$WORKDIR" "$TAG-$phase.sh" "$WORKDIR/logs/$TAG-$phase.log"
done
