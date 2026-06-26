# DbExtractTool — Home

DbExtractTool is a PowerShell-based toolkit that extracts SQL Server database object
definitions from a source instance and deploys them to a target instance. It handles
cross-database dependency ordering, phased deployment, and automated manifest generation.

---

## Architecture

```
┌─────────────────────┐        ┌──────────────────────┐        ┌─────────────────────┐
│   Source SQL Server  │──────▶│   Output Folder       │──────▶│  Target SQL Server  │
│  (dev / production)  │ Extract│  (flat or phased)    │ Deploy │  (dev / staging)    │
└─────────────────────┘        └──────────────────────┘        └─────────────────────┘
         ▲                              │
         │                     _deployment_manifest.json
  DBobjectExtract.ps1          (topological order)
                                        │
                               Deploy-SqlExtract.ps1
```

**Extraction** reads object definitions from the source server and writes them as
individual `.sql` files organized by object type and deployment phase.

**Deployment** reads those `.sql` files and executes them against the target server,
in dependency order when a manifest is present.

---

## Scripts

| Script | Purpose |
|--------|---------|
| [`DBobjectExtract.ps1`](DBobjectExtract) | Connects to a SQL Server instance and extracts database object definitions to `.sql` files |
| [`Deploy-SqlExtract.ps1`](Deploy-SqlExtract) | Reads extracted `.sql` files and deploys them to a target SQL Server instance |

---

## Quick Reference

| Task | Script | Key Flags |
|------|--------|-----------|
| Extract one database (full DDL) | DBobjectExtract.ps1 | `-ExtractionMethod S -ObjectTypes A -ObjectBody F` |
| Extract all databases with dependency order | DBobjectExtract.ps1 | `-ExtractionMethod D -ExportManifest Y` |
| Dry-run deploy (verify without executing) | Deploy-SqlExtract.ps1 | `-DryRun` |
| Deploy one database from phased output | Deploy-SqlExtract.ps1 | `-UseManifest Y -DeployScope S -Database <name>` |
| Deploy all databases in dependency order | Deploy-SqlExtract.ps1 | `-UseManifest Y -DeployScope A` |

---

## Pages

- [DBobjectExtract — Extraction Script Reference](DBobjectExtract)
- [Deploy-SqlExtract — Deployment Script Reference](Deploy-SqlExtract)
- [Parameter Quick Reference](Parameter-Reference)
- [Known Limitations](Known-Limitations)

---

## Modules

| Module | Role |
|--------|------|
| `SqlExtractCore.psm1` | Connection helpers, DDL generators (tables, constraints, programmable objects) |
| `SqlExtractPhased.psm1` | Phased extraction logic (Phase1/Phase2/Phase3 per database) |
| `SqlExtractDependencies.psm1` | Cross-database dependency graph, topological sort, manifest export |

---

## Current Status

| Metric | Value |
|--------|-------|
| Pester tests | 170 / 170 passing |
| Latest change | CHG033 — Fix renamed object name in generated DDL |
| Supported PowerShell | 5.1+ |
| Supported SQL Server | 2016+ |

---

## Change History (Recent)

| CHG | Description |
|-----|-------------|
| CHG031 | Fix `PropertyNotFoundStrict` in manifest export when a deployment level contains exactly one database |
| CHG032 | Fix missing `CLUSTERED/NONCLUSTERED` keyword in `PRIMARY KEY` constraint DDL |
| CHG033 | Fix renamed objects (`sp_rename` / `__OLD` pattern) generating DDL with original name instead of current name |
