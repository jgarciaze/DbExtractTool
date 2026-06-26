# DBobjectExtract.ps1 — Extraction Script Reference

Connects to a SQL Server instance and extracts database object definitions to `.sql`
files, organized for deployment. Supports single-database flat output, full
dependency-aware phased output across multiple databases, and mock environment
generation.

**Location:** `C:\DbExtractTool\Scripts\DBobjectExtract.ps1`

---

## Parameters

| Parameter | Type | Default | Description |
|-----------|------|---------|-------------|
| `-Instance` | string | *(required)* | SQL Server instance name or FQDN. Examples: `SQLPROD01`, `server.domain.com`, `server\INSTANCE` |
| `-AuthMethod` | W / S | `W` | Authentication method. `W` = Windows (current user). `S` = SQL Server (requires `-Username` and `-Password`) |
| `-Username` | string | — | SQL login username. Required when `-AuthMethod S` |
| `-Password` | string | — | SQL login password. Required when `-AuthMethod S` |
| `-TrustCert` | Y / N | `Y` | Trust the server SSL certificate. Use `Y` for dev/internal, `N` for production |
| `-Mode` | E / D | `E` | Script mode. `E` = Extraction (write `.sql` files). `D` = Dependency Analysis only (reports, no files) |
| `-AnalysisDatabases` | string | *(all)* | Comma-separated database names for `-Mode D` analysis. Leave blank to analyze all databases |
| `-ExtractionMethod` | D / S / M | `D` | Extraction strategy — see [Extraction Methods](#extraction-methods) below |
| `-Database` | string | — | Target database name. Required when `-ExtractionMethod S` or `M` |
| `-ExcludeDatabases` | string | — | Comma-separated list of databases to skip. Used with `-ExtractionMethod D` |
| `-ObjectTypes` | A / R / P / S | `R` | Which object categories to extract — see [Object Types](#object-types) below. Forced to `A` in D and M modes |
| `-ObjectTypeSelection` | string | — | Comma-separated numbers `1`–`8` when `-ObjectTypes S`. E.g. `3,4,5` |
| `-ObjectBody` | F / E | `E` | `F` = Full definitions (for deployment). `E` = Empty stubs (schema reference). Ignored in D and M modes |
| `-OutputPath` | string | *(required)* | Root folder to write extracted files into. Created if it does not exist |
| `-ExportManifest` | Y / N | `Y` | Generate `_deployment_manifest.json`. Only applies to `-ExtractionMethod D`. Required for `Deploy-SqlExtract.ps1` phased deployment |
| `-Help` | switch | — | Display help and exit |

---

## Extraction Methods

### S — Single Database

Extracts one database to a flat folder structure. No dependency analysis. No manifest.

**Use when:** You need to extract or update one database in isolation.

**Output structure:**
```
OutputPath/
└── DatabaseName/
    ├── Schemas/
    ├── Types/
    ├── Tables/
    ├── PrimaryKeys/
    ├── UniqueConstraints/
    ├── DefaultConstraints/
    ├── CheckConstraints/
    ├── Indexes/
    ├── ForeignKeys/
    ├── Views/
    ├── Functions/
    ├── StoredProcedures/
    └── Triggers/
```

Each file is numbered sequentially: `0001_dbo.MyTable.sql`, `0002_dbo.OtherTable.sql`, ...

---

### D — Dependency-Aware (All Databases)

Extracts all databases from the instance. Analyzes cross-database dependencies to
determine deployment order. Produces a 3-phase folder structure and a deployment
manifest.

**Use when:** Migrating or syncing multiple databases that reference each other.

**Process:**
1. Discovers all databases on the instance (excluding system DBs and any `-ExcludeDatabases` list)
2. Scans cross-database object references (views, SPs, functions that call objects in other DBs)
3. Builds a dependency graph and computes a topological deployment order (Level 0 = no deps, Level 1 = depends on Level 0, etc.)
4. Extracts each database into 3 phase folders in parallel (up to 4 concurrent jobs per level)
5. Exports `_deployment_manifest.json` and `_deployment_order.txt`

**Output structure:**
```
OutputPath/
├── Phase1_Structure/
│   ├── Database1/          ← schemas, types, tables (no constraints)
│   └── Database2/
├── Phase2_Constraints/
│   ├── Database1/          ← PKs, UQs, defaults, checks, indexes, FKs
│   └── Database2/
├── Phase3_Programmable/
│   ├── Database1/          ← views, functions, stored procedures, triggers
│   └── Database2/
├── _deployment_manifest.json
├── _deployment_order.txt
└── _dependency_log.txt
```

**ObjectTypes is forced to A (All)** in D mode — phased deployment requires every object type.

**ObjectBody is forced to F (Full)** in D mode — stubs cannot be deployed.

---

### M — Mock Single Database

Extracts one database with full phased output, then generates compilable stub
definitions for all other databases it references. Produces a single runnable SQL
script that can execute without access to the other databases.

**Use when:** A developer needs a local copy of one database that compiles cleanly
despite referencing objects in databases they don't have access to.

**Output:** Same 3-phase folder structure as D mode, plus a `_mock_environment.sql`
single-file script.

---

## Object Types

| Flag | Name | Includes |
|------|------|---------|
| `A` | All | Schemas, types, tables, views, stored procedures, scalar functions, table functions, triggers |
| `R` | Relational | Schemas, types, tables, views only — no programmable objects |
| `P` | Programmable | Stored procedures, scalar functions, table functions, triggers only |
| `S` | Specify | Custom selection via `-ObjectTypeSelection` |

**Selection numbers for `-ObjectTypeSelection`:**

| Number | Object Type |
|--------|------------|
| 1 | Schemas |
| 2 | User-Defined Types |
| 3 | Tables |
| 4 | Views |
| 5 | Stored Procedures |
| 6 | Scalar Functions |
| 7 | Table Functions |
| 8 | Triggers |

**Object Types × ObjectBody interaction:**

| ExtractionMethod | ObjectTypes | ObjectBody | Result |
|-----------------|-------------|------------|--------|
| S | A / R / P / S | F | Full DDL — use for deployment |
| S | A / R / P / S | E | Empty stubs — use for schema reference only |
| S | R | (any) | ObjectBody skipped — no programmable objects selected |
| D | (forced A) | (forced F) | Full DDL, all objects — required for phased deployment |
| M | (forced A) | (forced F) | Full DDL for primary DB + compilable stubs for cross-DB refs |

---

## Object Body

| Flag | Meaning | When to use |
|------|---------|-------------|
| `F` | Full — complete object definition with all SQL code | Any time you plan to deploy the output |
| `E` | Empty — signature/parameter list only, body replaced with stub | Schema documentation, dependency mapping |

---

## Authentication

| Method | Flag | Requires | When to use |
|--------|------|----------|-------------|
| Windows | `-AuthMethod W` | Current user must have SQL access | Domain environments where the running user has SQL Server access |
| SQL Server | `-AuthMethod S` | `-Username` and `-Password` | CI/CD pipelines, cross-domain, SQL-auth only servers |

---

## Output Files

| File | Mode | Description |
|------|------|-------------|
| `{OutputPath}/{DB}/{ObjectType}/*.sql` | S | Individual object scripts, numbered sequentially |
| `{OutputPath}/Phase1_Structure/{DB}/*.sql` | D, M | Table and schema scripts |
| `{OutputPath}/Phase2_Constraints/{DB}/*.sql` | D, M | Constraint and index scripts |
| `{OutputPath}/Phase3_Programmable/{DB}/*.sql` | D, M | Views, SPs, functions, triggers |
| `{OutputPath}/_deployment_manifest.json` | D, M | Machine-readable deployment plan (required by Deploy-SqlExtract.ps1) |
| `{OutputPath}/_deployment_order.txt` | D, M | Human-readable deployment order |
| `{OutputPath}/_dependency_log.txt` | D, M | Extraction log with dependency analysis details |
| `{OutputPath}/_mock_environment.sql` | M | Single runnable script with stubs for cross-DB references |

---

## Interactive vs Non-Interactive

The script can run fully interactively (no parameters — wizard prompts for everything)
or fully non-interactively (all parameters on the command line — no prompts).

**Non-interactive:** All required parameters passed on the command line. The script
proceeds directly to the Configuration Summary and starts extraction with no user input.

**Interactive:** Run without parameters (or omit specific ones) and the script presents
a step-by-step wizard. Omitted parameters are prompted; provided parameters are used
as-is and not re-prompted.

> **Important:** Always run as a single-line command to avoid PowerShell backtick
> line-continuation issues. See the [Happy Path Guide](../HappyPath-DeveloperGuide)
> for copy-paste ready commands.

---

## Mode D — Dependency Analysis Only

When `-Mode D` is specified (instead of the default `E`), the script performs
dependency analysis and generates reports without writing any `.sql` files.

**Use when:** You want to understand cross-database dependencies before deciding
what to extract, or to generate a dependency graph for documentation.

**Output:** One report file per analyzed database in the output path.

---

## Example Commands

See the [Happy Path Developer Guide](../HappyPath-DeveloperGuide) for complete
copy-paste ready commands for every scenario.

```powershell
# Show help
.\DBobjectExtract.ps1 -Help

# Single database, full DDL (Windows Auth)
Set-Location "C:\DbExtractTool\Scripts"
.\DBobjectExtract.ps1 -Instance "SQLPROD01" -ExtractionMethod S -Database "AppDB" -ObjectTypes A -ObjectBody F -OutputPath "C:\Extract\AppDB" -AuthMethod W -TrustCert Y

# All databases, phased output, manifest (Windows Auth)
.\DBobjectExtract.ps1 -Instance "SQLPROD01" -ExtractionMethod D -ExportManifest Y -OutputPath "C:\Extract\AllDbs" -AuthMethod W -TrustCert Y

# All databases, skip specific databases
.\DBobjectExtract.ps1 -Instance "SQLPROD01" -ExtractionMethod D -ExcludeDatabases "master,model,msdb,tempdb" -ExportManifest Y -OutputPath "C:\Extract\AllDbs" -AuthMethod W -TrustCert Y
```
