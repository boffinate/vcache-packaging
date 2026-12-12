# 9.1.1 engine and VMOD update

Checked upstream on 2026-12-12. [Vinyl Cache 9.1.1](https://vinyl-cache.org/releases/rel9.1.1.html) and [Varnish Cache 9.1.1](https://github.com/varnish/varnish/releases/tag/varnish-9.1.1) replace the 9.1.0 catalog entries. Varnish also published [9.0.5](https://github.com/varnish/varnish/releases/tag/varnish-9.0.5); keeping 9.1 follows the existing series selection. Both new engine versions start at package revision 1 and retain all six package targets.

Downloaded both release archives and computed SHA-256 locally. Varnish's digest also matches the GitHub release asset metadata.

| Engine | Archive SHA-256 |
| --- | --- |
| Vinyl 9.1.1 | `697cf80e93d7bd107f43bb3e9ed2f17e0eb56e6eaa3f4ac4b4c51eefea008160` |
| Varnish 9.1.1 | `4e8fa30ba1533798a6e1eff5a9dc0ea2217e3c28b11e83f4db6b65cfbb6c463c` |

## Updated VMOD selections

`python3 tools/vmod_heads.py --green --format json` resolved all 61 pinned source entries without errors. Forty-nine entries differed from their configured upstream head; 24 distinct VMODs had a head passing all eight saved trunk compatibility cells. The saved evidence comes from [trunk workflow run 48886995890](https://github.com/boffinate/vcache-packaging/actions/runs/48886995890), state commit `39b18c5f3e0001a4211e3343a4bdada5bbdf977a`. Trunk results establish candidate compatibility, not a build against the new releases. Upstream source and tags were inspected before selecting these updates. Remote tags were also checked for every pinned VMOD.

| VMOD selection | Change and reason |
| --- | --- |
| all-healthy, blobsynth, cluster, crypto, dns, file, gcrypt, hoailona, iconv, j, objvar, pipe, re2, selector | Repin their existing branches to the audited heads. These commits adopt `VCACHE_*` macros and support both engine families natively. Each exact head passed all eight saved trunk compatibility cells. Existing branch-based package versions remain unchanged; the new engine version distinguishes the package cohort. |
| cfg on Vinyl 9.1 | Use tag `9.1-22.1`, matching Varnish's existing selection. Its ARM64 fix stops using Lua light userdata. Retain the tagged release rather than adopting development head. |
| digest on Vinyl 9.1 | Use tag `libvmod-digest-1.1.1`, matching Varnish's existing selection. This includes the VMOD link flags fix and replaces the earlier compatibility snapshot. The exact tag commit passed all eight trunk cells. |
| querystring on Vinyl 9.1 | Use the existing Varnish `fix-9.1.0` selection at `16c1c486f0624973119f38508f3ea5dc581a669d`. Its symbol check handles function-like macros; the previous Vinyl selection failed to build in saved release results. The replacement passed all eight trunk cells. |
| varnish-modules on Vinyl 9.1 | Use tag `0.29.0`, matching Varnish's existing selection. It supports both 9.1 families and includes the xkey event-subscription deadlock and vsthrottle fractional refill fixes. Retain the tagged release rather than adopting later test-only head changes. |

The rers source ref is corrected from `v0.0.14` to `v0.0.15` to match its already-pinned commit and package version; this changes no source bytes.

## Retained pins

| VMODs | Reason |
| --- | --- |
| cachetag | Keep release `v1.0.3`. Newer head adds native dual-provider configuration and documentation, with no new release tag. The existing harness already builds the pinned release for both families. |
| redis | Keep the latest 9.1 release, `9.1-24.0`. Compared with that tag, head changes CI/development dependencies, cluster tests and version bounds, with no additional VMOD runtime fix. The `redis.subnets()` to `redis.weights()` change is already in 24.0. |
| cfg development head | Keep the latest 9.1 release, `9.1-22.1`. Compared with that tag, head adjusts CI and version bounds and carries the same ARM64 fix; it does not provide a newer released runtime fix. |
| geoip2, ipblocker, uuid | Current 9.1 selections are adequate. Newer commits change formatting/build housekeeping, the auxiliary ipblocker server, or maintainer metadata; none is required for this engine update. |
| blobdigest, frozen, harden, oidc, pesi, re, reqwest, zipflow | Newer heads pass only four of eight trunk cells. Preserve the existing family/series choices rather than infer compatibility with the failing family. |
| dynamic, jq, slash, tinykvm | No complete passing trunk evidence for the replacement pins. Dynamic fails load checks; Slash fails Vinyl builds and rejects Varnish; tinykvm fails builds. Keep jq's Varnish compatibility snapshot and Slash's Vinyl 9.1 private-API snapshot. |
| fcgi, fileserver, k8s_endpoint, queryfilter, rers, xcounter | Pins already match configured upstream head. |
| brotli, dispatch, tus | Manifests have no immutable commit pin and therefore are outside the pin audit; their branch selections are unchanged. |

Slash also has a maintained `9.1` branch at `0d488c5ed89fb95e53eda7dceea64f766bdb0421`, with fixes for single-object persistence, attribute bounds overflow, and synchronous fallback when no I/O worker is available. That is a better follow-up candidate than master for a release repin. It has no saved matrix evidence because trunk tracks master; it remains unselected pending dedicated Fellow validation.

## Validation

Catalog validation and the 104 tooling selftests pass. Release expansion selects only the two 9.1.1 engines. Both engines built successfully, including their runtime and development Debian packages. Container validation uses the documented `scripts/build-engine.sh` and `scripts/build-vmod.sh` harness on native `debian-13-arm64`. The six focused compatibility cells passed: all-healthy against both engines, plus cfg, digest, querystring and varnish-modules against Vinyl. Each built and loaded its declared modules; varnish-modules also passed all 60 enabled upstream tests. The other five cells have no upstream suite declared. Full target coverage remains the release and compatibility workflows' responsibility; local checks do not establish amd64, Ubuntu or EL10 results.
