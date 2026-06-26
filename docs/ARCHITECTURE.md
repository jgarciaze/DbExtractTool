# SQL Extract Scripts - Modular Architecture

## Overview

This toolset extracts SQL Server database objects (schemas, types, tables, views, stored procedures, functions, triggers) into sequentially numbered `.sql` files. It supports two operational modes:

- **Interactive extraction** (`InteractiveExtract.ps1`) - single or parallel multi-database extraction
- **Dependency-aware extraction** (`DBobjectExtract.ps1`) - cross-database dependency analysis with 3-phase deployment output and manifest generation

Both scripts share a common foundation through three PowerShell modules.

---

## Directory Structure

```
DbExtractTool/
  Modules/
    SqlExtractCore.psm1            (1,319 lines)  Shared foundation
    SqlExtractPhased.psm1          (501 lines)    3-phase DDL generators
    SqlExtractDependencies.psm1    (394 lines)    Cross-DB analysis & export
  InteractiveExtract.ps1  (310 lines)    Interactive orchestrator
  DBobjectExtract.ps1 (480 lines) Dependency-aware orchestrator
```

**Total: 3,004 lines across 5 files.**

---

## Module Dependency Graph

```
SqlExtractCore.psm1          (standalone - no imports)
    ^                ^
    |                |
SqlExtractPhased.psm1    SqlExtractDependencies.psm1
    ^                         ^
    |                         |
    +-------+  +--------------+
            |  |
DBobjectExtract.ps1

InteractiveExtract.ps1 --> SqlExtractCore.psm1
```

---

## Module Reference

### SqlExtractCore.psm1

The shared foundation used by both scripts and all other modules. Contains 40 exported functions organized into six categories.

#### Console Output Helpers

| Function | Parameters | Description |
|----------|-----------|-------------|
| `Write-Banner` | _(none)_ | Prints the startup banner with timestamp |
| `Write-SectionHeader` | `Title`, `Color` | Prints a section divider (`--- Title ---`) |
| `Write-FinalSummary` | `Results`, `StartTime`, `OutputPath` | Prints the final extraction summary (object counts, duration, success/fail) |

#### SQL Connection

| Function | Parameters | Returns | Description |
|----------|-----------|---------|-------------|
| `New-ConnectionString` | `Config` (hashtable) | `string` | Builds an ADO.NET connection string from the config hashtable |
| `Invoke-FastQuery` | `ConnectionString`, `Database`, `Query` | `PSCustomObject[]` | Executes a SQL query via `SqlClient` and returns rows as objects |
| `Test-ServerConnection` | `ConnectionString` | `bool` | Tests connectivity by running `SELECT 1` on `master` |

#### SQL Query Definitions

These functions return T-SQL query strings. They take no parameters and are called like `Get-SchemaQuery`.

| Function | Returns query for |
|----------|------------------|
| `Get-DatabaseListQuery` | All user databases (id > 4, ONLINE) |
| `Get-SchemaQuery` | User-created schemas (excluding built-in db roles) |
| `Get-UserDefinedTypeQuery` | Scalar and table user-defined types |
| `Get-TableTypeColumnsQuery` | Columns of table-valued types |
| `Get-TablesQuery` | All user tables with `object_id` |
| `Get-TableColumnsQuery` | All columns with data type info, identity, computed, defaults, UDT references |
| `Get-TableConstraintsQuery` | PK, UQ, and CK constraints |
| `Get-ForeignKeysQuery` | Foreign key relationships with column mappings and actions |
| `Get-IndexesQuery` | Non-PK, non-UQ indexes with included columns and filters |
| `Get-ProgrammableObjectsFullQuery` | Views, SPs, functions, triggers with full `OBJECT_DEFINITION()` |
| `Get-ProgrammableObjectsSignatureQuery` | Same objects but with parameter signatures only (no body) |
| `Get-ObjectDependenciesQuery` | Intra-database object dependencies from `sys.sql_expression_dependencies` |
| `Get-CrossDbDependenciesQuery` | Cross-database expression dependencies |
| `Get-CrossDbSynonymQuery` | Cross-database synonym references |

#### Dependency Resolution

