# DbExtractTool

**SQL Server database object extraction and deployment toolkit.**
Extracts DDL from SQL Server instances to versioned, deployment-ready script files.
Supports cross-database dependency analysis, phased deployment manifests, and mock environment generation.

---

## Repository structure

```
DbExtractTool\
├── Modules\              Core PowerShell modules
│   ├── SqlExtractCore.*          Connection, DDL generation, topological sort
│   ├── SqlExtractPhased.*        3-phase (Structure/Constraints/Programmable) extraction
│   └── SqlExtractDependencies.*  Cross-DB dependency analysis and manifest generation
├── Scripts\              Entry-point scripts
│   ├── DBobjectExtract.ps1       Main extraction (full-featured)
│   ├── Deploy-SqlExtract.ps1     Deployment orchestrator
│   └── InteractiveExtract.ps1   Simple numbered-output extraction
├── Tests\                Pester test specs (placeholder)
├── docs\                 Documentation and change history
└── azure-pipelines.yml   CI pipeline (PSScriptAnalyzer + Pester)
```

---

## Prerequisites

- Windows PowerShell 5.1+
- SQL Server read access (`sys.*` catalog views)
- No elevated permissions required on source server

---

## Quick start

```powershell
# Show help for any script
.\Scripts\DBobjectExtract.ps1 -Help
.\Scripts\Deploy-SqlExtract.ps1 -Help
.\Scripts\InteractiveExtract.ps1 -Help

# Extract all databases (dependency-aware, skip system DBs)
.\Scripts\DBobjectExtract.ps1 -Instance "SQLPROD01" `
    -ExtractionMethod D -ExcludeDatabases "master,model,msdb,tempdb" `
    -OutputPath "C:\Extract\Prod"

# Deploy extracted output
.\Scripts\Deploy-SqlExtract.ps1 -Instance "SQLDEV01" `
    -SourcePath "C:\Extract\Prod" -DeployScope A -DryRun
```

---

## Scripts

| Script | Purpose |
|---|---|
| `DBobjectExtract.ps1` | Full-featured extraction: dependency-aware (D), single DB (S), and mock environment (M) modes. See [docs/DBobjectExtract.md](docs/DBobjectExtract.md). |
| `Deploy-SqlExtract.ps1` | Deploys extracted output to a target SQL Server. Manifest-driven or flat-folder modes. See [docs/Deploy-SqlExtract.README.md](docs/Deploy-SqlExtract.README.md). |
| `InteractiveExtract.ps1` | Simple extraction to sequentially numbered files. Single DB or all-databases (4 parallel jobs). See [docs/InteractiveExtract.md](docs/InteractiveExtract.md). |

---

## Documentation

| File | Contents |
|---|---|
| [docs/DBobjectExtract.md](docs/DBobjectExtract.md) | DBobjectExtract.ps1 user guide, all parameters and scenarios |
| [docs/InteractiveExtract.md](docs/InteractiveExtract.md) | InteractiveExtract.ps1 user guide |
| [docs/Deploy-SqlExtract.README.md](docs/Deploy-SqlExtract.README.md) | Deployment guide |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | Module design and internals |
| [CHANGELOG.md](CHANGELOG.md) | Change history (CHG001–CHG024) |

---

## CI / Linting

The `azure-pipelines.yml` pipeline runs PSScriptAnalyzer and Pester on every PR targeting `main` or `feature/*` branches.

```powershell
# Run PSScriptAnalyzer locally
Invoke-ScriptAnalyzer -Path . -Recurse -Severity Warning,Error
```
