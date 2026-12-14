# Sourced only inside disposable experiment containers.
OUT=/work/packages/$TAG
EVIDENCE=/work/logs/$TAG
mkdir -p "$OUT" "$EVIDENCE"
repository() {
  step upstream-repository
  case "$PKGFMT" in
  deb)
    apt_update_retry
    apt_install_retry ca-certificates curl gpg
    mkdir -p /etc/apt/keyrings
    download_retry https://packages.varnish-software.com/varnish/varnish.pub.asc /tmp/varnish.asc
    gpg --batch --dearmor -o /etc/apt/keyrings/varnish.gpg /tmp/varnish.asc
    . /etc/os-release
    printf 'deb [signed-by=/etc/apt/keyrings/varnish.gpg] https://packages.varnish-software.com/varnish/%s %s main\n' "$ID" "$VERSION_CODENAME" > /etc/apt/sources.list.d/varnish.list
    apt_update_retry
    ;;
  rpm)
    dnf_install_retry epel-release dnf-plugins-core ca-certificates /usr/bin/curl
    dnf config-manager --set-enabled crb
    cat > /etc/yum.repos.d/varnish.repo <<'REPO'
[varnish]
name=Official Varnish
baseurl=https://packages.varnish-software.com/varnish/el/$releasever/$basearch
repo_gpgcheck=1
enabled=1
gpgcheck=0
gpgkey=https://packages.varnish-software.com/varnish/varnish.pub.asc
sslverify=1
REPO
    # Upstream authenticates the repository metadata; its RPMs are not individually signed.
    dnf -y makecache
    ;;
  esac
}
build_overlay() {
  repository
  step upstream-cohort
  case "$PKGFMT" in
  deb)
    apt-cache policy varnish varnish-dev > "$EVIDENCE/repository.txt"
    apt-cache madison varnish > "$EVIDENCE/versions.txt"
    UPSTREAM_VERSION=${OVERLAY_UPSTREAM_VERSION:-$(awk -v prefix="$ENGINE_VERSION-" '$3 ~ ("^" prefix) && /packages.varnish-software.com/ {print $3; exit}' "$EVIDENCE/versions.txt")}
    [ -n "$UPSTREAM_VERSION" ] || die "official varnish $ENGINE_VERSION unavailable"
    apt_install_retry "varnish=$UPSTREAM_VERSION" "varnish-dev=$UPSTREAM_VERSION" build-essential automake autoconf autoconf-archive libtool pkg-config git python3 python3-docutils
    STRICT_ABI=$(dpkg-query -W -f='${Provides}\n' varnish | tr ',' '\n' | sed -n 's/^[[:space:]]*\(varnishd-abi-[a-f0-9]*\)[[:space:]]*$/\1/p')
    dpkg-query -W > "$EVIDENCE/build-packages.txt"
    ;;
  rpm)
    dnf repoquery --repoid=varnish --qf '%{version}-%{release}' varnish | sort -Vu > "$EVIDENCE/versions.txt"
    UPSTREAM_VERSION=${OVERLAY_UPSTREAM_VERSION:-$(awk -v prefix="$ENGINE_VERSION-" 'index($0,prefix)==1' "$EVIDENCE/versions.txt" | tail -1)}
    [ -n "$UPSTREAM_VERSION" ] || die "official varnish $ENGINE_VERSION unavailable"
    dnf_install_retry "varnish-$UPSTREAM_VERSION" "varnish-devel-$UPSTREAM_VERSION" gcc make automake autoconf autoconf-archive libtool pkgconf-pkg-config git-core python3 python3-docutils rpm-build
    STRICT_ABI=$(rpm -q --provides varnish | grep -E '^varnishd\(abi\)\([^)]+\) = ')
    rpm -qa > "$EVIDENCE/build-packages.txt"
    ;;
  esac
  [ -n "$STRICT_ABI" ] && [ "$(printf '%s\n' "$STRICT_ABI" | wc -l)" -eq 1 ] || die "missing or ambiguous strict ABI"
  VMOD_DIR=$(pkg-config --variable=vmoddir varnishapi)
  case "$VMOD_DIR" in /usr/*) ;; *) die "invalid SDK vmoddir: $VMOD_DIR" ;; esac
  printf 'UPSTREAM_VERSION=%q\nSTRICT_ABI=%q\nVMOD_DIR=%q\n' "$UPSTREAM_VERSION" "$STRICT_ABI" "$VMOD_DIR" > /work/tmp/$TAG-cohort.env
  cat /work/tmp/$TAG-cohort.env > "$EVIDENCE/cohort.txt"
  checkout_vmod
  cd "$SRC"
  set_engine_macro_paths "$(pkg-config --variable=datarootdir varnishapi)"
  export ACLOCAL_PATH="$(pkg-config --variable=datarootdir varnishapi)/aclocal"
  step bootstrap
  if [ ! -x configure ]; then
    if [ -f bootstrap ]; then sh ./bootstrap || autoreconf -fi
    elif [ -f autogen.sh ]; then sh ./autogen.sh || autoreconf -fi
    else autoreconf -fi; fi
  fi
  step build
  ./configure CFLAGS='-g -O2 -Wno-error' CXXFLAGS='-g -O2 -Wno-error'
  make -j1
  step upstream-check
  if ! make -j1 check > "$EVIDENCE/make-check.log" 2>&1; then
    find . -type f \( -name '*.log' -o -name '*.trs' \) -print0 \
      | tar --null -T - -czf "$EVIDENCE/first-check-logs.tar.gz"
    make -j1 check >> "$EVIDENCE/make-check.log" 2>&1 || { tail -80 "$EVIDENCE/make-check.log"; exit 1; }
  fi
  STAGE=/work/tmp/$TAG-stage
  rm -rf "$STAGE"
  make DESTDIR="$STAGE" install
  # Package only the declared public module, materializing libtool symlinks before pruning.
  mkdir -p /tmp/overlay-payload"$VMOD_DIR"
  cp -L "$STAGE$VMOD_DIR/libvmod_cachetag.so" /tmp/overlay-payload"$VMOD_DIR/"
  step package
  mkdir -p debian
  printf 'Source: varnish-overlay-vmod-cachetag\n\nPackage: varnish-overlay-vmod-cachetag\nArchitecture: any\nDescription: Experiment\n' > debian/control
  python3 /repo/tools/upstream_overlay.py package "$PKGFMT" "$OUT" "$VMOD_VERSION" "$UPSTREAM_VERSION" "$STRICT_ABI" "$VMOD_DIR" "$TARGET_PACKAGE_ARCH"
  python3 /repo/tools/package_contract.py --format "$PKGFMT" --package "$OUT"/exact/* --name varnish-overlay-vmod-cachetag --arch "$TARGET_PACKAGE_ARCH" --engine-package varnish --vmod-dir "$VMOD_DIR" --modules cachetag
  printf 'Build and upstream tests: PASS\n' > "$EVIDENCE/summary.txt"
}
runtime_overlay() {
  repository
  . /work/tmp/$TAG-cohort.env
  step runtime-install
  case "$PKGFMT" in
  deb)
    runtime_selection=()
    if [ -n "${OVERLAY_UPSTREAM_VERSION:-}" ]; then runtime_selection+=("varnish=$UPSTREAM_VERSION"); fi
    apt_install_retry "$OUT"/exact/*.deb python3 "${runtime_selection[@]}"
    ! dpkg-query -W -f='${Status}' varnish-dev 2>/dev/null | grep -q 'install ok installed'
    dpkg-query -W -f='${Version}\n${Provides}\n' varnish
    dpkg-query -W -f='${Depends}\n' varnish-overlay-vmod-cachetag
    test "$(dpkg-query -W -f='${Version}' varnish)" = "$UPSTREAM_VERSION"
    dpkg-query -W -f='${Provides}' varnish | grep -F "$STRICT_ABI"
    apt-cache policy varnish > "$EVIDENCE/runtime-origin.txt"
    dpkg-query -W > "$EVIDENCE/runtime-packages.txt"
    ;;
  rpm)
    runtime_selection=()
    if [ -n "${OVERLAY_UPSTREAM_VERSION:-}" ]; then runtime_selection+=("varnish-$UPSTREAM_VERSION"); fi
    dnf_install_retry "$OUT"/exact/*.rpm python3 "${runtime_selection[@]}"
    ! rpm -q varnish-devel
    rpm -q --requires varnish-overlay-vmod-cachetag
    test "$(rpm -q --qf '%{VERSION}-%{RELEASE}' varnish)" = "$UPSTREAM_VERSION"
    rpm -q --provides varnish | grep -F "$STRICT_ABI"
    dnf info --installed varnish > "$EVIDENCE/runtime-origin.txt"
    rpm -qa > "$EVIDENCE/runtime-packages.txt"
    ;;
  esac
  test -f "$VMOD_DIR/libvmod_cachetag.so"
  step runtime-functional
  python3 /repo/tools/upstream_overlay_runtime.py | tee "$EVIDENCE/runtime.txt"
  for strategy in source abi; do
    case "$PKGFMT" in
    deb) apt_install_retry --reinstall "$OUT"/$strategy/*.deb ;;
    rpm) dnf -y reinstall "$OUT"/$strategy/*.rpm ;;
    esac
    python3 /repo/tools/upstream_overlay_runtime.py | tee "$EVIDENCE/runtime-$strategy.txt"
  done
  printf 'Clean runtime tagging/invalidation: PASS\n' >> "$EVIDENCE/summary.txt"
}
solver_overlay() {
  repository
  case "$PKGFMT" in
  deb) apt_install_retry python3 dpkg-dev ;;
  rpm) dnf_install_retry python3 rpm-build createrepo_c ;;
  esac
  . /work/tmp/$TAG-cohort.env
  step solver
  python3 /repo/tools/upstream_overlay.py solver "$PKGFMT" "$EVIDENCE" "$UPSTREAM_VERSION" "$STRICT_ABI" "$TARGET_PACKAGE_ARCH"
}
