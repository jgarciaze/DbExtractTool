# DbExtractTool — Happy Path Developer Guide

Step-by-step scenarios for developers using `DBobjectExtract.ps1` and
`Deploy-SqlExtract.ps1`. Each scenario includes a ready-to-use command prompt,
expected output, and a verification step.

**All commands are single-line** — copy the entire line and paste into a native
`powershell.exe` or `pwsh.exe` terminal.

---

## Before You Start

### Prerequisites

- PowerShell 5.1 or later (native `powershell.exe` or `pwsh.exe`)
- Network access to the source SQL Server (VPN if required)
- Network access to the target SQL Server
- SQL Server login with sufficient permissions on both instances

### Placeholder Convention

| Placeholder | Replace with |
|-------------|-------------|
| `<SOURCE_SERVER>` | FQDN or name of the server you extract FROM |
| `<TARGET_SERVER>` | FQDN or name of the server you deploy INTO |
| `<DB_NAME>` | Name of one database |
| `<DB_LIST>` | Comma-separated database names, e.g. `"AppDB,ReportDB"` |
| `<EXTRACT_FOLDER>` | Local path for extraction output, e.g. `C:\Extract\Output` |
| `<SQL_USER>` | SQL Server login username |
| `<SQL_PASS>` | SQL Server login password |

### Script Location

All commands assume you `Set-Location` to the Scripts folder first, which is
included in every prompt below.

---

## Extraction Scenarios (DBobjectExtract.ps1)

---

### E1 — Extract ONE Database — Schema Only (Tables + Views, No Code)

**Goal:** Get a snapshot of a database's relational structure (schemas, types,
tables, views) without stored procedures, functions, or triggers.

**When to use:** Schema documentation, pre-migration inventory, or when you only
need the structural DDL without programmable objects.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod S -Database "<DB_NAME>" -ObjectTypes R -OutputPath "<EXTRACT_FOLDER>" -AuthMethod W -TrustCert Y
```

**With SQL auth:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod S -Database "<DB_NAME>" -ObjectTypes R -OutputPath "<EXTRACT_FOLDER>" -AuthMethod S -Username "<SQL_USER>" -Password "<SQL_PASS>" -TrustCert Y
```

**Expected output:**
```
--- Configuration Summary ---
  DB Mode:      Single (<DB_NAME>)
  Object Types: Schemas, Types, Tables, Views
  Object Body:  N/A

--- Extracting: <DB_NAME> ---
  NNN objects in X.XXs
    Schemas : N
    Tables  : N
    Views   : N

EXTRACTION COMPLETE
```

**Verify:**
```powershell
(Get-ChildItem "<EXTRACT_FOLDER>" -Recurse -Filter *.sql).Count   # expect > 0
Get-ChildItem "<EXTRACT_FOLDER>\<DB_NAME>"                         # should show object-type folders
```

---

### E2 — Extract ONE Database — Full DDL for Deployment

**Goal:** Extract a complete, deployable copy of one database — all object types
with full SQL definitions.

**When to use:** Deploying one database to a new environment, syncing a dev database
to a test server, or creating a deployable backup of a single database.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod S -Database "<DB_NAME>" -ObjectTypes A -ObjectBody F -OutputPath "<EXTRACT_FOLDER>" -AuthMethod W -TrustCert Y
```

**With SQL auth:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod S -Database "<DB_NAME>" -ObjectTypes A -ObjectBody F -OutputPath "<EXTRACT_FOLDER>" -AuthMethod S -Username "<SQL_USER>" -Password "<SQL_PASS>" -TrustCert Y
```

**Expected output:**
```
--- Configuration Summary ---
  DB Mode:      Single (<DB_NAME>)
  Object Types: Schemas, Types, Tables, Views, SPs, ScalarFn, TableFn, Triggers
  Object Body:  F

--- Extracting: <DB_NAME> ---
  NNN objects in X.XXs
    Functions        : N
    Schemas          : N
    StoredProcedures : N
    Tables           : N
    Triggers         : N
    Views            : N

EXTRACTION COMPLETE
```

