# Official Varnish package adoption

Varnish release packages use Varnish Software's authenticated repository for the runtime and SDK. We publish additional VMODs and stevedores. Vinyl packages and the source-built compatibility and trunk lanes keep their existing behavior.

## Release contract

The engine catalog selects `package_provider: upstream` for a supported Varnish release. Its `package_revision` identifies our publication cohort and immutable release tag, not the upstream engine revision. An acquisition job discovers the matching official runtime/SDK revision and captures its version, strict ABI and VMOD directory in a build artifact. That metadata is never an engine package and is not published as one.

Each VMOD has an independent `package.revision`, defaulting to `1`. Debian package versions are `<engine-source>+vmod<vmod-source>-<vmod-revision>`. RPM uses Version `<engine-source>` and Release `1.vmod<vmod-source>.<vmod-revision>%{?dist}`. Bump the VMOD revision when its packaging or build recipe changes without a source release. Bump the cohort revision before publishing changed release contents from another packaging commit. An unusual new ABI at the same engine source version also requires a new VMOD revision for rebuilt packages.

Build dependencies select the exact official SDK used by the acquisition job. Runtime dependencies require `varnish` and its strict ABI capability; RPM qualifies both by native architecture. Shared-library dependency generation remains enabled. All packages in a release must require the acquired ABI. Engine packages are forbidden in an official-provider release. Every release cohort is installed and loaded in a fresh container without the Varnish SDK.

`varnish-stevedore-hogan` uses the same SDK selection, version format and strict ABI dependency as `varnish-vmod-cachetag`. Hogan also needs private storage headers. Its build compares the source tree's ABI header with the installed SDK and the runtime check loads `libhogan.so` before importing the VMOD.

`package.varnish_package` names the official package that owns a module. These entries remain in compatibility and trunk testing but are excluded from our Varnish publication cohort. Their Vinyl packages remain eligible. Upstream ownership must be reviewed when its module list changes; our packages must never compete for an officially owned module pathname.

## Rehearsal and publication

Dispatch `release.yml` with `family=varnish` and `publish=false` for the complete native build, package contract and runtime rehearsal. It uploads validated package artifacts without creating releases. Publication remains a manual dispatch on `main`, with the existing immutable-release acknowledgement and cohort gates. An upstream notification can dispatch the same rehearsal using those inputs; no new external credentials or automatic publication are introduced.

The distributor accepts VMOD-only Varnish releases, validates their architecture and common ABI, and configures the authenticated official repository alongside our VMOD repository. Legacy source-built archives retain their existing validation contract.

## Existing installations

Users must perform an explicit migration. An installed engine revision such as our `9.1.1-3` sorts above official `9.1.1-1~trixie` or `9.1.1-1.el10`; changing repository files alone will not downgrade it. Inventory all installed `varnish-vmod-*` packages and map upstream-owned modules to their official names. Include all retained VMOD upgrades and any installed development package in the migration transaction. Review configuration files and systemd differences before restarting.

The migration test uses checksummed packages from the real revision 3 GitHub releases. It verifies that an incomplete transaction is refused with old exact-pinned cfg installed, then explicitly downgrades the engine, upgrades cachetag and replaces `varnish-vmod-cfg` with official `vmod-cfg`. It checks native dependency consistency and starts the daemon with both modules before exercising cachetag tagging and invalidation. It runs only in disposable native containers:

```sh
scripts/test-varnish-migration.sh varnish-9.1.1 debian-13-arm64 work/adoption-legacy-debian work/adoption-cohort-debian work
scripts/test-varnish-migration.sh varnish-9.1.1 el10-aarch64 work/adoption-legacy-el10 work/adoption-cohort-el10 work
```

The legacy directories contain the engine, cachetag and cfg packages plus their original `SHA256SUMS`. The new cohort contains the new cachetag package and acquired `upstream.json`. The script verifies the selected legacy checksums before installation. Both Debian 13 arm64 and EL10 aarch64 migrated successfully from revision 3 to official revision 1 and passed the functional runtime test. Other installed VMOD combinations still require an administrator to review the transaction; the test does not automatically migrate a user's host.

For APT, the explicit transaction uses `--allow-downgrades`, selects the official engine version, removes the old cfg package and installs official cfg with the new cachetag package. For DNF, an explicit engine version with `--allowerasing` allows the corresponding replacement. Do not copy the test's automatic confirmation flags into an unreviewed production migration: inspect the proposed removals and ensure all required VCL imports are retained.

