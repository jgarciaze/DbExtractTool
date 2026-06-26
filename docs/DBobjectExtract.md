# DBobjectExtract.ps1 — User Guide

## What it does

Extracts SQL Server database objects (tables, views, stored procedures, functions,
triggers, indexes, constraints) to deployment-ready SQL script files.
Supports three extraction modes, cross-database dependency analysis,
and mock environment generation.

---

## Prerequisites

- Windows PowerShell 5.1 or later
- SQL Server connectivity (Windows or SQL Server authentication)
- Read access to target databases and `sys.*` catalog views
- No write access required on source server

---

## Usage

```powershell
.\Scripts\DBobjectExtract.ps1 [parameters]
.\Scripts\DBobjectExtract.ps1          # interactive — all prompts appear
.\Scripts\DBobjectExtract.ps1 -Help    # show parameter reference
```

---

## Script Mode (-Mode)

| Value | Behavior |
|---|---|
| `E` *(default)* | **Extraction** — extracts database objects to files ready for deployment |
| `D` | **Dependency Analysis** — generates cross-DB dependency reports without extracting objects |

Use `-Mode D` first to understand cross-database dependencies before deciding what to extract.

---

## Extraction Method (-ExtractionMethod)

| Value | When to use |
|---|---|
| `D` *(default)* | **Dependency-aware** — extracts all databases, detects cross-DB references, produces 3-phase output (`Phase1_Structure` / `Phase2_Constraints` / `Phase3_Programmable`) and a `_deployment_manifest.json`. Best for full environment migrations where deployment order matters. |
| `S` | **Single database** — extracts one database only. Flat file output, no manifest. Best for quick isolated exports. |
| `M` | **Mock** — extracts one database with full object bodies, and generates compilable empty stubs (parameter signatures + empty bodies) for all referenced cross-DB databases. Produces a single runnable SQL script. Best for creating dev/test environments without access to all production databases. |

---

## Object Types (-ObjectTypes)

| Value | What is extracted |
|---|---|
| `R` *(default)* | Schemas, user-defined types, tables, views |
| `A` | All: schemas, types, tables, views, stored procedures, scalar functions, table functions, triggers |
| `P` | Programmable only: stored procedures, scalar functions, table functions, triggers |
| `S` | Custom: choose from numbered list using `-ObjectTypeSelection` |

> In `D` (dependency-aware) and `M` (mock) extraction modes, object types are always forced to All.

### Custom selection numbers (-ObjectTypeSelection)
`1`=Schemas  `2`=User-Defined Types  `3`=Tables  `4`=Views
`5`=Stored Procedures  `6`=Scalar Functions  `7`=Table Functions  `8`=Triggers

---

## Object Body (-ObjectBody)

| Value | Output |
|---|---|
| `E` *(default)* | Empty stubs — parameter signatures with empty bodies. Use for schema reference and compilable scaffolding. |
| `F` | Full definitions — complete `OBJECT_DEFINITION()` content. Use when deploying to a target environment. |

> In `M` (mock) mode, the primary database is always extracted with full bodies (`F`). Cross-DB dependency stubs always use empty bodies.

---

## Output Structure

**Single DB mode (`-ExtractionMethod S`):**
```
OutputPath\
└── DatabaseName\
    ├── Schemas\
    ├── Types\
    ├── Tables\
    ├── Views\
    └── Programmable\
```

**Dependency-aware mode (`-ExtractionMethod D`):**
```
OutputPath\
├── Phase1_Structure\
│   └── DatabaseName\        (schemas, user-defined types, tables)
├── Phase2_Constraints\
│   └── DatabaseName\        (primary keys, foreign keys, indexes, defaults)
├── Phase3_Programmable\
│   └── DatabaseName\        (views, stored procedures, functions, triggers)
├── _deployment_manifest.json
├── _deployment_order.txt
└── _dependency_log.txt
```

**Mock mode (`-ExtractionMethod M`):**
```
OutputPath\
├── Phase1_Structure\
├── Phase2_Constraints\
├── Phase3_Programmable\     (primary DB — full bodies)
├── _deployment_manifest.json
└── DatabaseName_mock_environment.sql   <- single runnable script
```

---

## Parameters Reference

| Parameter | Required | Default | Valid values |
|---|---|---|---|
| `-Instance` | Yes | — | `SERVER` or `SERVER\INSTANCE` |
| `-AuthMethod` | No | `W` | `W` (Windows) or `S` (SQL) |
| `-Username` | If AuthMethod=S | — | SQL login name |
| `-Password` | If AuthMethod=S | — | SQL login password |
| `-TrustCert` | No | `Y` | `Y` or `N` |
| `-Mode` | No | `E` | `E` or `D` |
| `-AnalysisDatabases` | No | all | comma-separated database names |
| `-ExtractionMethod` | No | `D` | `D`, `S`, or `M` |
| `-Database` | If S or M | — | database name |
| `-ExcludeDatabases` | No | none | comma-separated database names |
| `-ObjectTypes` | No | `R` | `A`, `R`, `P`, or `S` |
| `-ObjectTypeSelection` | If ObjectTypes=S | — | comma-separated numbers 1-8 |
| `-ObjectBody` | No | `E` | `F` or `E` |
| `-OutputPath` | Yes | — | local folder path (created if absent) |
| `-ExportManifest` | No | `Y` | `Y` or `N` |
| `-Help` | No | — | switch |

---

## Common Scenarios

```powershell
# 1. Understand cross-DB dependencies before extracting
.\Scripts\DBobjectExtract.ps1 -Instance "SQLPROD01" -Mode D `
    -AnalysisDatabases "AppDB,ReportDB" -OutputPath "C:\Analysis"

# 2. Full migration — all databases, dependency-ordered, skip system DBs
.\Scripts\DBobjectExtract.ps1 -Instance "SQLPROD01" `
    -ExtractionMethod D -ExcludeDatabases "master,model,msdb,tempdb" `
    -OutputPath "C:\Extract\Prod"

# 3. Single database — all objects, full bodies (SQL auth)
.\Scripts\DBobjectExtract.ps1 -Instance "SQLPROD01" `
    -AuthMethod S -Username "sa" -Password "MyP@ss" `
    -ExtractionMethod S -Database "AppDB" `
    -ObjectTypes A -ObjectBody F -OutputPath "C:\Extract\AppDB"

# 4. Dev/test mock environment
.\Scripts\DBobjectExtract.ps1 -Instance "SQLPROD01" `
    -ExtractionMethod M -Database "AppDB" -OutputPath "C:\Extract\AppDB_Mock"

# 5. Schema-only snapshot (no code)
.\Scripts\DBobjectExtract.ps1 -Instance "SQLDEV01" `
    -ExtractionMethod S -Database "AppDB" `
    -ObjectTypes R -OutputPath "C:\Extract\AppDB_Schema"

# 6. Custom object selection (tables + stored procedures only)
.\Scripts\DBobjectExtract.ps1 -Instance "SQLDEV01" `
    -ExtractionMethod S -Database "AppDB" `
    -ObjectTypes S -ObjectTypeSelection "3,5" `
    -ObjectBody F -OutputPath "C:\Extract\AppDB_Custom"
```

---

## See Also

- [Deploy-SqlExtract.README.md](Deploy-SqlExtract.README.md) — deploying the extracted output to a target instance
- [InteractiveExtract.md](InteractiveExtract.md) — simpler extraction with numbered output files
- [ARCHITECTURE.md](ARCHITECTURE.md) — module design and internal architecture
