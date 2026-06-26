# CHG017 — Add Mock Single-DB Extraction Mode

## Problem

Developers need to set up a local test environment for a single database without access to
all external SQL Server instances. The existing modes (D=Dependency-aware, S=Single) did not
produce a self-contained runnable script that creates the required databases and stubs the
cross-DB objects that the primary database's views and stored procedures reference.

## Root Cause

No feature existed to:
1. Extract one selected database fully (all types, full body, 3-phase output)
2. Scan its cross-DB outgoing dependencies
3. Generate empty stub objects in the referenced databases so the primary DB compiles locally
4. Produce a single runnable SQL file that a developer can execute on a local SQL Server instance

## Files Modified

| File | Change |
|------|--------|
| `Scripts\DBobjectExtract.ps1` | Prompt 5 M option; M branch (DB name); forced-All includes M; body auto-Full for M; manifest auto-Yes for M; config summary M case; M dispatch block; `Invoke-MockSingleDbExtraction` function |
| `Modules\SqlExtractCore.psm1` | Added `Get-MockObjectsQuery` |
| `Modules\SqlExtractDependencies.psm1` | Added `Export-MockEnvironmentScript` |

## Solution Strategy

Added a new extraction mode **M (Mock single-DB)** that:

1. Runs `Invoke-PhasedDatabaseExtraction` for the selected database (full body, 3-phase)
2. Calls `Get-AllCrossDbDependencies` with only the primary DB to discover outgoing cross-DB refs
3. Generates the dependency analysis report via `Export-DependencyAnalysisReport`
4. Builds a simplified DB-levels structure (level 0 = cross-DB prereqs, level 1 = primary DB)
5. Exports the deployment manifest and order via `Export-DeploymentManifest` / `Export-DeploymentOrder`
6. Generates `<DbName>_mock_environment.sql` via `Export-MockEnvironmentScript`

The mock environment script contains:
- `CREATE DATABASE` statements for the primary DB and all cross-DB databases
- Empty stub objects (TABLE/VIEW/PROCEDURE/FUNCTION) for each named cross-DB object,
  created via `EXEC('CREATE ...')` to avoid schema-check issues
- Full Phase1 / Phase2 / Phase3 scripts for the primary DB embedded inline

## Solution Example

### Prompt 5 — Before
```powershell
Write-Host "     D = Dependency-aware (all DBs, cross-DB analysis, 3-phase output)" -ForegroundColor Gray
Write-Host "     S = Single database (original behavior, no phasing)" -ForegroundColor Gray
$dbChoice = Read-Host "5. Database extraction - [D]ependency-aware / S(ingle) (default: D)"
```

### Prompt 5 — After
```powershell
Write-Host "     D = Dependency-aware (all DBs, cross-DB analysis, 3-phase output)" -ForegroundColor Gray
Write-Host "     S = Single database (original behavior, no phasing)" -ForegroundColor Gray
Write-Host "     M = Single database + mock cross-DB stubs + single runnable script" -ForegroundColor Gray
$dbChoice = Read-Host "5. Database extraction - [D]ependency-aware / S(ingle) / M(ock) (default: D)"
```

### New function Get-MockObjectsQuery (SqlExtractCore.psm1)
Queries `sys.objects` for a list of named objects, returning schema, name, and type.
Uses a multi-line ForEach-Object block to safely build the IN-list with single-quote escaping.

### New function Export-MockEnvironmentScript (SqlExtractDependencies.psm1)
Generates the complete single-file runnable SQL script. Uses `List[string]` for performance
and writes UTF-8 without BOM via `[System.IO.File]::WriteAllLines`.

## Summary

Mode M lets a developer run `DBobjectExtract.ps1`, pick `M`, enter a
database name, and receive a self-contained SQL file they can execute locally to create all
required databases and stub objects before deploying the primary database scripts.
Parse check confirmed all 4 files clean after implementation.