Revision 1 migrations also passed with checksummed real packages. Debian's `9.1.1-1` still sorts above official `9.1.1-1~trixie` and requires a downgrade. RPM has an identical `9.1.1-1.el10` identity: DNF automatically reinstalled the official engine when the new cachetag package required its ABI capability, then cachetag passed tagging and invalidation. The old cfg package remained because its exact version dependency was still satisfied. A subsequent explicit DNF shell transaction removed old cfg, installed official cfg and reinstalled the official engine at the same NEVRA; both modules loaded and the functional test passed. Local RPMs must be queued first in DNF shell, before other transaction jobs. Do not infer provider provenance or complete module migration from a successful unversioned upgrade alone.

## Updates and security releases

Every upstream package notification should refresh signed metadata and trigger runtime validation. A packaging revision retaining the ABI can reuse an existing VMOD binary; the package cache includes ABI and installation directory but excludes the upstream packaging revision and our cohort revision. After a cache miss, the build also looks for the same native package version in our immutable releases. It verifies the published source pin, packaging inputs, asset digest, native ABI requirements and module payload before reusing those bytes. This prevents cache expiry or a new cohort revision from creating different contents under an existing package identity. A reserved version with changed source, packaging, ABI or layout is rejected and requires its own new VMOD revision. Published native package identities must never acquire different contents.

A new engine ABI requires rebuilt strict VMODs. A new Varnish source release first needs a catalog pin update; notifications do not select arbitrary new source code. Maintain the compatibility and trunk lanes as independent early warning. Rebuild supported VMODs promptly, validate them against the official runtime, then publish the green cohort. If a security release arrives before matching VMODs, communicate the delay and the explicit choice between retaining the older compatible engine briefly or disabling/removing affected VMODs so the security update can proceed. Never weaken ABI dependencies to force an update through. Full upgrades that permit removals can remove a VMOD and break its VCL imports.

## Evidence

The six-target experiment passed on native GitHub runners in [run 49361024248](https://github.com/boffinate/vcache-packaging/actions/runs/49361024248), including amd64/x86_64 and ARM targets. The first run exposed a Linux host/container ownership error in summary creation; the corrected run passed all jobs. The real Debian and RPM packaging-revision tests retained unchanged cachetag binaries across official `9.1.0-1` to `9.1.0-2` upgrades. See [the experiment report](upstream-varnish-overlay.md) for ABI values and detailed solver results.

The complete production rehearsal passed on all six targets in [run 49365872494](https://github.com/boffinate/vcache-packaging/actions/runs/49365872494): official SDK acquisition, all selected additional VMOD packages, individual load checks, fresh-container cohort installation and release payload validation. No Varnish engine was built or published. Production recipe and migration results use independently versioned `varnish-vmod-cachetag`, rather than the experimental package namespace.

Production adoption went live on 2026-12-14. [Release run 49370694889](https://github.com/boffinate/vcache-packaging/actions/runs/49370694889) passed all six builds and cohort checks, then published 124 VMOD packages in six immutable releases. None contains an engine or SDK package. Signed fixed-repository canaries passed for [Debian amd64](https://github.com/boffinate/vcache-repository/actions/runs/49375246312) and [EL10 x86_64](https://github.com/boffinate/vcache-repository/actions/runs/49376415408) before the current repositories changed.

Every target then passed installation from both its signed fixed repository and its signed current repository in separate fresh native containers:

| Target | Publication and public-client checks |
|---|---|
| Debian 13 amd64 | [Passed](https://github.com/boffinate/vcache-repository/actions/runs/49377362405) |
| Debian 13 arm64 | [Passed](https://github.com/boffinate/vcache-repository/actions/runs/49378492000) |
| Ubuntu 26.04 amd64 | [Passed](https://github.com/boffinate/vcache-repository/actions/runs/49380156604) |
| Ubuntu 26.04 arm64 | [Passed](https://github.com/boffinate/vcache-repository/actions/runs/49381548658) |
| EL10 x86_64 | [Passed](https://github.com/boffinate/vcache-repository/actions/runs/49383313768) |
| EL10 aarch64 | [Passed](https://github.com/boffinate/vcache-repository/actions/runs/49385493537) |

Live configuration checks confirmed `9.1.1-r4` and the official engine repository on all six Varnish targets. All six Vinyl repositories remain at `9.1.1-r3` with their existing provider and signature checks. A cache-miss reuse test also retrieved the published Debian arm64 and EL10 aarch64 cachetag artifacts unchanged, verifying their pinned source, asset digest, native ABI dependencies and module payload. Signed publisher round-trip tests passed, including a native regression test that keeps the official engine repository out of republished legacy Varnish archives.

No target remains awaiting CI. The unexplained intermittent upstream cachetag test, administrator review of other installed VMOD combinations and service configuration differences, and security-response timing remain the practical limits described above and in the experiment report. Upstream notification integration remains proposed; no external credentials or automatic publication were enabled.