| Function | Parameters | Returns | Description |
|----------|-----------|---------|-------------|
| `Invoke-TopologicalSort` | `ItemIds` (string[]), `DependsOn` (hashtable) | `string[]` | Kahn's algorithm; appends cycle items at end with warning |
| `Invoke-TopologicalSortWithLevels` | `ItemIds`, `DependsOn` | `array[]` | Same algorithm but returns array-of-arrays (one per level) |
| `Resolve-TableOrder` | `Tables`, `ForeignKeys` | `string[]` | Sorts tables by FK dependencies (parents before children) |
| `Resolve-ProgrammableObjectOrder` | `Objects`, `Dependencies`, `TypeFilter` | `string[]` | Sorts views/SPs/functions by inter-object dependencies |
| `Resolve-DatabaseOrder` | `CrossDbDeps`, `AllDatabases` | `array[]` | Returns database deployment levels from cross-DB dependencies |

#### DDL Generators

| Function | Parameters | Description |
|----------|-----------|-------------|
| `Format-ColumnDataType` | `Col` | Formats a column's data type string (handles UDTs, precision, MAX) |
| `New-SchemaDDL` | `SchemaName` | `IF NOT EXISTS ... CREATE SCHEMA` |
| `New-ScalarTypeDDL` | `TypeRow` | `CREATE TYPE ... FROM base_type` |
| `New-TableTypeDDL` | `TypeRow`, `Columns` | `CREATE TYPE ... AS TABLE (...)` |
| `New-TableDDL` | `SchemaName`, `TableName`, `Columns`, `Constraints`, `Indexes` | Full `CREATE TABLE` with inline constraints and indexes |
| `New-ForeignKeyDDL` | `FK` | `ALTER TABLE ... ADD CONSTRAINT ... FOREIGN KEY` |
| `New-EmptyStoredProcedure` | `SchemaName`, `ObjectName`, `Parameters` | Stub SP with `SET NOCOUNT ON; RETURN 0` |
| `New-EmptyScalarFunction` | `SchemaName`, `ObjectName`, `Parameters`, `ReturnType` | Stub scalar function returning NULL |
| `New-EmptyTableFunction` | `SchemaName`, `ObjectName`, `Parameters` | Stub table function with placeholder columns |
| `New-EmptyView` | `SchemaName`, `ObjectName` | Stub view: `SELECT 1 WHERE 1=0` |
| `New-EmptyTrigger` | `SchemaName`, `ObjectName`, `ParentObject` | Stub trigger on `AFTER INSERT, UPDATE, DELETE` |

#### File Writing

| Function | Parameters | Description |
|----------|-----------|-------------|
| `Format-FileContent` | `DbName`, `DDL` | Wraps DDL in `USE [db] GO ... GO` |
| `Write-ObjectFile` | `BasePath`, `DbName`, `Subfolder`, `Sequence`, `SchemaName`, `ObjectName`, `DDL`, `FolderCache` | Writes a numbered `.sql` file (UTF-8 no BOM). Uses `FolderCache` hashtable to avoid repeated `Test-Path` |

#### Extraction Core

| Function | Parameters | Returns | Description |
|----------|-----------|---------|-------------|
| `Invoke-DatabaseExtraction` | `DbName`, `ConnectionString`, `BasePath`, `Config` | `PSCustomObject` with `Database`, `ObjectCount`, `Duration`, `Success`, `Stats`, `Message` | Extracts all selected object types from one database into flat `DbName/Type/` folders. Respects `Config.Extract*` flags and `Config.ObjectBody` (F=full, E=stub) |

---

### SqlExtractPhased.psm1

Phase-specific DDL generators and the phased extraction core. Used only by `DBobjectExtract.ps1`. **Imports `SqlExtractCore.psm1`.**

The 3-phase model splits objects for safe cross-database deployment:

| Phase | Folder | Contents |
|-------|--------|----------|
| Phase 1 | `Phase1_Structure/` | Schemas, types, tables (columns + identity only, **no constraints**) |
| Phase 2 | `Phase2_Constraints/` | PKs, UQs, defaults, checks, indexes, then FKs (last) |
| Phase 3 | `Phase3_Programmable/` | Views, functions, stored procedures, triggers (dependency-ordered) |