**Verify:**
```powershell
(Get-ChildItem "<EXTRACT_FOLDER>" -Recurse -Filter *.sql).Count
Get-ChildItem "<EXTRACT_FOLDER>\<DB_NAME>\StoredProcedures" | Measure-Object   # expect SPs present
```

---

### E3 — Extract ONE Database — Programmable Objects Only (Re-deploy SPs/Functions)

**Goal:** Extract only the stored procedures, functions, and triggers from one
database — useful for pushing code changes without touching the schema.

**When to use:** You updated stored procedures or functions on the source and need
to re-deploy just the code layer to the target, without re-running the full schema.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod S -Database "<DB_NAME>" -ObjectTypes P -ObjectBody F -OutputPath "<EXTRACT_FOLDER>" -AuthMethod W -TrustCert Y
```

**Expected output:**
```
--- Configuration Summary ---
  Object Types: SPs, ScalarFn, TableFn, Triggers
  Object Body:  F

--- Extracting: <DB_NAME> ---
  NNN objects in X.XXs
    Functions        : N
    StoredProcedures : N
    Triggers         : N
```

**Verify:**
```powershell
# Should only contain programmable object folders — no Tables, Schemas
Get-ChildItem "<EXTRACT_FOLDER>\<DB_NAME>"
```

---

### E4 — Extract ALL Databases — Phased Output + Manifest (Full Migration)

**Goal:** Extract every database from an instance in dependency-aware order,
producing a phased 3-folder output and a deployment manifest that preserves
cross-database deployment order.

**When to use:** Full instance migration, environment clone, or any scenario where
multiple databases reference each other and deployment order matters.

> This run takes longer than single-database extraction (parallel jobs, one per
> dependency level). Expect several minutes for large instances.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod D -ObjectBody F -ExportManifest Y -OutputPath "<EXTRACT_FOLDER>" -AuthMethod W -TrustCert Y
```

**Expected output:**
```
--- Configuration Summary ---
  DB Mode:      Dependency-aware (all DBs, 3-phase)
  Object Types: Schemas, Types, Tables, Views, SPs, ScalarFn, TableFn, Triggers
  Object Body:  F
  Manifest:     Yes

--- Analyzing Cross-Database Dependencies ---
--- Resolving Database Deployment Order ---
  Level 0: DB1, DB2, DB3
  Level 1: DB4, DB5
  Level 2: DB6

--- Extracting Level 0 databases ---
  === DB1, DB2, DB3 (parallel) ===
...

--- Exporting Deployment Manifest ---
  Manifest: <EXTRACT_FOLDER>\_deployment_manifest.json

EXTRACTION COMPLETE
  Total Objects: NNNN
```

**Verify:**
```powershell
(Get-ChildItem "<EXTRACT_FOLDER>" -Recurse -Filter *.sql).Count
Test-Path "<EXTRACT_FOLDER>\_deployment_manifest.json"             # must be True
Test-Path "<EXTRACT_FOLDER>\Phase1_Structure"                      # must be True
```

---

### E5 — Extract ALL Databases — Excluding Specific Databases

**Goal:** Same as E4 but skip specific databases (large databases, system databases,
or databases irrelevant to this deployment).

**When to use:** When some databases are too large to extract in a single run, or
when only a subset of the instance needs to be migrated.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod D -ObjectBody F -ExportManifest Y -ExcludeDatabases "master,model,msdb,tempdb,<LARGE_DB>" -OutputPath "<EXTRACT_FOLDER>" -AuthMethod W -TrustCert Y
```

**Tip:** Replace `<LARGE_DB>` with any comma-separated database names to exclude.

**Verify:**
```powershell
# Confirm excluded databases are not in the output
Get-ChildItem "<EXTRACT_FOLDER>\Phase1_Structure"   # should not contain excluded DB names
Test-Path "<EXTRACT_FOLDER>\_deployment_manifest.json"
```

---

### E6 — Dependency Analysis Only (No File Extraction)

**Goal:** Generate cross-database dependency reports without extracting any `.sql`
files. Understand which databases depend on which before deciding what to extract.

**When to use:** Pre-migration planning. Run this first to understand the dependency
graph, then decide what to include/exclude in the full extraction.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode D -OutputPath "<EXTRACT_FOLDER>" -AuthMethod W -TrustCert Y
```

