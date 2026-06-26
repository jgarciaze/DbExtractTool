# InteractiveExtract.ps1 — User Guide

## What it does

Extracts SQL Server database objects to sequentially numbered, dependency-ordered SQL
script files. Supports single-database and all-databases (4 parallel jobs) extraction modes.

---

## When to use this vs DBobjectExtract.ps1

| Scenario | Use |
|---|---|
| Quick single-database export with numbered scripts | **InteractiveExtract.ps1** |
| Full multi-database migration with cross-DB dependency ordering | **DBobjectExtract.ps1** |
| Mock environment for dev/test | **DBobjectExtract.ps1** |
| Dependency analysis report | **DBobjectExtract.ps1** |
| Need a deployment manifest (`_deployment_manifest.json`) | **DBobjectExtract.ps1** |

---

## Prerequisites

- Windows PowerShell 5.1 or later
- SQL Server connectivity (Windows or SQL Server authentication)
- Read access to target databases and `sys.*` catalog views

---

## Usage

```powershell
.\Scripts\InteractiveExtract.ps1 [parameters]
.\Scripts\InteractiveExtract.ps1        # interactive — all prompts appear
.\Scripts\InteractiveExtract.ps1 -Help  # show parameter reference
```

---

## Extraction Method (-ExtractionMethod)

| Value | Behavior |
|---|---|
| `A` *(default)* | **All databases** — discovers all databases on the server and extracts them using 4 parallel background jobs |
| `S` | **Single database** — extracts one named database |

> Output is flat, sequentially numbered SQL files (e.g. `0001_dbo.sql`, `0002_MyTable.sql`).
> For cross-database dependency ordering and phased deployment use `DBobjectExtract.ps1` instead.

---

## Object Types (-ObjectTypes)

| Value | What is extracted |
|---|---|
| `R` *(default)* | Schemas, user-defined types, tables, views |
| `A` | All: schemas, types, tables, views, stored procedures, scalar functions, table functions, triggers |
| `P` | Programmable only: stored procedures, scalar functions, table functions, triggers |
| `S` | Custom selection (use `-ObjectTypeSelection`) |

### Custom selection numbers (-ObjectTypeSelection)
`1`=Schemas  `2`=User-Defined Types  `3`=Tables  `4`=Views
`5`=Stored Procedures  `6`=Scalar Functions  `7`=Table Functions  `8`=Triggers

---

## Object Body (-ObjectBody)

| Value | Output |
|---|---|
| `E` *(default)* | Empty stubs — parameter signatures with empty bodies |
| `F` | Full definitions — complete object code from `OBJECT_DEFINITION()` |

---

## Output Structure

```
OutputPath\
└── DatabaseName\
    ├── 0001_dbo.sql              (schema)
    ├── 0002_MyTable.sql          (table)
    ├── 0003_MyView.sql           (view)
    └── ...                       (sequentially numbered, dependency-ordered)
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
| `-ExtractionMethod` | No | `A` | `S` or `A` |
| `-Database` | If ExtractionMethod=S | — | database name |
| `-ObjectTypes` | No | `R` | `A`, `R`, `P`, or `S` |
| `-ObjectTypeSelection` | If ObjectTypes=S | — | comma-separated numbers 1-8 |
| `-ObjectBody` | No | `E` | `F` or `E` |
| `-OutputPath` | Yes | — | local folder path (created if absent) |
| `-Help` | No | — | switch |

---

## Common Scenarios

```powershell
# 1. Extract all databases on server, full objects (4 parallel jobs)
.\Scripts\InteractiveExtract.ps1 -Instance "SQLPROD01" `
    -ExtractionMethod A -ObjectTypes A -ObjectBody F `
    -OutputPath "C:\Extract\All"

# 2. Extract single database, relational schema only
.\Scripts\InteractiveExtract.ps1 -Instance "SQLDEV01" `
    -ExtractionMethod S -Database "AppDB" `
    -ObjectTypes R -OutputPath "C:\Extract\AppDB"

# 3. Extract single database, custom object types (tables + stored procedures)
.\Scripts\InteractiveExtract.ps1 -Instance "SQLDEV01" `
    -ExtractionMethod S -Database "AppDB" `
    -ObjectTypes S -ObjectTypeSelection "3,5" `
    -ObjectBody F -OutputPath "C:\Extract\AppDB_Custom"

# 4. Extract single database, all objects, SQL auth
.\Scripts\InteractiveExtract.ps1 -Instance "SQLPROD01" `
    -AuthMethod S -Username "sa" -Password "MyP@ss" `
    -ExtractionMethod S -Database "AppDB" `
    -ObjectTypes A -ObjectBody F -OutputPath "C:\Extract\AppDB"
```

---

## See Also

- [DBobjectExtract.md](DBobjectExtract.md) — full-featured extraction with dependency analysis and mock mode
- [ARCHITECTURE.md](ARCHITECTURE.md) — module design and internal architecture
