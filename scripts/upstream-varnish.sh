# Official repository bootstrap shared by release and experimental containers.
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
install_upstream_sdk() {
  case "$PKGFMT" in
  deb) apt_install_retry "varnish=$UPSTREAM_VERSION" "varnish-dev=$UPSTREAM_VERSION" ;;
  rpm) dnf_install_retry "varnish-$UPSTREAM_VERSION" "varnish-devel-$UPSTREAM_VERSION" ;;
  esac
}
load_upstream_modules() {
  local module instance pid
  local -a storage=()
  case "$PKGFMT" in
  deb) if dpkg-query -W -f='${Status}' varnish-dev 2>/dev/null | grep -q 'install ok installed'; then die "runtime probe contains the SDK"; fi ;;
  rpm) if rpm -q varnish-devel; then die "runtime probe contains the SDK"; fi ;;
  esac
  instance=$(mktemp -d)
  {
    printf 'vcl 4.1;\n'
    for module in "$@"; do
      # Hogan's VMOD resolves its storage API from the daemon extension.
      if [ "$module" = hogan ]; then
        storage=(-E "$VMOD_DIR/libhogan.so" -s "hogan=hogan,$instance/hogan.db,16M")
      fi
      printf 'import %s;\n' "$module"
    done
    printf 'backend default none;\n'
  } > /tmp/upstream-load.vcl
  varnishd -j none -F -a 127.0.0.1:0 -n "$instance" -f /tmp/upstream-load.vcl "${storage[@]}" > /tmp/upstream-load.log 2>&1 &
  pid=$!
  sleep 2
  if ! kill -0 "$pid" || ! varnishadm -n "$instance" status | grep -q running; then
    cat /tmp/upstream-load.log
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" || true
    return 1
  fi
  kill -TERM "$pid"
  wait "$pid"
}