**Specific databases only:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode D -AnalysisDatabases "<DB_LIST>" -OutputPath "<EXTRACT_FOLDER>" -AuthMethod W -TrustCert Y
```

**Expected output:**
```
--- Dependency Analysis Mode ---
  Analyzing [DB1]...
  Report: <EXTRACT_FOLDER>\DB1_dependency_report.txt
  Analyzing [DB2]...
  Report: <EXTRACT_FOLDER>\DB2_dependency_report.txt
...
  Dependency analysis complete.
```

**Verify:**
```powershell
Get-ChildItem "<EXTRACT_FOLDER>" -Filter *.txt   # dependency report files
# No .sql files should exist — analysis only
(Get-ChildItem "<EXTRACT_FOLDER>" -Filter *.sql).Count   # expect 0
```

---

### E7 — Mock Environment (Single DB + Stubs for Cross-DB References)

**Goal:** Extract one database with full definitions, plus generate compilable stub
objects for every external database it references. Produces a single runnable SQL
script that can deploy to a clean server without access to the other databases.

**When to use:** Developer workstation setup where you need one database to compile
and run cleanly in isolation, without deploying the entire instance.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod M -Database "<DB_NAME>" -OutputPath "<EXTRACT_FOLDER>" -AuthMethod W -TrustCert Y
```

**Expected output:**
```
--- Extracting: <DB_NAME> (Full) ---
--- Analyzing Cross-Database Dependencies ---
--- Generating Dependency Analysis Report ---
--- Exporting Deployment Manifest ---
--- Generating Mock Environment Script ---
  Mock script: <EXTRACT_FOLDER>\_mock_environment.sql

Done. All outputs in: <EXTRACT_FOLDER>
```

**Verify:**
```powershell
Test-Path "<EXTRACT_FOLDER>\_mock_environment.sql"   # single runnable script
Test-Path "<EXTRACT_FOLDER>\Phase1_Structure"
```

---

## Deployment Scenarios (Deploy-SqlExtract.ps1)

---

### D1 — Dry Run — Verify Plan Before Touching Target (Flat Source)

**Goal:** Simulate a full flat-mode deployment and see exactly what would run,
without executing any SQL against the target server.

**When to use:** Always run a dry run first when deploying to a new or shared
environment. Confirms the correct databases and scripts will be deployed.

**Prerequisite:** Run extraction scenario E1, E2, or E3 first to populate
`<EXTRACT_FOLDER>`.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest N -DeployScope A -AuthMethod W -TrustCert Y -DryRun
```

**Expected output:**
```
--- Configuration Summary ---
  Source Mode:  Flat
  Deploy Scope: All databases
  Dry Run:      YES — no SQL will be executed

--- Testing Connection ---
  Connection OK

[DRYRUN] Would create database: <DB_NAME>
[DRYRUN] Phase1_Structure/<DB_NAME>/Schemas/0001_dbo.sql
[DRYRUN] Phase1_Structure/<DB_NAME>/Tables/0002_MyTable.sql
...

DEPLOYMENT COMPLETE (DRY RUN)
  Total scripts: NNN
```

**Verify:**
```powershell
# Log file shows DRYRUN prefix on every entry
Select-String -Path "<EXTRACT_FOLDER>\_deploy_log.txt" -Pattern "DRYRUN" | Measure-Object
# No databases should have been created on target
```

---

### D2 — Dry Run — Verify Plan Before Touching Target (Phased Source)

**Goal:** Simulate a full manifest-driven deployment and verify phase ordering
before executing.

**Prerequisite:** Run extraction scenario E4 or E5 first. `_deployment_manifest.json`
must exist in `<EXTRACT_FOLDER>`.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest Y -DeployScope A -AuthMethod W -TrustCert Y -DryRun
```

