# DbExtractTool — Claude Code Project Guide

## Project Overview

**DbExtractTool** is a SQL Server database object extraction and deployment toolkit written in PowerShell 5.1+. It extracts DDL from SQL Server instances (2016+), generates versioned deployment-ready SQL scripts with cross-database dependency analysis, and can deploy those scripts back to a target server.

- **Version:** 1.0.0 (released 2026-03-10)
- **Language:** PowerShell 5.1+
- **Database:** SQL Server 2016+
- **Testing:** Pester 5.x
- **CI:** Azure Pipelines (`azure-pipelines.yml`)

---

## Directory Map

```
C:\DbExtractTool\
├── Modules/
│   ├── SqlExtractCore.psm1         ← Foundation module (40 functions)
│   ├── SqlExtractCore.psd1
│   ├── SqlExtractPhased.psm1       ← 3-phase DDL generators
│   ├── SqlExtractPhased.psd1
│   ├── SqlExtractDependencies.psm1 ← Cross-DB analysis + manifest export
│   └── SqlExtractDependencies.psd1
├── Scripts/
│   ├── DBobjectExtract.ps1         ← Main extraction script (D/S/M modes)
│   ├── Deploy-SqlExtract.ps1       ← Deployment orchestrator
│   └── InteractiveExtract.ps1      ← Simple interactive extraction (legacy)
├── Tests/
│   ├── SqlExtractCore.Tests.ps1
│   ├── SqlExtractPhased.Tests.ps1
│   └── SqlExtractDependencies.Tests.ps1
├── docs/
│   ├── ARCHITECTURE.md             ← Full function catalog and internals
│   ├── DBobjectExtract.md          ← Main script user guide
│   ├── Deploy-SqlExtract.README.md ← Deployment guide
│   ├── HappyPath-DeveloperGuide.md ← Ready-to-run scenarios
│   └── ControlChanges/             ← CHG001–CHG031 change documentation
├── TestOutput/         ← Sample flat output (DO NOT edit)
├── TestOutputPhased/   ← Sample 3-phase output (DO NOT edit)
├── DDLWC/              ← Production extraction samples (DO NOT edit)
├── README.md
├── CHANGELOG.md
└── azure-pipelines.yml
```

---

## Module Architecture

Dependency chain — always load Core first:

```
SqlExtractCore.psm1              ← All scripts import this
    ├── SqlExtractPhased.psm1    ← Imports Core; used by DBobjectExtract (D-mode)
    └── SqlExtractDependencies.psm1  ← Imports Core; used by DBobjectExtract (D-mode)
```

Scripts import modules using `$PSScriptRoot`:
```powershell
Import-Module "$PSScriptRoot\..\Modules\SqlExtractCore.psm1" -Force
```

---

## Common Commands

### Run Pester Tests
```powershell
powershell.exe -File - <<'PS'
Import-Module Pester -MinimumVersion 5.0.0 -Force
$config = New-PesterConfiguration
$config.Run.Path = 'C:\DbExtractTool\Tests'
$config.Output.Verbosity = 'Detailed'
$config.Run.PassThru = $true
$result = Invoke-Pester -Configuration $config
Write-Host "SUMMARY: Passed=$($result.PassedCount) Failed=$($result.FailedCount) Total=$($result.TotalCount)"
PS
```

### Run PSScriptAnalyzer (Lint)
```powershell
powershell -Command "Invoke-ScriptAnalyzer -Path C:\DbExtractTool -Recurse -Severity Warning,Error | Format-Table RuleName,Severity,ScriptName,Line,Message -AutoSize"
```

### Run Main Extraction (Interactive)
```powershell
powershell -File C:\DbExtractTool\Scripts\DBobjectExtract.ps1
```

### Run Deployment (Interactive)
```powershell
powershell -File C:\DbExtractTool\Scripts\Deploy-SqlExtract.ps1
```

### Run Extraction (CLI — D-mode example)
```powershell
powershell -File C:\DbExtractTool\Scripts\DBobjectExtract.ps1 `
  -Server "myserver" -OutputPath "C:\Output" -ExtractionMethod "D"
```

---

## Extraction Modes (DBobjectExtract.ps1)

| Mode | Flag | Description |
|------|------|-------------|
| **D-mode** | `-ExtractionMethod D` | Default. All databases, 3-phase output, dependency manifest |
| **S-mode** | `-ExtractionMethod S` | Single database, flat output, no manifest |
| **M-mode** | `-ExtractionMethod M` | One DB full + stubs for cross-DB deps (dev/test) |

### 3-Phase Output Structure
```
Phase1_Structure/     ← Schemas, types, tables (columns + identity ONLY — no constraints)
Phase2_Constraints/   ← PKs, UQs, defaults, checks, indexes, then FKs (always last)
Phase3_Programmable/  ← Views, functions, stored procedures, triggers (dependency-ordered)
_deployment_manifest.json
_deployment_order.txt
_dependency_log.txt
```

---

## Change Management Convention

Every change is documented as a CHG file:
- Location: `docs/ControlChanges/CHG###_ShortTitle.md`
- Current highest: **CHG045**
- New changes increment the number (next = CHG046)
- Each file documents: problem, root cause, solution, files changed

---

## Key Coding Conventions

| Convention | Rule |
|-----------|------|
| **Function names** | `Verb-Noun` — approved PS verbs only (`New-`, `Get-`, `Invoke-`, `Write-`, `Format-`, `Resolve-`, `Export-`, `Test-`, `Initialize-`) |
| **SQL file naming** | `NNNN_schema.ObjectName.sql` (4-digit zero-padded sequence) |
| **Output encoding** | UTF-8 No BOM |
| **SQL file wrapper** | `USE [db]\nGO\n<DDL>\nGO` |
| **Module imports** | Absolute path via `$PSScriptRoot` |
| **CmdletBinding** | All exported functions use `[CmdletBinding()]` |
| **NULL handling** | `Invoke-FastQuery` converts DBNull to `$null` automatically |
| **Parallelism** | Config hashtable serialized to JSON for cross-process `Start-Job` passing |

---

## Architecture Deep-Dive

For detailed function reference, see `docs/ARCHITECTURE.md`.
For user guides, see `docs/DBobjectExtract.md` and `docs/Deploy-SqlExtract.README.md`.
For ready-to-run scenarios, see `docs/HappyPath-DeveloperGuide.md`.
