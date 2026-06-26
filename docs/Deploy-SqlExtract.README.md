# Deploy-SqlExtract.ps1

Deployment orchestrator that reads the output produced by the extraction scripts (`InteractiveExtract.ps1` or `DBobjectExtract.ps1`) and applies all `.sql` files to a target SQL Server instance.

## Prerequisites

- PowerShell 5.1 or later
- Network access to the target SQL Server instance
- Sufficient permissions on the target instance to create databases and execute DDL
- The `Modules\SqlExtractCore.psm1` module must be present alongside the script (it is imported automatically)

## How to Run

Open a PowerShell prompt and execute:

```powershell
.\Deploy-SqlExtract.ps1
```

The script is fully interactive. It will prompt for five inputs:

```
Target SQL Server Instance (e.g. server\instance): DEVSERVER\SQL2019
Authentication - [W]indows / S(QL): W
Trust Server Certificate? [Y] / N: Y
Path to extracted output folder: C:\Extractions\2026-02-09_Full
Dry run? Y / [N]: N
```

| Prompt | Default | Description |
|--------|---------|-------------|
| Target instance | *(required)* | The SQL Server to deploy against (e.g. `localhost`, `server\instance`) |
| Authentication | **W** (Windows) | `W` for Windows/Integrated, `S` for SQL auth (will ask for user/password) |
| Trust certificate | **Y** | Set `TrustServerCertificate=True` on the connection |
| Source path | *(required)* | Root folder of the extraction output |
| Dry run | **N** | `Y` to preview what would execute without touching the server |

## Deployment Modes

The script auto-detects which mode to use based on the source folder contents.

### Manifest Mode (D-mode / phased output)

Used when the source folder contains `_deployment_manifest.json` (produced by `DBobjectExtract.ps1`).

The manifest defines three deployment phases with cross-database dependency levels:

1. **Phase1_Structure** -- Schemas, types, tables (no constraints)
2. **Phase2_Constraints** -- Primary keys, unique, defaults, checks, indexes, foreign keys
3. **Phase3_Programmable** -- Views, functions, stored procedures, triggers

Within each phase, databases are processed in dependency-level order (Level 0 first, then Level 1, etc.).

### Flat Mode (S/A-mode output)

Used when no manifest exists. The script scans for database-named subfolders and applies scripts in a fixed subfolder order:

```
Schemas -> Types -> Tables -> PrimaryKeys -> UniqueConstraints ->
DefaultConstraints -> CheckConstraints -> Indexes -> ForeignKeys ->
Views -> Functions -> StoredProcedures -> Triggers
```

Database folders are processed alphabetically (no cross-DB dependency information is available in this mode).

## Dry Run

When dry run is selected, the script does **not** connect to SQL Server, create databases, or execute any scripts. It walks the entire output structure and prints what it would do:

```
[DRY RUN] Would create database [SalesDB] if it does not exist
[DRY RUN] Would execute: Phase1_Structure/SalesDB/Schemas/0001_dbo..sql
[DRY RUN] Would execute: Phase1_Structure/SalesDB/Tables/0002_dbo.Customers.sql
...
```

This is useful for verifying that the extraction output is correct and the execution order looks right before running against a real instance.

## Database Auto-Creation

Before executing any scripts for a given database, the script checks `sys.databases` on the target instance. If the database does not exist, it runs `CREATE DATABASE [DbName]` automatically. No manual pre-creation is needed.

## Error Handling

The script uses a **log-and-continue** strategy. If a script fails:

- The error is printed to the console in red
- The error is written to the deploy log with the full message
- The failure counter increments
- Execution continues with the next script

This gives you a complete picture of all failures in a single run.

## Output Log

Every run produces `_deploy_log.txt` in the source folder with timestamped entries:

```
=== Deployment Log ===
Target: DEVSERVER\SQL2019
Started: 2026-02-09 14:30:00
Mode: Manifest (phased)
==========================================

[14:30:01] Created database [SalesDB]
[14:30:01] Phase1_Structure/SalesDB/Schemas/0001_dbo..sql - OK
[14:30:01] Phase1_Structure/SalesDB/Tables/0002_dbo.Customers.sql - OK
[14:30:02] Phase2_Constraints/SalesDB/PrimaryKeys/0001_dbo.PK_Customers.sql - FAILED
           Error: Column 'xyz' has invalid data type
[14:30:02] Phase2_Constraints/SalesDB/ForeignKeys/0003_dbo.FK_Orders_Customers.sql - OK

=== Summary ===
Total scripts: 234
Succeeded: 233
Failed: 1
Databases processed: 2
Duration: 0.45 minutes
```

## SQL Execution Details

Each `.sql` file is processed as follows:

1. File content is read
2. `USE [...]` lines are stripped (the script connects to the correct database directly)
3. `GO` batch separators are stripped and the content is split into individual batches
4. Each batch is executed via `System.Data.SqlClient.SqlConnection` / `ExecuteNonQuery`

No dependency on `sqlcmd` or any external tool is required.

## Examples

### Example 1 -- Deploy phased extraction with Windows auth

```powershell
.\Deploy-SqlExtract.ps1
# Prompts:
#   Target: DEVSERVER\SQL2019
#   Auth:   W
#   Trust:  Y
#   Path:   C:\Extractions\2026-02-09_DMode
#   Dry:    N
```

### Example 2 -- Dry run against flat extraction output

```powershell
.\Deploy-SqlExtract.ps1
# Prompts:
#   Target: localhost
#   Auth:   W
#   Trust:  Y
#   Path:   C:\Extractions\2026-02-09_SingleDB
#   Dry:    Y
```

### Example 3 -- SQL Authentication

```powershell
.\Deploy-SqlExtract.ps1
# Prompts:
#   Target: PRODSERVER\MSSQL
#   Auth:   S
#   User:   deploy_user
#   Pass:   ********
#   Trust:  N
#   Path:   C:\Extractions\2026-02-09_Full
#   Dry:    N
```

## Functions Reference

| Function | Description |
|----------|-------------|
| `Get-DeployParameters` | Interactive prompts; returns config hashtable |
| `Invoke-SqlDDL` | Reads `.sql` file or raw SQL, strips USE/GO, executes batches via ADO.NET |
| `Ensure-DatabaseExists` | Checks `sys.databases`, runs `CREATE DATABASE` if missing |
| `Write-DeployLog` | Appends a timestamped line to `_deploy_log.txt` |
| `Initialize-DeployLog` | Creates the log file with header |
| `Deploy-FromManifest` | Manifest-mode deployment (reads `_deployment_manifest.json`) |
| `Deploy-FromFlatOutput` | Flat-mode deployment (scans folder structure) |

## File Layout

```
DbExtractTool/
  Deploy-SqlExtract.ps1           <-- this script
  Deploy-SqlExtract.README.md     <-- this file
  Modules/
    SqlExtractCore.psm1           <-- shared module (required)
    SqlExtractPhased.psm1         <-- used by extraction, not by deploy
    SqlExtractDependencies.psm1   <-- used by extraction, not by deploy
```