**Verify:**
```powershell
Test-Path "<EXTRACT_FOLDER>\_deploy_log.txt"
Select-String -Path "<EXTRACT_FOLDER>\_deploy_log.txt" -Pattern "DRYRUN" | Measure-Object
```

---

### D3 — Deploy ONE Database — Flat Source (Windows Auth)

**Goal:** Deploy one database from flat extraction output to the target server.

**Prerequisite:** Run extraction scenario E2 first.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest N -DeployScope S -Database "<DB_NAME>" -AuthMethod W -TrustCert Y
```

**Expected output:**
```
--- Deploying: <DB_NAME> ---
  Schemas/0001_dbo.sql - OK
  Tables/0002_MyTable.sql - OK
  ...
  StoredProcedures/0010_dbo.MyProc.sql - OK

DEPLOYMENT COMPLETE
  Total scripts: NNN  Succeeded: NNN  Failed: 0
```

**Verify:**
```powershell
# Check deploy log for any FAILED entries
Select-String -Path "<EXTRACT_FOLDER>\_deploy_log.txt" -Pattern "FAILED"
# Check deploy summary
Get-Content "<EXTRACT_FOLDER>\_deploy_summary.txt" | Select-Object -First 20
```

---

### D4 — Deploy ONE Database — Phased Source (Manifest-Driven)

**Goal:** Deploy one database from phased extraction output, respecting manifest
ordering.

**Prerequisite:** Run extraction scenario E4 or E5 first. `Phase1_Structure/` and
`_deployment_manifest.json` must exist.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest Y -DeployScope S -Database "<DB_NAME>" -AuthMethod W -TrustCert Y
```

**Expected output:**
```
--- Step 1 : Phase1_Structure ---
  Phase1_Structure/<DB_NAME>/Schemas/0001_dbo.sql - OK
  Phase1_Structure/<DB_NAME>/Tables/0002_MyTable.sql - OK
  ...
--- Step 2 : Phase2_Constraints ---
  ...
--- Step 3 : Phase3_Programmable ---
  ...

DEPLOYMENT COMPLETE
  Total scripts: NNN  Succeeded: NNN  Failed: 0
```

**Verify:**
```powershell
Select-String -Path "<EXTRACT_FOLDER>\_deploy_log.txt" -Pattern "FAILED"
Get-Content "<EXTRACT_FOLDER>\_deploy_summary.txt" | Select-Object -First 20
```

---

### D5 — Deploy a Named List of Databases — Phased Source

**Goal:** Deploy a specific subset of databases from phased extraction output.
Useful when you want to deploy only part of the instance.

**Prerequisite:** Run extraction scenario E4 or E5. All databases in `<DB_LIST>`
must be present in `Phase1_Structure/`.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest Y -DeployScope L -Databases "<DB_LIST>" -AuthMethod W -TrustCert Y
```

**Example** (`-Databases "AppDB,ReportDB,SharedDB"`):
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest Y -DeployScope L -Databases "AppDB,ReportDB,SharedDB" -AuthMethod W -TrustCert Y
```

**Verify:**
```powershell
Select-String -Path "<EXTRACT_FOLDER>\_deploy_log.txt" -Pattern "FAILED"
```

---

### D6 — Deploy ALL Databases — Flat Source

**Goal:** Deploy every database from flat extraction output to the target server.

**Prerequisite:** Run extraction scenario E2 targeting all databases you need
(multiple single-DB extractions into one output folder), OR use a flat E2 run
covering the full set.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest N -DeployScope A -AuthMethod W -TrustCert Y
```

**Verify:**
```powershell
Get-Content "<EXTRACT_FOLDER>\_deploy_summary.txt" | Select-Object -First 30
Select-String -Path "<EXTRACT_FOLDER>\_deploy_log.txt" -Pattern "FAILED" | Measure-Object
```

---

### D7 — Deploy ALL Databases — Phased Source, Manifest-Driven

**Goal:** Deploy the full instance from phased extraction output in dependency order.
This is the primary scenario for full environment migrations.

**Prerequisite:** Run extraction scenario E4 or E5. `_deployment_manifest.json` must exist.

> Always run D2 (Dry Run) before this scenario on a new environment.

**Command:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest Y -DeployScope A -AuthMethod W -TrustCert Y
```

