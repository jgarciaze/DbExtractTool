# CHG026 – Add Complete Pester 5 Unit Test Suite

## Context

Before pushing to Azure DevOps, a full unit test suite was created to verify every testable function
in the three PowerShell modules. The CI pipeline (`azure-pipelines.yml`) already installs Pester 5
and calls `Invoke-Pester` — this change adds the actual test files that give it work to do.

The audit identified:
- **35 pure logic functions** (no SQL, no file I/O) — immediately testable
- **6 file I/O functions** — testable with Pester's `TestDrive:` PSDrive (auto-cleaned temp folder)
- **~7 SQL-dependent functions** (`Invoke-FastQuery`, `Test-ServerConnection`,
  `Invoke-DatabaseExtraction`, `Invoke-PhasedDatabaseExtraction`,
  `Get-AllCrossDbDependencies`, `Export-MockEnvironmentScript`) — deferred to integration tests
  requiring a live SQL Server connection

Writing the tests also uncovered **two strict-mode bugs** in the production modules that were fixed
as part of this change.

---

## Production Bug Fixes

### Bug 1 — `SqlExtractCore.psm1` · `Invoke-TopologicalSortWithLevels` (line 771)

**Root Cause:** Inside the Kahn's-algorithm while-loop, the next-level candidate list was built with:

```powershell
$currentLevel = $nextLevel | Select-Object -Unique
```

When `$nextLevel` is empty, `Select-Object -Unique` on an empty pipeline returns `$null`.
On the next iteration `$null.Count` throws `PropertyNotFoundException` because
`Set-StrictMode -Version Latest` is active at module scope.

**Fix:**

```powershell
$currentLevel = @($nextLevel | Select-Object -Unique)
```

Wrapping with `@()` guarantees `$currentLevel` is always an array (empty or populated),
so `.Count` is always valid.

---

### Bug 2 — `SqlExtractDependencies.psm1` · `Export-DeploymentManifest` (line 280)

**Root Cause:** Inside the deployment-order builder:

```powershell
$phaseScripts = $AllScripts | Where-Object { $_.phase -eq $pc.phase -and $_.database -eq $db }
if (-not $phaseScripts -or $phaseScripts.Count -eq 0) { continue }
```

When `Where-Object` finds exactly **one** matching object it returns a bare `PSCustomObject`,
not an array. Calling `.Count` on a plain object fails under `Set-StrictMode -Version Latest`.

**Fix:**

```powershell
if (-not $phaseScripts -or @($phaseScripts).Count -eq 0) { continue }
```

`@(...)` forces the result into an array before accessing `.Count`.

---

## Test Files Created

### `Tests/SqlExtractCore.Tests.ps1` — 103 tests

Covers every exported pure-logic function in `SqlExtractCore.psm1`:

| Describe block | Tests | What is verified |
|---|---|---|
| `New-ConnectionString` | 6 | Windows auth, SQL auth, TrustCert flag, server name, Connection Timeout |
| `Invoke-TopologicalSort` | 6 | Empty, linear chain, independent items, diamond, circular (no infinite loop), ordering |
| `Invoke-TopologicalSortWithLevels` | 5 | Empty, linear chain levels, parallel items, diamond levels, circular |
| `Resolve-TableOrder` | 3 | Single table, FK ordering (parent before child), no items lost |
| `Format-ColumnDataType` | 11 | UDT, varchar/nvarchar (incl. MAX), varbinary, decimal, datetime2 scale variants, float precision variants, int, bit |
| `New-SchemaDDL` | 3 | IF NOT EXISTS guard, CREATE SCHEMA, EXEC wrapper |
| `New-ScalarTypeDDL` | 3 | CREATE TYPE, NULL, NOT NULL |
| `New-TableDDL` | 4 | CREATE TABLE, IDENTITY, NULL, NOT NULL |
| `New-ForeignKeyDDL` | 4 | FOREIGN KEY/REFERENCES, ON DELETE CASCADE, NO_ACTION, constraint name |
| `New-EmptyStoredProcedure` | 4 | CREATE PROCEDURE, SET NOCOUNT ON, parameters, RETURN 0 |
| `New-EmptyScalarFunction` | 3 | CREATE FUNCTION, RETURNS type, RETURN @Result |
| `New-EmptyTableFunction` | 2 | CREATE FUNCTION RETURNS TABLE, RETURN |
| `New-EmptyView` | 3 | PlaceholderColumn (no cols), CAST stubs (with cols), no PlaceholderColumn |
| `New-EmptyTrigger` | 2 | CREATE TRIGGER, ON [schema].[table] |
| `Format-FileContent` | 2 | USE [DbName] GO header, DDL content present |
| `Get-*Query` (17 functions) | 52 | Non-empty string, starts with SET NOCOUNT ON, expected `sys.*` catalog name present |
| `Get-CrossDbLinkedServerScanQuery` | 1 | Non-empty + SET NOCOUNT ON |

**Key test patterns:**

- `foreach`+`It` closure issue with `Get-*Query` functions → converted to Pester 5 `-TestCases`
  pattern so each function name is passed as a parameter, not captured by reference
