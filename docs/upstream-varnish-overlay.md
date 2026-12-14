# Official Varnish SDK overlay experiment

This experiment builds the catalog-pinned cachetag source against official binary SDK packages. It never builds or distributes an engine, publishes packages, edits the catalog, or changes release eligibility, production recipes, the compatibility matrix or trunk testing. The production adoption is documented separately in [the adoption notes](official-varnish-adoption.md). Experimental artifacts use `varnish-overlay-vmod-cachetag`.

## Reproduce

Run on a native host for the selected catalog target, with Docker available. No host dependencies are installed.

```sh
engine=$(python3 tools/matrix.py select-engine --family varnish --kind release)
scripts/probe-upstream-varnish-overlay.sh "$engine" debian-13-arm64 work/overlay-debian
scripts/probe-upstream-varnish-overlay.sh "$engine" ubuntu-26.04-arm64 work/overlay-ubuntu
scripts/probe-upstream-varnish-overlay.sh "$engine" el10-aarch64 work/overlay-el10
scripts/probe-upstream-varnish-revisions.sh "$engine" debian-13-arm64 work/overlay-revisions
scripts/probe-upstream-varnish-revisions.sh "$engine" el10-aarch64 work/overlay-rpm-revisions
python3 tools/matrix.py validate
python3 tools/matrix.py selftest
```

Use the corresponding amd64/x86_64 target on native x86 runners. EL10 x86_64 requires x86-64-v3 and cannot run under the local Apple Silicon emulation. The manually dispatched overlay workflow selects all six targets and their native runners from `engines.yml`. It uploads packages and logs even on failure. Missing official releases, SDKs or ABI capabilities fail the job.

