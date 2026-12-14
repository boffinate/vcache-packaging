# Disabled VMODs

These complete catalog manifests are parked outside `vmods/`, so they do not enter compatibility, trunk, or package selections. Their upstream is hosted on GNU infrastructure that blocks GitHub Actions and most users; access cannot be restored reliably. The pins remain here for restoration if upstream hosting becomes broadly reachable again. Move each manifest back to `vmods/` and restore its schema modeline to `../schemas/vmod.schema.json` when re-enabling it.

The independent upstream Varnish overlay experiment now uses the active cachetag catalog entry. Its workflow lives at `.github/workflows/upstream-varnish-overlay.yml`; it does not restore any disabled VMOD.

Restoring promoted modules changes the published package cohort, so bump every affected engine package revision before publishing.
