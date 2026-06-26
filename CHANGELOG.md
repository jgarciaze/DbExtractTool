# Changelog

All notable changes to DbExtractTool are documented here.
See `docs/ControlChanges/` for full per-change detail files.

---

## v1.1.1 — 2026-04-09

### Bug Fixes (CHG045)
- **CHG045** — Fixed `Read-Host` throwing `PSInvalidOperationException` in NonInteractive PowerShell mode when optional parameters are omitted; added `Read-HostSafe` wrapper (try/catch) to `DBobjectExtract.ps1`, `Deploy-SqlExtract.ps1`, and `InteractiveExtract.ps1`

---

## v1.1.0 — 2026-04-07

Deployment-readiness hardening and PR-submission preparation.

### Security Hardening (CHG040-CHG041)
- **CHG040** — Added `Assert-SafeDatabaseName` and `Assert-SafeInstanceName` input validation; closes connection string injection and SQL literal injection vectors
- **CHG041** — Fixed SecureString BSTR memory leak in `Deploy-SqlExtract.ps1` (added `ZeroFreeBSTR`)

### Code Quality (CHG042-CHG043)
- **CHG042** — Added `[CmdletBinding()]` to all 69 exported functions across 3 modules; added `Repair-ObjectDefinitionName` to export list; removed non-ASCII characters from `SqlExtractDependencies.psm1` for BOM-free UTF-8 compatibility
- **CHG043** — CI pipeline now fails on test failures (`continueOnError` removed); added code coverage reporting; added `.editorconfig` and `PSScriptAnalyzerSettings.psd1`; increased Deploy `CommandTimeout` from 120 to 600

### Documentation (CHG044)
- **CHG044** — Updated CHANGELOG with CHG025-CHG044; added security section to `ARCHITECTURE.md`

---

## v1.0.1 — Post-release fixes (CHG025-CHG039)

### Stability & Strict Mode (CHG025, CHG028-CHG031)
- **CHG025** — Fixed stale script names, paths, and author references
- **CHG028** — Fixed `PropertyNotFoundStrict` error for `SchemaName` in dependency analysis
- **CHG029** — Fixed all `PropertyNotFoundStrict` `.Count` errors under strict mode
- **CHG030** — Fixed `DryRun` `Read-Host` error in non-interactive mode
- **CHG031** — Fixed `PropertyNotFoundStrict` in `Export-DeploymentManifest`

### DDL Generation (CHG032-CHG033)
- **CHG032** — Fixed "Cannot create more than one clustered index" error in `New-TableDDL`
- **CHG033** — Fixed renamed objects deploying with original name via `sp_rename` detection

### Testing (CHG026)
- **CHG026** — Added complete Pester 5 unit test suite (170+ tests) for all testable functions

### Cross-DB & Mock Environment (CHG034, CHG036, CHG038-CHG039)
- **CHG034** — Added cross-database availability check and lost objects pre-deployment risk report
- **CHG036** — Stub column refinement for blind-stub tables
- **CHG038** — Column-to-SQL-type mapping for stub columns (replaces blanket `NVARCHAR`)
- **CHG039** — Fixed multi-table column pollution, case-sensitive key collision, and duplicate SP emit in mock environment

---

## v1.0.0 — 2026-03-10

Initial published release. Incorporates CHG001–CHG024 from the development history.

### Core Extraction (CHG001–CHG009)
- **CHG001** — Fixed clustered index duplication in DDL generation
- **CHG002** — Fixed double `@@` prefix on stored procedure parameters
- **CHG003** — Fixed NVARCHAR sizing (byte length vs character length)
- **CHG004** — Added READONLY keyword for Table-Valued Parameter (TVP) parameters
- **CHG005** — Fixed view column stub generation with correct CAST/NULL columns
- **CHG006** — Improved deploy summary with grouped error reporting
- **CHG007** — Fixed clustered columnstore index DDL
- **CHG008** — Fixed `Invoke-FastQuery` single-element array unrolling
- **CHG009** — Renamed all functions to approved PowerShell verb-noun convention

### Multi-Database & Deployment (CHG010–CHG014)
- **CHG010** — Added multi-scope deployment options (All / Single / List)
- **CHG011** — Fixed phased folder validation in deployment
- **CHG012** — Fixed phased output dispatch in deploy main
- **CHG013** — Rewrote deploy summary format to match structured model
- **CHG014** — Fixed `Test-Path` wildcard error on filenames containing `[`

### Cross-DB Dependencies (CHG015–CHG016)
- **CHG015** — Added linked server 4-part reference detection via regex scan
- **CHG016** — Added Dependency Analysis mode (D mode) to DBobjectExtract

### Mock Environment (CHG017–CHG020)
- **CHG017** — Added Mock single-DB extraction mode (M mode)
- **CHG018** — Fixed cross-DB login failures in mock mode
- **CHG019** — Improved mock stub quality to match E-option output style
- **CHG020** — Applied E-style stubs for primary DB in mock mode (later revised by CHG021)

### Bug Fixes (CHG021–CHG022)
- **CHG021** — Corrected mock mode: primary DB extracts with full bodies (F); cross-DB dependencies remain E-style stubs
- **CHG022** — Fixed duplicate `CREATE DATABASE` statements caused by case-insensitive DB name comparison

### CLI & Usability (CHG023–CHG024)
- **CHG023** — Added CLI parameter support to all `.ps1` scripts (non-interactive execution)
- **CHG024** — Added `-Help` switch to all scripts with full parameter reference and examples

### Code Review Improvements (v1.0.0 publish)
- **P1** — Renamed non-approved verb functions: `Show-Help` → `Write-HelpContent`, `Deploy-FromManifest` → `Invoke-ManifestDeployment`, `Deploy-FromFlatOutput` → `Invoke-FlatOutputDeployment`, `Ensure-DatabaseExists` → `Initialize-TargetDatabase`
- **P2** — Added `.psd1` module manifests with explicit `FunctionsToExport` lists
- **P3** — Added `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'` to all modules
- **P4** — Added `#Requires -Version 5.1` to all scripts and modules
