# Parameter Quick Reference

---

## DBobjectExtract.ps1

| Parameter | Values | Default | Notes |
|-----------|--------|---------|-------|
| `-Instance` | server name / FQDN | *(required)* | e.g. `SQLPROD01` or `server.domain.com\INSTANCE` |
| `-AuthMethod` | `W` / `S` | `W` | `W` = Windows auth, `S` = SQL auth |
| `-Username` | string | — | SQL login — required when `-AuthMethod S` |
| `-Password` | string | — | SQL password — required when `-AuthMethod S` |
| `-TrustCert` | `Y` / `N` | `Y` | Trust SSL cert — use `Y` for internal servers |
| `-Mode` | `E` / `D` | `E` | `E` = Extract objects to files. `D` = Dependency analysis reports only |
| `-AnalysisDatabases` | `DB1,DB2,...` | *(all)* | Scope for `-Mode D`. Blank = analyze all |
| `-ExtractionMethod` | `S` / `D` / `M` | `D` | `S` = Single DB flat. `D` = All DBs phased. `M` = Single DB + mock stubs |
| `-Database` | string | — | Required when `-ExtractionMethod S` or `M` |
| `-ExcludeDatabases` | `DB1,DB2,...` | — | Databases to skip — used with `-ExtractionMethod D` |
| `-ObjectTypes` | `A` / `R` / `P` / `S` | `R` | `A` = All. `R` = Relational. `P` = Programmable. `S` = Custom. Forced `A` in D/M modes |
| `-ObjectTypeSelection` | `1,3,5,...` | — | Required when `-ObjectTypes S`. See numbers below |
| `-ObjectBody` | `F` / `E` | `E` | `F` = Full DDL (deploy). `E` = Empty stubs (reference). Forced `F` in D/M modes |
| `-OutputPath` | path | *(required)* | Root output folder. Created if not present |
| `-ExportManifest` | `Y` / `N` | `Y` | Generate manifest — D mode only. Required for phased deployment |
| `-Help` | switch | — | Show help and exit |

**Object type selection numbers** (used with `-ObjectTypes S -ObjectTypeSelection`):

| Number | Type |
|--------|------|
| 1 | Schemas |
| 2 | User-Defined Types |
| 3 | Tables |
| 4 | Views |
| 5 | Stored Procedures |
| 6 | Scalar Functions |
| 7 | Table Functions |
| 8 | Triggers |

---

## Deploy-SqlExtract.ps1

| Parameter | Values | Default | Notes |
|-----------|--------|---------|-------|
| `-Instance` | server name / FQDN | *(required)* | Target server to deploy INTO |
| `-AuthMethod` | `W` / `S` | `W` | `W` = Windows auth, `S` = SQL auth |
| `-Username` | string | — | SQL login — required when `-AuthMethod S` |
| `-Password` | string | — | SQL password — required when `-AuthMethod S` |
| `-TrustCert` | `Y` / `N` | `Y` | Trust SSL cert |
| `-SourcePath` | path | *(required)* | Root folder of extracted `.sql` files |
| `-DeployScope` | `A` / `S` / `L` | `A` | `A` = All databases. `S` = Single database. `L` = Named list |
| `-Database` | string | — | Required when `-DeployScope S` |
| `-Databases` | `DB1,DB2,...` | — | Required when `-DeployScope L` |
| `-UseManifest` | `Y` / `N` | `Y` | Use `_deployment_manifest.json` for ordered deployment. Required for phased source |
| `-DryRun` | switch | off | Simulate without executing SQL |
| `-Help` | switch | — | Show help and exit |

---

## Flag Cheat Sheet

### Extraction — Common Combinations

| Goal | Flags |
|------|-------|
| Single DB — schema only | `-ExtractionMethod S -Database <name> -ObjectTypes R` |
| Single DB — full DDL for deployment | `-ExtractionMethod S -Database <name> -ObjectTypes A -ObjectBody F` |
| Single DB — re-deploy SPs/functions only | `-ExtractionMethod S -Database <name> -ObjectTypes P -ObjectBody F` |
| All DBs — phased + manifest | `-ExtractionMethod D -ExportManifest Y` |
| All DBs — exclude specific databases | `-ExtractionMethod D -ExcludeDatabases "master,model,msdb,tempdb" -ExportManifest Y` |
| Dependency analysis only (no files) | `-Mode D` |
| Mock environment for dev/test | `-ExtractionMethod M -Database <name>` |
| SQL Server auth | `-AuthMethod S -Username <user> -Password <pass>` |

### Deployment — Common Combinations

| Goal | Flags |
|------|-------|
| Dry run (safe verification) | `-DryRun` |
| Deploy all — manifest order | `-UseManifest Y -DeployScope A` |
| Deploy one DB — phased source | `-UseManifest Y -DeployScope S -Database <name>` |
| Deploy named list — phased source | `-UseManifest Y -DeployScope L -Databases "DB1,DB2"` |
| Deploy all — flat source | `-UseManifest N -DeployScope A` |
| SQL Server auth | `-AuthMethod S -Username <user> -Password <pass>` |