#### Phase DDL Generators

| Function | Parameters | Description |
|----------|-----------|-------------|
| `New-TableDDLNoConstraints` | `SchemaName`, `TableName`, `Columns` | `CREATE TABLE` with columns and identity only -- no PK, UQ, defaults, or checks |
| `New-PrimaryKeyDDL` | `SchemaName`, `TableName`, `ConstraintName`, `KeyColumns` | `ALTER TABLE ... ADD CONSTRAINT ... PRIMARY KEY` |
| `New-UniqueConstraintDDL` | `SchemaName`, `TableName`, `ConstraintName`, `KeyColumns` | `ALTER TABLE ... ADD CONSTRAINT ... UNIQUE` |
| `New-CheckConstraintDDL` | `SchemaName`, `TableName`, `ConstraintName`, `Definition` | `ALTER TABLE ... ADD CONSTRAINT ... CHECK` |
| `New-DefaultConstraintDDL` | `SchemaName`, `TableName`, `ConstraintName`, `ColumnName`, `Definition` | `ALTER TABLE ... ADD CONSTRAINT ... DEFAULT ... FOR` |
| `New-IndexDDL` | `SchemaName`, `TableName`, `Index` | `CREATE [UNIQUE] [CLUSTERED] INDEX` with INCLUDE and WHERE |

#### Phase File Writing

| Function | Parameters | Returns | Description |
|----------|-----------|---------|-------------|
| `Write-PhasedObjectFile` | `BasePath`, `Phase`, `DbName`, `Subfolder`, `Sequence`, `SchemaName`, `ObjectName`, `DDL`, `FolderCache` | `string` (relative path) | Writes into `Phase/DbName/Subfolder/NNNN_schema.object.sql`. Returns the relative path for manifest inclusion |

#### Phased Extraction Core

| Function | Parameters | Returns | Description |
|----------|-----------|---------|-------------|
| `Invoke-PhasedDatabaseExtraction` | `DbName`, `ConnectionString`, `BasePath`, `Config` | `PSCustomObject` with `Database`, `ObjectCount`, `Duration`, `Success`, `Stats` (per-phase), `Scripts` (manifest entries), `ObjectCounts`, `Message` | Extracts one database into the 3-phase folder structure. Tables are FK-sorted, programmable objects are dependency-sorted. Returns script manifest entries for deployment ordering |

---

### SqlExtractDependencies.psm1

Cross-database dependency detection, analysis, reporting, and deployment artifact export. Used only by `DBobjectExtract.ps1`. **Imports `SqlExtractCore.psm1`.**

#### Console Helpers

| Function | Parameters | Description |
|----------|-----------|-------------|
| `Write-PhaseSummary` | `Phase`, `DbCounts` | Prints per-database object counts for a phase |
| `Write-DependencyReport` | `CrossDbDeps`, `DbLevels` | Prints cross-DB reference summary grouped by source->target, plus deployment levels |

#### Dependency Logging

| Function | Parameters | Description |
|----------|-----------|-------------|
| `Initialize-DependencyLog` | `OutputPath` | Creates `_dependency_log.txt` with header; returns the log file path |
| `Write-DependencyLogEntry` | `LogPath`, `Message` | Appends a timestamped line to the dependency log |

#### Cross-Database Analysis

| Function | Parameters | Returns | Description |
|----------|-----------|---------|-------------|
| `Get-AllCrossDbDependencies` | `ConnectionString`, `Databases`, `LogPath` | `PSCustomObject[]` | Scans every database for cross-DB expression dependencies and synonym references |
| `New-DatabaseDependencyGraph` | `CrossDbDeps`, `AllDatabases` | `hashtable` with `adjacency`, `edges`, `warnings` | Builds a directed graph of database-level dependencies. Warns about references to databases outside the extraction set |

#### Deployment Export

