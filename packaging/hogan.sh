#!/usr/bin/env bash
# Hogan's VMOD resolves its storage API from the daemon's -E library.
# Its private headers and both libraries must belong to the same engine.
set -euo pipefail
action=${1:?}
api=${2:?}
case "$action" in
prepare)
    # The source tree has the matching private headers. Configure it as
    # the selected engine, then check its ABI against the installed SDK.
    prefix=$(pkg-config --variable=prefix "$api")
    flags=(--prefix="$prefix")
    if [ "$prefix" = /usr ]; then
        flags+=(--sysconfdir=/etc --localstatedir=/var
            --libdir="$(pkg-config --variable=libdir "$api")" --with-unwind)
    fi
    (
        cd "${VINYLSRC:?}"
        [ -x configure ] || sh ./autogen.sh
        ./configure "${flags[@]}"
        make -j"$(nproc)"
        cmp include/vmod_abi.h "$(pkg-config --variable=pkgincludedir "$api")/vmod_abi.h"
    )
    ;;
build)
    make -j1 VCACHESRC="${VINYLSRC:?}" ROCKSDB="${HOGAN_ROCKSDB:?}" HOGAN_DEBUG=0 \
        VCACHEAPI_CFLAGS="$(pkg-config --cflags "$api")" \
        VMODTOOL="$(pkg-config --variable=vmodtool "$api")" \
        VSCTOOL="$(pkg-config --variable=vsctool "$api")"
    ;;
install)
    dest=${3:?}
    package=${4:?}
    dir=$(pkg-config --variable=vmoddir "$api")
    [ -n "$dir" ]
    install -d "$dest$dir" "$dest/usr/share/doc/$package"
    install -m 755 libhogan.so libvmod_hogan.so "$dest$dir/"
    install -m 644 LICENSE "${HOGAN_ROCKSDB:?}"/licenses/{COPYING,LICENSE.Apache,LICENSE.leveldb} \
        "$dest/usr/share/doc/$package/"
    ;;
*) exit 2 ;;
esac