**Expected output:**
```
--- Step 1 : Phase1_Structure ---
  Deploying Level 0 databases: DB1, DB2, DB3
  ...
--- Step 2 : Phase2_Constraints ---
  ...
--- Step 3 : Phase3_Programmable ---
  ...

DEPLOYMENT COMPLETE
  Total scripts: NNNN
  Succeeded:     NNNN
  Failed:        N
  Databases processed: NN
  Duration: N.NN minutes
```

**Verify:**
```powershell
$summary = Get-Content "<EXTRACT_FOLDER>\_deploy_summary.txt"
$summary | Select-Object -First 30
# Check for unexpected error categories (linked server failures are expected on non-production targets)
Select-String -Path "<EXTRACT_FOLDER>\_deploy_log.txt" -Pattern "FAILED" | Where-Object { $_ -notmatch "linked server|OLE DB|sys.servers" }
```

---

### D8 — Deploy with SQL Server Authentication

**Goal:** Same as any deployment scenario above but using SQL Server authentication
instead of Windows authentication.

**When to use:** CI/CD pipelines, cross-domain deployments, or environments that do
not support Windows Integrated Authentication.

**Add these flags to any deployment command:**
```
-AuthMethod S -Username "<SQL_USER>" -Password "<SQL_PASS>"
```

**Full example (D7 with SQL auth):**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "<EXTRACT_FOLDER>" -UseManifest Y -DeployScope A -AuthMethod S -Username "<SQL_USER>" -Password "<SQL_PASS>" -TrustCert Y
```

---

## Full Workflow — End to End

The most common complete workflow (full instance migration):

**Step 1 — Extract all databases with manifest:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\DBobjectExtract.ps1 -Instance "<SOURCE_SERVER>" -Mode E -ExtractionMethod D -ObjectBody F -ExportManifest Y -ExcludeDatabases "master,model,msdb,tempdb" -OutputPath "C:\Extract\Migration" -AuthMethod W -TrustCert Y
```

**Step 2 — Dry run on target:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "C:\Extract\Migration" -UseManifest Y -DeployScope A -AuthMethod W -TrustCert Y -DryRun
```

**Step 3 — Review dry run log:**
```powershell
Get-Content "C:\Extract\Migration\_deploy_log.txt" | Select-String "ERROR|FAILED|WARNING"
```

**Step 4 — Deploy:**
```powershell
Set-Location "C:\DbExtractTool\Scripts"; .\Deploy-SqlExtract.ps1 -Instance "<TARGET_SERVER>" -SourcePath "C:\Extract\Migration" -UseManifest Y -DeployScope A -AuthMethod W -TrustCert Y
```

**Step 5 — Review results:**
```powershell
Get-Content "C:\Extract\Migration\_deploy_summary.txt"
```

---

## Troubleshooting

| Symptom | Likely Cause | Action |
|---------|-------------|--------|
| Script enters interactive mode (asks for flags) | Running from Git Bash, WSL, or cmd.exe instead of PowerShell | Open a native `powershell.exe` window and re-run |
| `Cannot find _deployment_manifest.json` | Phased source detected but no manifest | Re-run extraction with `-ExportManifest Y` |
| `Phase1_Structure folder not found` | Wrong `-SourcePath` | Check path; flat source must be used with `-UseManifest N` |
| Linked server errors in deploy log | Linked server not configured on target | Expected on dev targets — not an extraction tool bug |
| `Object already exists` | Database already deployed to target | Drop target database first, then re-run |
| `Invalid column name` in SP deploy | Source SP references a dropped column | Application code debt — SP must be updated on source |
| `PropertyNotFoundStrict` | Old script cache | Start a new PowerShell session and re-run |