| Function | Parameters | Returns | Description |
|----------|-----------|---------|-------------|
| `Export-DeploymentManifest` | `OutputPath`, `Instance`, `DbLevels`, `CrossDbDeps`, `DbDependsOn`, `DbDependedOnBy`, `AllScripts`, `Warnings`, `CircularDeps`, `DbObjectCounts` | `string` (file path) | Writes `_deployment_manifest.json` with full deployment order (3 phases x N levels x scripts), cross-DB dependency details, per-database summaries, warnings, and circular dependency detection |
| `Export-DeploymentOrder` | `OutputPath`, `Instance`, `DbLevels`, `CrossDbDeps`, `DbDependsOn`, `Warnings` | `string` (file path) | Writes `_deployment_order.txt` -- a human-readable deployment runbook with phase descriptions and level ordering |

---

## Script Reference

### InteractiveExtract.ps1

**Imports:** `SqlExtractCore.psm1`

Interactive script for single-database or parallel multi-database extraction. Output goes into flat `DbName/ObjectType/` folders.

#### Script-Specific Functions

| Function | Description |
|----------|-------------|
| `Get-ExtractionParameters` | Interactive prompts: instance, auth, trust cert, single/all mode, object type selection (A/R/P/S), body mode (F/E), output path. Returns config hashtable |
| `Start-ParallelExtraction` | Runs `Invoke-DatabaseExtraction` in parallel `Start-Job` blocks (4 concurrent). Each job imports `SqlExtractCore.psm1` and calls the module function |

#### Execution Flow

```
1. Write-Banner
2. Get-ExtractionParameters  --> config hashtable
3. New-ConnectionString
4. Print configuration summary
5. Test-ServerConnection
6. Create output directory
7. IF single DB:
     Invoke-DatabaseExtraction (direct call)
   ELSE (all DBs):
     Invoke-FastQuery for database list
     Start-ParallelExtraction (4 parallel jobs)
8. Write-FinalSummary
```

#### Parallel Job Block

The job script block is ~10 lines:

```powershell
$processDbScript = {
    param($ModulePath, $DbName, $ConnString, $BasePath, $ConfigJson)
    Import-Module $ModulePath -Force
    $cfg = $ConfigJson | ConvertFrom-Json
    $cfgHash = @{}
    $cfg.PSObject.Properties | ForEach-Object { $cfgHash[$_.Name] = $_.Value }
    Invoke-DatabaseExtraction -DbName $DbName -ConnectionString $ConnString `
        -BasePath $BasePath -Config $cfgHash
}
```

Config is serialized as JSON and deserialized inside the job because `Start-Job` runs in a separate process that cannot access the parent's variables.

---

### DBobjectExtract.ps1

**Imports:** `SqlExtractCore.psm1`, `SqlExtractPhased.psm1`, `SqlExtractDependencies.psm1`

Dependency-aware script that discovers all databases, analyzes cross-database references, computes deployment levels, extracts into 3-phase folders, and generates deployment artifacts.

#### Script-Specific Functions

| Function | Description |
|----------|-------------|
| `Get-ExtractionParameters` | Extended prompts: adds D(ependency-aware) mode (default), database exclusion list, manifest export option. In D mode, object types are forced to All |
| `Start-LevelParallelExtraction` | Runs `Invoke-PhasedDatabaseExtraction` level-by-level. All databases in Level 0 complete before Level 1 starts. Within each level, up to 4 parallel jobs |

#### Execution Flow

```
1. Write-Banner
2. Get-ExtractionParameters  --> config hashtable
3. New-ConnectionString
4. Print configuration summary
5. Test-ServerConnection
6. Create output directory
7. IF single DB (S mode):
     Invoke-DatabaseExtraction (flat output, same as interactive script)
   ELSE (D mode):
     a. Initialize-DependencyLog
     b. Discover databases (with exclusion filter)
     c. Get-AllCrossDbDependencies (scan all DBs)
     d. New-DatabaseDependencyGraph
     e. Resolve-DatabaseOrder --> deployment levels
     f. Build depends-on / depended-on-by maps
     g. Write-DependencyReport
     h. Start-LevelParallelExtraction (level-by-level, 4 parallel)
     i. Collect scripts + object counts from results
     j. IF manifest enabled:
          - Detect circular dependencies
          - Export-DeploymentManifest  --> _deployment_manifest.json
          - Export-DeploymentOrder     --> _deployment_order.txt
     k. Print phase summaries
