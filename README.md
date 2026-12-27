# vcache-packaging v2

Basic, best-effort APT/RPM packages of pinned Vinyl Cache engines and selected VMODs, including additional VMODs built against Varnish Software's official Varnish SDK, for users who do not want to compile. They are convenience artifacts, not distro-quality replacements. The compatibility matrix shows which VMODs build and load against Vinyl Cache and Varnish Cache versions, including trunk, as early warning.

- What this project is and is not: [SCOPE.md](SCOPE.md)
- How it works, schemas and contracts: [DESIGN.md](DESIGN.md)
- Changes for package users: [package release notes](https://github.com/boffinate/vcache-repository/blob/main/CHANGELOG.md)

## Quick start

```sh
python3 tools/matrix.py validate      # catalog well-formed?
python3 tools/matrix.py selftest      # all tooling tests (stdlib only, host-safe)
python3 tools/vmod_heads.py           # compare every pinned VMOD source with upstream head
python3 tools/vmod_heads.py --green   # show changed pins proven green on every trunk matrix cell
python3 tools/matrix.py expand --lane release --mode compat --format json
git config core.hooksPath .githooks   # once per clone: run the above before each commit
```

## Editing the catalog

`engines.yml` and `vmods/*.yml` each carry a `# yaml-language-server: $schema=...` line pointing at a generated JSON Schema in `schemas/`. Any editor running [yaml-language-server](https://github.com/redhat-developer/yaml-language-server) — Zed, VS Code and Cursor (the *YAML* extension by Red Hat), Neovim's `yamlls`, JetBrains, Helix — then gives you key autocompletion, hover docs, and red underlines for unknown keys, missing required keys, bad enum values, and unquoted values that should be strings, as you type. No per-editor configuration is needed beyond installing the YAML support.

Those schemas are convenience, not truth. `matrix.py validate` is the authority: it enforces the strict YAML subset and the cross-file rules JSON Schema cannot express (see DESIGN.md decision 11). They are generated — never hand-edit `schemas/*.json`; change `tools/jsonschema_gen.py` or the `KEYS` table in `tools/matrix.py` and re-run `python3 tools/matrix.py schema`.

Container builds (never on the host):

```sh
scripts/build-engine.sh vinyl-9.1.1 debian-13-amd64 work/
scripts/build-vmod.sh cachetag vinyl-9.1.1 debian-13-amd64 compat work/
python3 tools/matrix.py merge --results-dir work/results --state-file work/state.json
python3 tools/matrix.py render --state-file work/state.json --out work/index.html
```

The release workflow also installs each complete engine/target package cohort in one fresh container and starts the family daemon with a generated VCL that imports every promoted module.

The GNU-hosted `basicauth`, `dict`, `remoteip`, and `tbf` VMODs are temporarily disabled because their Git provider blocks automated access. Their manifests and pins are retained in [docs/disabled-vmods/](docs/disabled-vmods/README.md). Varnish releases use the [official provider adoption contract](docs/official-varnish-adoption.md): our repository supplies additional VMODs, while Varnish Software supplies the engine, SDK and its own VMODs. The independent [overlay experiment](docs/upstream-varnish-overlay.md) remains available for diagnostic builds.

The supported release engines are Vinyl Cache 9.1.1 and Varnish Cache 9.1.1. Vinyl Cache 9.0.2 and Varnish Cache 9.0.4 are retired from packaging and the compatibility matrix. See the [9.1.1 engine and VMOD update audit](docs/20261212-engine-vmod-update.md) for pin choices and validation.

Package revision 3 includes cachetag 1.0.4 and selects native SDK builds for 19 dual-provider VMODs. See the [native build notes](docs/20261212-native-vmod-builds.md) for the selections and validation, and the [revision 2 notes](docs/20261212-cachetag-1.0.4-revision-2.md) for the retained bootstrap fallback fix.

<a id="using-hogan-with-vinyl-cache"></a>
## Using Hogan with Vinyl Cache and Varnish Cache

From 9.1.1 revision 5, install `vinyl-stevedore-hogan` with Vinyl Cache or `varnish-stevedore-hogan` with Varnish Software's official engine. Check the [repository browser](https://packages.boffinate.com/vinyl-cache/) for availability on your target. Vinyl requires the matching engine package revision. Varnish uses the same strict ABI dependency as cachetag. On x86, the bundled RocksDB needs SSE4.2 and PCLMUL.

Vinyl also offers Buddy and Fellow in `vinyl-stevedore-slash`. If you tried an older Vinyl package, remove `vinyl-vmod-hogan` or `vinyl-vmod-slash` before installing its replacement. The VCL imports stay `hogan` and `slash`.

Installation leaves the current storage configuration in place. Find the path to `libhogan.so` with `dpkg -L PACKAGE | grep '/libhogan.so$'` or `rpm -ql PACKAGE | grep '/libhogan.so$'`, replacing `PACKAGE` with the Hogan package for your engine. When you are ready to switch, give the cache worker a writable database directory and replace the default `-s malloc,256m` in the service command with the following options, substituting the installed path and your memory budget.

```sh
-E /path/to/libhogan.so -s hogan=hogan,/var/lib/hogan,2G,objects=1000000,disk=16G
```

Use `import hogan;` in your VCL. The package puts the VMOD on the engine's search path. Add [Hogan's delivery, refresh and shutdown hooks](https://github.com/boffinate/stevedore-hogan#3-add-the-vcl-hooks) before restarting, even if you leave tags off. Allow extra RAM for RocksDB and object metadata. Switching between storage formats 5 and 6 starts with a cold cache in either direction.

## Adding a VMOD

Copy an existing `vmods/<id>.yml` (keeping its modeline first line), edit it with the schema guiding you, run `matrix.py validate`, commit. That's the whole process. If it doesn't build against an engine, the matrix will show it red — that's a result, not a problem.

## Publishing packages

Release tags include the publication cohort revision: `<engine-id>-r<package_revision>-<target>`, for example `vinyl-9.0.1-r9-debian-13-amd64`. For Vinyl, bump `package_revision` before rebuilding changed packages. For official-provider Varnish, bump the changed VMOD's independent `package.revision` when needed and bump the engine's cohort revision before publishing changed release contents. Every target of a revision must use the same packaging commit. Recover failed targets by rerunning the original workflow run. If main has advanced since a filtered run, use a new revision to publish targets that run omitted.

When a change affects package users, add an Unreleased entry to [the distributor's package release notes](https://github.com/boffinate/vcache-repository/blob/main/CHANGELOG.md). Cover new or retired packages, engine or target support, compatibility changes, and required installation or upgrade steps. Name the affected packages and explain the impact; internal build changes belong in Git history. The distributor records when the change reaches users, so these notes have one maintained copy.

Enable GitHub immutable releases and set the repository variable `IMMUTABLE_RELEASES_CONFIGURED` to `true` before dispatching `release.yml`. The variable acknowledges that setup; the workflow token cannot query the administration setting. Publication assembles and verifies a draft before locking it. Published releases and tags are never replaced; a retry of staged artifacts must match the original commit and every asset. To redistribute an existing revision, use its existing release.

For the cutover, merge the producer and distributor changes while publication is stopped, enable immutable releases and set the acknowledgement variable, then build fresh package revisions. Leave historical releases and tags untouched; the distributor rejects them. Verify the first release is immutable and exercise a retry from the same workflow commit before distributing it.