- `New-EmptyTrigger` requires `'schema.object'` format for `-ParentObject` (e.g. `'dbo.Orders'`)
- `[regex]::Escape(expr)` as an argument to `Should -Match` is parsed literally by Pester 5;
  pre-compute the pattern into a variable first

---

### `Tests/SqlExtractPhased.Tests.ps1` — 27 tests

Covers every exported pure-logic function in `SqlExtractPhased.psm1`:

| Describe block | Tests | What is verified |
|---|---|---|
| `New-TableDDLNoConstraints` | 7 | CREATE TABLE, NOT NULL, NULL, IDENTITY(1,1), computed AS, PERSISTED, multiple columns |
| `New-PrimaryKeyDDL` | 4 | CLUSTERED, NONCLUSTERED, table name in ALTER TABLE, constraint name |
| `New-UniqueConstraintDDL` | 3 | UNIQUE keyword, table/constraint names, UNIQUE CLUSTERED |
| `New-CheckConstraintDDL` | 3 | CHECK keyword, definition expression, table/constraint names |
| `New-DefaultConstraintDDL` | 3 | DEFAULT keyword, FOR [column], definition value |
| `New-IndexDDL` | 7 | NONCLUSTERED, CLUSTERED, UNIQUE, COLUMNSTORE, index/table names, INCLUDE, WHERE filter |

**Key patterns:**

- The `New-TestColumn` helper function is defined inside `BeforeAll` with
  `function script:New-TestColumn { ... }` so it is accessible from all `It` blocks.
  Defining it at file scope (outside `BeforeAll`) causes `CommandNotFoundException` in Pester 5.
- `BeforeAll` imports `SqlExtractPhased.psd1` **before** `SqlExtractCore.psd1` because
  `SqlExtractPhased.psm1`'s body calls `Import-Module SqlExtractCore.psm1 -Force`, which would
  otherwise clobber the first import's session exports. Importing Core last ensures its
  `FunctionsToExport` list is visible to the test's `It` blocks.

---

### `Tests/SqlExtractDependencies.Tests.ps1` — 40 tests

Covers exported functions in `SqlExtractDependencies.psm1` (logic) and file I/O functions
from both `SqlExtractCore` and `SqlExtractPhased` via Pester's `TestDrive:` PSDrive:

| Describe block | Tests | What is verified |
|---|---|---|
| `New-DatabaseDependencyGraph` | 6 | Empty → empty edges, adjacency+edges+warnings keys, all DBs in adjacency, A→B dep recorded, unknown DB → warning, multiple deps from same source |
| `Initialize-DependencyLog` | 4 | File created, path returned, header text, timestamp line |
| `Write-DependencyLogEntry` | 4 | Appends a line, multiple calls → multiple lines, `[HH:mm:ss.fff]` timestamp prefix, empty LogPath → no-throw |
| `Write-ObjectFile` | 6 | File at expected path, `USE [DbName]` header, DDL in content, 4-digit zero-padded sequence, FolderCache populated, directory auto-created |
| `Write-PhasedObjectFile` | 4 | Phase folder structure, returns relative `.sql` path, `USE [DbName]` header, FolderCache keyed by `Phase\DbName\Subfolder` |
| `Export-DeploymentManifest` | 6 | JSON file created, valid JSON, `deployment_order` property, `database_summary` property, `instance` value, `generated_at` timestamp |

**Key patterns:**

- `New-DatabaseDependencyGraph` returns a `[hashtable]`, not a `[PSCustomObject]`;
  use `$graph.Keys | Should -Contain 'adjacency'` (not `$graph.PSObject.Properties.Name`)
- Import order: `SqlExtractDependencies.psd1` → `SqlExtractPhased.psd1` → `SqlExtractCore.psd1` (last).
  Both Phased and Dependencies reimport Core internally with `-Force`; Core must be imported last
  to keep its `FunctionsToExport` entries in the test session.

---

## Test Results

```
Tests Passed: 170, Failed: 0, Skipped: 0  |  Duration: ~3.2 s
```

All 170 tests pass on Pester 5.7.1 / PowerShell 5.1 with no SQL Server connection required.

---

## What Is NOT Tested (Integration Tests — deferred)

| Function | Reason |
|---|---|
| `Invoke-FastQuery` | Requires live SQL connection |
| `Test-ServerConnection` | Calls `Invoke-FastQuery` |
| `Invoke-DatabaseExtraction` | SQL + file orchestration |
| `Invoke-PhasedDatabaseExtraction` | SQL + file orchestration |
| `Get-AllCrossDbDependencies` | Calls `Invoke-FastQuery` 3× |
| `Export-MockEnvironmentScript` | Calls SQL + writes files |
| All 3 `.ps1` scripts (interactive flow) | Requires user input — manual / E2E |

---

## Verification

```powershell
# Run full suite
$config = New-PesterConfiguration
$config.Run.Path = 'C:\DbExtractTool\Tests'
$config.Output.Verbosity = 'Detailed'
Invoke-Pester -Configuration $config

# Expected output
# Tests Passed: 170, Failed: 0, Skipped: 0
```