8. Write-FinalSummary
```

#### Parallel Job Block

The job script block is ~12 lines:

```powershell
$processDbScript = {
    param($ModuleBase, $DbName, $ConnString, $BasePath, $ConfigJson)
    Import-Module (Join-Path $ModuleBase "SqlExtractCore.psm1") -Force
    Import-Module (Join-Path $ModuleBase "SqlExtractPhased.psm1") -Force
    $cfg = $ConfigJson | ConvertFrom-Json
    $cfgHash = @{}
    $cfg.PSObject.Properties | ForEach-Object { $cfgHash[$_.Name] = $_.Value }
    Invoke-PhasedDatabaseExtraction -DbName $DbName -ConnectionString $ConnString `
        -BasePath $BasePath -Config $cfgHash
}
```

Note: `SqlExtractDependencies.psm1` is not imported in job blocks because dependency analysis runs in the parent process before jobs start. Jobs only need Core + Phased for extraction.

---

## Output Formats

### Interactive Script (flat structure)

```
OutputPath/
  DatabaseName/
    Schemas/
      0001_dbo..sql
    Types/
      0002_dbo.MyType.sql
    Tables/
      0003_dbo.Customers.sql    (full CREATE TABLE with constraints + indexes)
    ForeignKeys/
      0050_dbo.FK_Orders_Customers.sql
    Views/
      0051_dbo.vw_ActiveCustomers.sql
    Functions/
      0060_dbo.fn_GetTotal.sql
    StoredProcedures/
      0070_dbo.usp_GetOrders.sql
    Triggers/
      0080_dbo.tr_AuditInsert.sql
```

### Dependency-Aware Script (3-phase structure)

```
OutputPath/
  Phase1_Structure/
    DatabaseA/
      Schemas/    0001_dbo..sql
      Types/      0002_dbo.MyType.sql
      Tables/     0003_dbo.Customers.sql   (columns + identity ONLY)
    DatabaseB/
      ...
  Phase2_Constraints/
    DatabaseA/
      PrimaryKeys/         0001_dbo.PK_Customers.sql
      UniqueConstraints/   0005_dbo.UQ_Customers_Email.sql
      DefaultConstraints/  0010_dbo.DF_Customers_Active.sql
      CheckConstraints/    0015_dbo.CK_Customers_Age.sql
      Indexes/             0020_dbo.IX_Customers_Name.sql
      ForeignKeys/         0030_dbo.FK_Orders_Customers.sql  (always last)
    DatabaseB/
      ...
  Phase3_Programmable/
    DatabaseA/
      Views/             0001_dbo.vw_ActiveCustomers.sql
      Functions/         0010_dbo.fn_GetTotal.sql
      StoredProcedures/  0020_dbo.usp_GetOrders.sql
      Triggers/          0030_dbo.tr_AuditInsert.sql
    DatabaseB/
      ...
  _deployment_manifest.json
  _deployment_order.txt
  _dependency_log.txt
```

### Deployment Manifest (`_deployment_manifest.json`)

```json
{
  "generated_at": "2026-02-09T14:30:00",
  "instance": "server\\instance",
  "total_databases": 5,
  "total_scripts": 1234,
  "total_cross_db_dependencies": 12,
  "deployment_order": [
    {
      "step": 1,
      "phase": "Phase1_Structure",
      "description": "Create tables without constraints (Level 0 databases first)",
      "databases": [...]
    },
    { "step": 2, "phase": "Phase2_Constraints", ... },
    { "step": 3, "phase": "Phase3_Programmable", ... }
  ],
  "cross_database_dependencies": [...],
  "database_summary": {
    "DatabaseA": { "level": 0, "depends_on": [], "depended_on_by": ["DatabaseB"], "object_counts": {...} }
  },
  "warnings": [],
  "circular_dependencies": []
}
```

---

## Config Hashtable

Both scripts build a config hashtable from interactive prompts. The keys are:

| Key | Type | Description |
|-----|------|-------------|
| `OriginInstance` | string | SQL Server instance name |
| `AuthMethod` | string | `W` (Windows) or `S` (SQL) |
| `Username` | string | SQL login username (only when `AuthMethod = S`) |
| `Password` | string | SQL login password (only when `AuthMethod = S`) |
| `TrustServerCertificate` | bool | Whether to trust the server certificate |
| `DBExtractionMethod` | string | `S` (single), `A` (all), or `D` (dependency-aware) |
| `DbNameToExtract` | string | Database name (only when `DBExtractionMethod = S`) |
| `ExcludeDatabases` | string[] | Databases to skip (only in D mode) |
| `ExtractSchemas` | bool | Extract schemas |
| `ExtractTypes` | bool | Extract user-defined types |
| `ExtractTables` | bool | Extract tables |
| `ExtractViews` | bool | Extract views |
| `ExtractSPs` | bool | Extract stored procedures |
| `ExtractScalarFn` | bool | Extract scalar functions |
| `ExtractTableFn` | bool | Extract table-valued functions |
| `ExtractTriggers` | bool | Extract triggers |
| `ObjectBody` | string | `F` (full definition), `E` (empty stub), or `N/A` |
| `ExtractedLocalPath` | string | Output directory path |
| `ExportManifest` | bool | Generate deployment manifest (D mode only) |

---

## File Naming Convention

All generated SQL files follow the pattern:

```
NNNN_SchemaName.ObjectName.sql
```

- `NNNN` - 4-digit zero-padded sequence number (global within a database/phase)
- Characters `\ / : * ? " < > |` in object names are replaced with `_`
- Every file is wrapped in `USE [DatabaseName] GO ... GO`
- Files are written as UTF-8 without BOM

---

## How Parallel Jobs Work

PowerShell `Start-Job` runs script blocks in **separate processes**. This means:

1. Functions defined in the parent process are not available
2. Variables from the parent scope are not accessible
3. Modules must be explicitly imported inside each job

The solution:
- Config is serialized to JSON (`ConvertTo-Json`) before job dispatch
- Each job receives the module path(s) as parameters
- Jobs call `Import-Module` to load the required functions
- Jobs deserialize config with `ConvertFrom-Json` and convert to a hashtable
- Jobs call the appropriate extraction function (`Invoke-DatabaseExtraction` or `Invoke-PhasedDatabaseExtraction`)

This is what enables the job blocks to be ~10-12 lines instead of the ~375-584 lines of inlined function copies they replaced.

---

## Security Practices

### Input Validation

Two validation functions in `SqlExtractCore.psm1` guard all entry points:

| Function | Pattern | Rejects | Called By |
|----------|---------|---------|-----------|
| `Assert-SafeDatabaseName` | `'^[\w\s\-\.]+$'`, max 128 chars | `;` `'` `..` `/` `\` | `Invoke-FastQuery`, `Invoke-SqlDDL`, `Initialize-TargetDatabase` |
| `Assert-SafeInstanceName` | `'^[\w\.\\\-]+(,\d+)?$'` | `;` `'` spaces | `New-ConnectionString` |

These prevent connection string injection (appending `Database=$Database;` or `Server=$Instance;`) and path traversal (database names used in `Join-Path`).

### SQL Identifier Safety

- All DDL generators use bracket notation: `[$SchemaName].[$ObjectName]`
- SQL Server catalog queries use `QUOTENAME()` for dynamic identifier construction
- `Get-MockObjectsQuery` escapes single quotes: `$_ -replace "'", "''"`
- `Initialize-TargetDatabase` applies defense-in-depth escaping on the `N'$DbName'` literal

### Credential Handling

- Interactive password input uses `Read-Host -AsSecureString`
- `SqlExtractDependencies.psm1` and `Deploy-SqlExtract.ps1` convert SecureString to plaintext via BSTR with `ZeroFreeBSTR` cleanup in a `try/finally` block
- No credentials are logged to file or console output
- Connection strings with embedded passwords are scoped to function-local variables

### Module Safety

- `Set-StrictMode -Version Latest` enforced in all modules (catches undefined variables and invalid property access)
- `$ErrorActionPreference = 'Stop'` in all modules (makes all errors terminating)
- `#Requires -Version 5.1` in all scripts and modules
- Explicit `FunctionsToExport` lists in `.psd1` manifests (prevents accidental private function exposure)
- All exported functions use `[CmdletBinding()]` (enables `-ErrorAction`, `-Verbose`, `-Debug`)
