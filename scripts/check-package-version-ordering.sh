#!/usr/bin/env bash
# scripts/check-package-version-ordering.sh
#
# Prove the published VMOD version scheme uses the native package-manager
# comparators. This is deliberately container-only: host-safe selftests cover
# rendering, while Debian and RPM retain authority over their ordering rules.
set -euo pipefail
. "$(dirname "$0")/lib.sh"

# Synthetic comparator fixtures, deliberately unrelated to catalog pins.
ensure_container_image debian:13
docker run --rm debian:13 bash -ec '
  dpkg --compare-versions "6.5-1~example42.3.7.1" lt "6.5-1~example42.3.7.2"
  dpkg --compare-versions "6.5-1~example42.3.7.2" lt "6.5-1~example42.3.8.1"
  dpkg --compare-versions "42.3.7+vmod6.5-1" lt "42.3.7+vmod6.5-2"
  dpkg --compare-versions "42.3.7+vmod6.5-2" lt "42.3.7+vmod6.6-1"
  dpkg --compare-versions "42.3.7+vmod6.6-1" lt "42.3.8+vmod6.6-1"
  dpkg --compare-versions "6.5-1~varnish42.3.7.3" lt "42.3.7+vmod6.5-1"
'

ensure_container_image almalinux:10
docker run --rm almalinux:10 bash -ec '
  test "$(rpm --eval '\''%[v"6.5-1.example42.3.7.1.el10" < v"6.5-1.example42.3.7.2.el10" ? 1 : 0]'\'')" = 1
  test "$(rpm --eval '\''%[v"6.5-1.example42.3.7.2.el10" < v"6.5-1.example42.3.8.1.el10" ? 1 : 0]'\'')" = 1
  test "$(rpm --eval '\''%[v"42.3.7-1.vmod6.5.1.el10" < v"42.3.7-1.vmod6.5.2.el10" ? 1 : 0]'\'')" = 1
  test "$(rpm --eval '\''%[v"42.3.7-1.vmod6.5.2.el10" < v"42.3.7-1.vmod6.6.1.el10" ? 1 : 0]'\'')" = 1
  test "$(rpm --eval '\''%[v"42.3.7-1.vmod6.6.1.el10" < v"42.3.8-1.vmod6.6.1.el10" ? 1 : 0]'\'')" = 1
  test "$(rpm --eval '\''%[v"6.5-1.varnish42.3.7.3.el10" < v"42.3.7-1.vmod6.5.1.el10" ? 1 : 0]'\'')" = 1
'