The first probe runs separate disposable build, runtime and solver containers. The build selects the highest available official packaging revision matching the catalog engine source version. An optional `OVERLAY_UPSTREAM_VERSION` selects a historical official cohort for the revision probe; it never changes the cachetag source selection. Signed APT repository metadata and the upstream signing key remain enabled. RPM follows the [official repository configuration](https://www.varnish.org/docs/install-guide/install-rhel-compatible/): `repo_gpgcheck=1`, TLS verification and unsigned individual RPMs (`gpgcheck=0`). Only synthetic local solver repositories bypass signatures. No temporary Docker image is built; containers use `--rm`, and no unrelated images or volumes are removed.

The package contract tool checks the default package identity, architecture, exact engine dependency and module payload. Experimental tooling additionally asserts the ABI dependency. Debian uses `dpkg-shlibdeps`; RPM retains automatic shared-library requirements. Only the public module is packaged, with libtool symlinks materialized. Build logs include native package inventories, discovered metadata and upstream `make check` output. Future retries preserve first-attempt `.log` and `.trs` files in `first-check-logs.tar.gz`. Clean runtime containers install the overlay through APT/DNF and resolve the official runtime without installing `varnish-dev`/`varnish-devel`, Autotools or VMOD build sources. Python is only the HTTP test driver. Varnish's own runtime compiler dependencies remain necessary for compiling VCL.

## Dependency strategies

| Strategy | Debian shape | RPM shape |
|---|---|---|
| Exact, default | `varnish (= V-R), varnishd-abi-H` | `varnish(ISA) = V-R`, `varnishd(abi)(ISA) = H` |
| Source | `varnish (>= X.Y.Z-0), varnish (<< X.Y.(Z+1)~), varnishd-abi-H` | `varnish(ISA) >= X.Y.Z`, `varnish(ISA) < X.Y.(Z+1)`, ABI requirement |
| ABI | `varnish, varnishd-abi-H` | `varnish(ISA)`, ABI requirement |

Source bounds permit packaging revisions of the selected stable source release; they are not intended to cover prerelease or epoch transitions. ABI requirements still gate every variant. No strategy makes forced low-level `dpkg` or `rpm --nodeps` safe.

`solver-*.txt` explicitly labels synthetic metadata tests. APT uses isolated installed-status files, local indexes and `apt-get -s`; it does not install synthetic packages into the real-runtime container. DNF uses isolated RPM databases and executes native installroot transactions against empty synthetic packages. These tests cover matching installation, a new ABI without a VMOD rebuild, joint upgrade, an incompatible installed engine, an upgrade allowing removals, a packaging revision retaining ABI, same package version lacking ABI, and a patch release retaining ABI. Assertions reject successful incompatible combinations. A successful solver transaction is not evidence of binary compatibility.

## Versioning independent of the engine packaging revision

Experimental Debian versions are `<engine-source>+cachetag<cachetag-source>-<overlay-revision>`. RPM uses Version `<engine-source>` and Release `1.cachetag<cachetag-source>.<overlay-revision>`. Neither includes the engine packaging revision. All current catalog inputs are numeric stable releases; extending this scheme to prereleases requires separate ordering checks.

Native `dpkg --compare-versions` and RPM expression comparisons exercise these four successive cases: packaging correction at unchanged sources; cachetag release at unchanged engine; engine patch release at unchanged cachetag; and no version change for an ABI-preserving engine packaging revision. The source-version and ABI strategies can retain the identical artifact in the last case. Exact dependencies require repackaging with a higher overlay revision, but compilation is unnecessary when compatibility is independently established. If both source versions stay unchanged but a new ABI requires a rebuild, increment the overlay revision. This deliberately avoids the upstream lockstep VMOD version convention. Each engine source series needs an intentional update policy; versions alone cannot select among parallel engine streams.

## What the strict marker guarantees

The [9.1.1 generator](https://github.com/varnish/varnish/blob/varnish-9.1.1/include/generate.py) writes `VCS_Version` from Git HEAD and constructs `VMOD_ABI_Version` from `PACKAGE_STRING` and that revision. It does not hash daemon bytes, compiler flags, struct layouts, dependencies, downstream patches or installed headers. Release archives can retain generated identity files while distributors apply patches or change flags. Two builds can therefore advertise the same marker while differing in a way that affects binary compatibility. The marker is a compatibility assertion by the producer, not a binary fingerprint. Consumers should normally rely on that assertion: an incompatible official build retaining the same published ABI capability would be a producer packaging bug. A patch committed to a new Git revision and regenerated normally changes the identity; applying an uncommitted patch need not do so.

The [VMOD interface documentation](https://www.varnish.org/docs/reference/vmod/) says strict modules must build against the exact Varnish version when using interfaces beyond VRT. VCC checks the embedded marker; equality cannot detect a distributor preserving the marker through an incompatible build change. Guillaume Quintard has clarified the intended split: a new Varnish source release changes the source commit and ABI value, so strict VMODs must be recompiled; a packaging revision retains the source commit and ABI value and does not technically require a VMOD rebuild. The shared revision also tracks changes to how Varnish or any bundled VMOD is built, or to a bundled VMOD version. See the upstream clarification below. The exact package version adds a narrower allowlist, but even exact version plus ABI cannot distinguish two providers publishing identical versions and capabilities. Repository ownership and provenance remain essential.

## Operational conclusions

1. Official SDK overlays are technically viable when the runtime metadata and SDK describe the same build. This is conditional on trusting the official provider's ABI assertion; it does not prove every future package revision safe.
2. Target availability and actual execution results are recorded below. All six targets passed native GitHub Actions execution, including x86 targets that cannot be validated locally.
3. Upgrade policy must account for VMOD retention and removals separately. A solver refusing an incompatible transaction preserves compatibility but can delay a security update. Administrators must inspect proposed removals and cannot assume a full upgrade preserves their VCL imports.
4. The ABI capability blocks substitution by an identically versioned engine that lacks it, including our current engine packages. Exact version alone cannot provide that protection. A counterfeit or mistakenly retained capability defeats this extra protection.
5. An ABI-preserving packaging revision can avoid compilation when the unchanged binary passes runtime tests and the official ABI capability remains unchanged. This experiment tests a real pair; it does not infer compatibility from the revision number alone.
6. Upstream notifications should immediately refresh metadata and start validation, including revision-only changes. Rebuild cachetag when the strict ABI, cachetag source or its own build recipe changes; otherwise validate and reuse the existing binary. Publish rebuilt VMODs only after runtime tests. Alert users when an engine security release is waiting on a rebuild, offer an explicit VMOD removal path where appropriate, and never silently force an incompatible engine/VMOD pair. Retaining an older engine indefinitely is not an acceptable security response.
7. Maintain explicit module ownership: use upstream packages for modules they already distribute, and package only agreed additions. Cachetag is the candidate here; this experiment does not attempt to coinstall competing owners of a module pathname. Check upstream ownership again before any promotion.
8. Migration requires an explicit administrator transaction: configure the official signed repository, remove or replace current third-party VMOD packages, select the official engine revision, and install matching overlay packages. Our revision 3 sorts above upstream revision 1 at the same source version, so APT needs an explicit version and downgrade authorization; DNF needs an explicit downgrade or distro-sync transaction. Review systemd units, defaults, configuration files and VMOD paths before restarting. Identical package names and versions never identify binary provenance. Real revision 3 to official revision 1 migrations passed on Debian 13 arm64 and EL10 aarch64, including cachetag and cfg replacement; see [the migration evidence](official-varnish-adoption.md#existing-installations).
9. Compatibility and trunk builds can continue to build their own isolated engines and prefixes. Their source-level compatibility evidence is independent of the provider of published binary packages. Keep both signals visible.
10. The smallest adoption change would replace only the published Varnish engine artifact producer with an official SDK/runtime acquisition step, render overlay dependencies from native metadata and version VMOD packages independently. Leave Vinyl, compatibility and trunk paths intact. The separate adoption implementation defines provider ownership, explicit migration and security-response policy; the experimental workflow never publishes packages.

A future upstream notification can call a dispatch-only workflow using the existing GitHub Actions API, with repository access managed outside this experiment. Treat notifications as hints: select the engine and source from our catalog, refresh authenticated metadata, and discover the newest revision again. A revision-only notification must not be deduplicated by source version. Include repository suite, architecture and complete package version in diagnostics. A later `repository_dispatch` integration could accept those hints without letting payloads choose source code or arbitrary commands. No credentials, dispatch listener or publication automation are introduced here.

## Recorded results

Logs and installable artifacts remain in the commands' work directories and are workflow artifacts in CI.

Local native ARM runs on 2026-12-14 selected cachetag v1.0.4, commit `120441fc70c980ca85d9c6f2dca74b39ac07b668`. Every current ARM target built all three dependency variants, passed the existing default-package contract, passed 95/95 upstream production-surface tests and passed clean-runtime HTTP tests for every dependency variant. The runtime check proves a cached hit avoids the backend, a tag purge causes a refetch, the next request hits the replacement object, and `varnishadm status` reports a running child. It stops the daemon cleanly afterwards.

| Target | Official runtime/SDK version | Native strict ABI | Result |
|---|---|---|---|
| Debian 13 arm64 | `9.1.1-1~trixie` | `varnishd-abi-590f84a4f475d2364d27c1645b9176327125d918` | Build, contract, 95 tests, 3 runtime variants, 24 solver cases and version ordering passed |
| Ubuntu 26.04 arm64 | `9.1.1-1~resolute` | Same Debian capability | Same checks passed |
| EL10 aarch64 | `9.1.1-1.el10` | `varnishd(abi)(aarch-64) = 590f84a4f475d2364d27c1645b9176327125d918` | Same checks passed, using DNF installroot transactions |
| Debian 13 amd64 | `9.1.1-1~trixie` | Same Debian capability | All checks passed on native CI |
| Ubuntu 26.04 amd64 | `9.1.1-1~resolute` | Same Debian capability | All checks passed on native CI |
| EL10 x86_64 | `9.1.1-1.el10` | `varnishd(abi)(x86-64) = 590f84a4f475d2364d27c1645b9176327125d918` | All checks passed on native CI |

The SDK reports `/usr/lib/varnish/vmods` on APT targets and `/usr/lib64/varnish/vmods` on EL10. These paths and all capability/version values above are observations, not script constants. Clean-runtime inventories show no engine development package or Autotools. Official APT runtime dependencies include GCC and libc development headers for VCL compilation; the literal requirement of no development headers whatsoever cannot be met with this official runtime. The experiment excludes the Varnish SDK and VMOD build environment and retains the runtime's required dependencies.

Both APT implementations passed 24 synthetic cases (eight per strategy). DNF passed the equivalent 24 cases using actual empty-package transactions. The differences below reflect their native defaults, not equivalent solver implementations.

| Scenario | Exact + ABI | Source + ABI | Runtime + ABI |
|---|---|---|---|
| Matching install | Succeeds | Succeeds | Succeeds |
| New source/ABI, no VMOD rebuild | APT keeps engine back; DNF refuses | Same | Same |
| Matching VMOD rebuild available | Both upgrade | Both upgrade | Both upgrade |
| Incompatible engine already installed | VMOD install refused | Refused | Refused |
| Full upgrade with removals | APT removes VMOD; DNF `--allowerasing --best` removes VMOD | Same | Same |
| Packaging revision, same ABI | APT keeps engine back; DNF refuses | Engine upgrades, VMOD retained | Engine upgrades, VMOD retained |
| Same engine version, missing required capability | VMOD install refused | Refused | Refused |
| New patch source version, same ABI (synthetic only) | APT keeps engine back; DNF refuses | Same | Engine upgrades, VMOD retained |

The real Debian revision probe discovered `9.1.0-1~trixie` and `9.1.0-2~trixie`. Both advertise `varnishd-abi-ffd36e9db9a1ec2bf6637deda180a87d40a13d0f`. Cachetag 1.0.4 built against the earlier SDK passed 95/95 upstream tests. Clean-runtime tagging/invalidation passed on the earlier engine for all three dependency strategies. The exact dependency refused an explicit later-engine install with removals disabled. Source and ABI variants allowed the real upgrade and passed the same functional test afterwards, with unchanged module SHA256 `746b56d9f124044eba737b6cf54f2b73ac3f28e320ce081283d3db7dd8c62105` in the first successful run. Selecting the older cohort requires an explicit engine version in the initial APT transaction; APT otherwise prefers the newest engine and does not automatically backtrack to this historical cohort.

The real EL10 aarch64 revision probe subsequently discovered `9.1.0-1.el10` and `9.1.0-2.el10` in the signed official repository. Installing both real runtimes confirmed that each provides `varnishd(abi)(aarch-64) = ffd36e9db9a1ec2bf6637deda180a87d40a13d0f`. Cachetag was compiled once against the earlier official `varnish-devel` package; its package passed the existing contract check and all 95 upstream tests passed without retry. Fresh containers contained the official runtime and no `varnish-devel`. All three dependency strategies passed tagging, hits, invalidation and refetching before the attempted upgrade. Exact version plus ABI refused the explicit DNF upgrade and retained the working earlier runtime. Source plus ABI and runtime presence plus ABI both upgraded the real engine to `9.1.0-2.el10`, retained the installed VMOD package and passed the same functional test afterwards. Every variant retained module SHA256 `fd1e08e5b6f05ae5b2f2f1e2b4c77cedf8a0c97644e4fc2fc6951952562f738d`. `dnf check` passed after every scenario, and the daemon child remained healthy. This is real RPM binary reuse evidence, separate from the synthetic solver cases. Full logs, native Provides, runtime package inventories and a concise `revision-summary.txt` are under `work/overlay-rpm-revisions/logs/`. The experimental workflow now runs the revision probe on all six native targets and includes its results in the job summary. The subsequent native CI run also passed the real revision test on x86_64.

Validation also passed catalog validation, schema freshness, all 104 existing tooling self-tests, shell syntax checks and whitespace checks. Initial harness failures included an invalid VCL return action, historical APT candidate selection, a synthetic RPM fixture selecting the VMOD by an ambiguous filename prefix, and an assertion that incorrectly expected DNF to keep back rather than refuse an exact-pinned revision upgrade. Those were corrected and the affected checks rerun. No engine source build, host dependency installation, production publication or upstream dispatch occurred.

A clean repeat of the real revision probe initially passed 94/95 tests: `cachetag_pm00027_interned.vtc` failed. The existing single-retry policy then passed 95/95. The first successful revision run passed 95/95 without a retry. This intermittent upstream test remains unexplained; a passing retry does not resolve it.

The restored workflow passed all six targets in [run 49361024248](https://github.com/boffinate/vcache-packaging/actions/runs/49361024248). Every target passed the build, upstream tests, three clean-runtime variants, 24 synthetic solver cases, native version comparisons and the real official `9.1.0-1` to `9.1.0-2` revision test. The unchanged binary worked after the real revision upgrade for both permissive dependency strategies on every target; the exact dependency refused it. The complete production recipe rehearsal subsequently passed all six targets in [run 49365872494](https://github.com/boffinate/vcache-packaging/actions/runs/49365872494). Native SDK/runtime availability and x86 execution are resolved. The intermittent upstream test remains unexplained, arbitrary installed VMOD combinations still need migration review, and security-response latency remains an operational obligation.

## Recommendation

Adopt the official provider through the separate production implementation. Runtime presence plus strict ABI is the least restrictive demonstrated dependency model: it passed the real unchanged-binary revision test, and a source-version bound adds little when the strict marker already contains release identity. Do not require VMOD compilation merely because an engine package revision changed. Keep independent VMOD versions and compare module bytes when testing reuse.

Retain exact version plus ABI as the experiment's default control, as requested. For a future adoption using the official provider, recommend runtime presence plus strict ABI. The published capability is the compatibility contract; a source-version bound largely repeats information already in the strict marker, and an exact package-revision bound forces unnecessary repackaging for compatible changes. Package consumers routinely rely on producers maintaining truthful compatibility metadata. The fact that a marker is not a binary hash does not make it unusable as that contract. The experiment retains its isolated recipes and namespace. The adoption implementation preserves Vinyl packaging, compatibility and trunk builds, and records the migration and security-response policy separately.

## Upstream clarification

Guillaume Quintard explained that `X.Y.Z-A` separates the Varnish source release (`X.Y.Z`) from the packaging revision (`A`). A source release uses a new source commit and ABI value, requiring every strict VMOD to be recompiled. A packaging revision retains the source commit and ABI value, so existing VMOD binaries do not technically need to change.

Upstream nevertheless builds a complete new package batch when `A` changes because that revision can cover a Varnish build change, a bundled VMOD build change, or a new bundled VMOD version. Its [9.1.0-2 release](https://github.com/varnish/pkg-varnish-cache/releases/tag/v9.1.0-2) records the selected Varnish and VMOD versions. The revision identifies their whole package batch; it does not independently identify an engine ABI change.

For this overlay, keep three decisions independent:

| Change | Overlay action |
|---|---|
| New official engine ABI | Rebuild cachetag against the matching official SDK, test and publish a higher independent VMOD package version |
| Engine packaging revision, unchanged ABI | Review the packaging change and run runtime validation; retain the existing VMOD artifact when compatible |
| New cachetag source release or cachetag build/packaging correction | Build or repackage cachetag as needed and increment its own version/revision, without requiring a Varnish release |

This supports runtime presence plus strict ABI as the recommended future dependency model. We can reuse compatible VMOD binaries without copying upstream's shared revision or rebuilding because another upstream VMOD changed. The real Debian and RPM revision tests provide direct evidence for this separation. The source-derived marker still does not measure compiler settings itself; keeping the published ABI capability accurate remains the official provider's responsibility. The exact dependency remains the experiment's default control; production adoption uses runtime presence plus strict ABI.
