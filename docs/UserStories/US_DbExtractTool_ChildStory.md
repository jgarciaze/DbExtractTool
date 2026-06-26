# User Story — DbExtractTool: SQL Server DDL Extraction and Deployment Toolkit

**Work Item Type:** User Story
**Parent:** US — CI/CD On-Premise Database Pipeline
**Area Path:** Engineering / Database Platform
**Iteration:** Database Platform — Sprint N
**Priority:** 1 (Critical)
**Story Points:** 21
**State:** Active
**Tags:** database, powershell, sql-server, ddl, devops, extraction, deployment, ci-cd

---

## User Story

**As a** Database Developer / DBA on the Intermex Wire Transfer platform,
**I want** a PowerShell-based toolkit that extracts DDL definitions from SQL Server databases, resolves cross-database object dependencies, and deploys versioned SQL scripts to a target instance in a controlled, auditable order,
**So that** database schema changes can be source-controlled, peer-reviewed through Azure DevOps Pull Requests, and deployed reproducibly as part of the on-premise CI/CD pipeline — eliminating manual scripting, reducing deployment errors, and enforcing consistency across environments.

---

## Background / Context

The Intermex on-premise SQL Server environment spans multiple databases (`WireCompliance`, `WireTransfer`, `AuditLog`, and others) with shared cross-database object references (views, stored procedures, and linked-server 4-part calls). Today, schema changes are scripted manually and deployed ad hoc — no source control, no ordered deployment, no automated validation.

DbExtractTool closes this gap. It connects directly to any SQL Server 2016+ instance, catalogs all schema objects via system catalog queries, generates sequentially numbered `.sql` files, resolves topological deployment order (Kahn's algorithm on the dependency graph), and can deploy to a target instance against a generated manifest.

The toolkit is implemented in PowerShell 5.1+ across three modules (`SqlExtractCore`, `SqlExtractPhased`, `SqlExtractDependencies`) and two primary orchestrator scripts (`DBobjectExtract.ps1`, `Deploy-SqlExtract.ps1`), with 226 Pester unit tests and a CI gate in Azure Pipelines.

---

## Acceptance Criteria

### AC-1 — Extraction Modes
- [ ] **D-mode (Dependency-Aware):** Running `DBobjectExtract.ps1` with `-ExtractionMethod D` extracts all databases from the target instance into a 3-phase output structure (`Phase1_Structure`, `Phase2_Constraints`, `Phase3_Programmable`) with a `_deployment_manifest.json` and `_deployment_order.txt`.
- [ ] **S-mode (Single Database Flat):** Running with `-ExtractionMethod S` and `-Database <name>` extracts a single database into sequentially numbered flat `.sql` files (`0001_schema.ObjectName.sql`), suitable for simple deployments.
- [ ] **M-mode (Mock Environment):** Running with `-ExtractionMethod M` and `-Database <name>` extracts one database with full object bodies and generates structural stubs (no real data) for all cross-database dependencies, allowing developers to run the schema in an isolated local SQL Server instance.

### AC-2 — Object Coverage
- [ ] All SQL Server object types are extracted: schemas, user-defined types, tables (columns + identity), primary keys, unique constraints, check constraints, default constraints, indexes, foreign keys, views, stored procedures, scalar functions, table-valued functions, triggers.
- [ ] Each object file is wrapped in `USE [DatabaseName] / GO / <DDL> / GO` with UTF-8 No BOM encoding.
- [ ] Files are prefixed with a 4-digit zero-padded sequence number (`0001_`, `0002_`, ...) that encodes the safe deployment order within each phase.

### AC-3 — Cross-Database Dependency Resolution
- [ ] The tool detects all cross-database object references — both `Database.Schema.Object` 3-part names and `LinkedServer.Database.Schema.Object` 4-part names — via SQL catalog + regex scan.
- [ ] A topological sort (Kahn's algorithm) resolves the dependency graph and produces a leveled deployment order with no circular dependency failures on the Intermex schema set.
- [ ] The `_deployment_manifest.json` captures: database name, phase, sequence, object type, object name, file path, and dependency level for every extracted object.
- [ ] The `_dependency_log.txt` reports all detected cross-database references and any availability warnings for databases not reachable at extraction time.

### AC-4 — Deployment
- [ ] `Deploy-SqlExtract.ps1` reads the `_deployment_manifest.json` from a completed D-mode or S-mode extraction and executes each script against the target instance in manifest order.
- [ ] **Deployment scopes** are supported: All databases in manifest (`-DeployScope A`), a single database (`-DeployScope S -Database <name>`), or an explicit list (`-DeployScope L -Databases "DB1,DB2"`).
- [ ] **Dry-run mode** (`-DryRun`) logs every script that would be executed without submitting any DDL to the server.
- [ ] The deployment log (`_deploy_log.txt`) records: timestamp, database, object, outcome (Success / Skipped / Failed), and elapsed time per object.
- [ ] A structured deployment summary is printed at exit: total objects attempted, succeeded, failed, skipped, and total duration.
- [ ] If the target database does not exist, it is created automatically before object deployment.
- [ ] Deployment `CommandTimeout` is 600 seconds to accommodate large schema objects.

### AC-5 — Authentication
- [ ] Both Windows Authentication (`-AuthMethod W`) and SQL Server Authentication (`-AuthMethod S`, `-Username`, `-Password`) are supported for all extraction and deployment operations.
- [ ] SQL Server credentials supplied via `-Password` parameter are handled as `SecureString` with proper BSTR zeroing (`ZeroFreeBSTR` in `try/finally`) — plaintext passwords are never left in process memory.
- [ ] Connection strings are never written to log files or console output.

### AC-6 — Security Controls (CHG040-CHG041)
- [ ] `Assert-SafeDatabaseName` validates all database name inputs against a strict allowlist regex (`^[\w\s\-\.]+$`, max 128 chars) and rejects injection payloads (`;`, `'`, `..`, `/`, `\`). An invalid name throws a terminating error before any connection is opened.
- [ ] `Assert-SafeInstanceName` validates server/instance inputs against `^[\w\.\\\-]+(,\d+)?$` and rejects any value containing `;`, `'`, or spaces. Applied before any connection string is built.
- [ ] SQL literal escaping (`-replace "'","''"`) is applied to database names used in `WHERE name = N'...'` queries as a defense-in-depth layer.
- [ ] All 3 injection call sites are covered: `Invoke-FastQuery` (Core), `Invoke-SqlDDL` (Deploy), `Initialize-TargetDatabase` (Deploy).

### AC-7 — CLI and Non-Interactive Execution
- [ ] All three scripts (`DBobjectExtract.ps1`, `Deploy-SqlExtract.ps1`, `InteractiveExtract.ps1`) accept full parameter sets for unattended execution (no `Read-Host` prompts when all required parameters are provided).
- [ ] `Read-Host` calls are wrapped in `Read-HostSafe` (try/catch) so scripts invoked from Azure Pipelines or other NonInteractive shells do not throw `PSInvalidOperationException`.
- [ ] Each script exposes a `-Help` switch that prints a full parameter reference with examples and exits cleanly.

### AC-8 — CI Gate (CHG043)
- [ ] Azure Pipelines (`azure-pipelines.yml`) runs the full Pester 5 test suite on every PR and Push trigger.
- [ ] The pipeline **exits with code 1** if any test fails — PR merge is blocked.
- [ ] Code coverage is measured across all three `.psm1` modules and published as a pipeline artifact (`CoverageResults.xml`) for trend tracking.
- [ ] PSScriptAnalyzer runs with project-specific settings (`PSScriptAnalyzerSettings.psd1`) and the pipeline fails on any Warning or Error severity finding.

### AC-9 — Unit Tests (CHG026)
- [ ] A Pester 5 test suite covers all testable functions across the three modules.
- [ ] Minimum coverage: **226 tests** passing — 0 failures, 0 errors.
- [ ] Security validation tests explicitly verify that `Assert-SafeDatabaseName` and `Assert-SafeInstanceName` reject known injection payloads and accept valid inputs.
- [ ] All tests use `TestDrive:` or mock data — no live SQL Server connection is required to run the test suite.

### AC-10 — Code Quality (CHG042)
- [ ] All 69 exported functions across the three modules declare `[CmdletBinding()]`, enabling `-Verbose`, `-Debug`, and `-ErrorAction` on every call.
- [ ] All modules and scripts declare `Set-StrictMode -Version Latest` and `$ErrorActionPreference = 'Stop'`.
- [ ] All modules declare `#Requires -Version 5.1`.
- [ ] PSScriptAnalyzer produces **0 warnings or errors** against the full codebase.

### AC-11 — Source Control Hygiene
- [ ] `.gitignore` excludes: extraction output folders (`output/`, `extract/`, `DDLWC/`, `TestOutput/`, `TestOutputPhased/`, `TestRuns/`), developer convenience scripts with hardcoded credentials (`run_deploy.ps1`, `run_flat_extract.ps1`, `run_phased_extract.ps1`), backup folders (`_backup_*/`), internal ticket docs (`docs/tickets/`), trial run reports (`docs/TrialRunReport*.md`), and local Claude Code settings (`.claude/`).
- [ ] No credentials, server names, or environment-specific paths appear in any committed file.

---

## Definition of Done

- [ ] All 11 acceptance criteria pass on a clean checkout
- [ ] 226/226 Pester tests pass (`FailedCount = 0`)
- [ ] 0 PSScriptAnalyzer issues at Warning or Error severity
- [ ] Azure Pipeline runs green (no `continueOnError` bypasses)
- [ ] Code coverage artifact published to pipeline
- [ ] PR submitted to Azure DevOps with description referencing this User Story
- [ ] CHANGELOG.md updated through the current CHG number (CHG045)
- [ ] All five CHG documentation files (CHG040–CHG044) present in `docs/ControlChanges/`
- [ ] At least one peer reviewer has approved the PR

---

## Tasks (breakdown)

| # | Task | Owner | Status |
|---|------|-------|--------|
| T1 | Implement `Assert-SafeDatabaseName` + `Assert-SafeInstanceName` (CHG040) | Dev | Done |
| T2 | Apply injection guards at 3 call sites in Core + Deploy (CHG040) | Dev | Done |
| T3 | Fix SecureString BSTR memory leak in Deploy-SqlExtract.ps1 (CHG041) | Dev | Done |
| T4 | Add `[CmdletBinding()]` to all 69 exported functions (CHG042) | Dev | Done |
| T5 | Fix missing `Repair-ObjectDefinitionName` export in Core psd1 (CHG042) | Dev | Done |
| T6 | Remove `continueOnError` from CI, add exit-code check (CHG043) | Dev | Done |
| T7 | Enable code coverage reporting in Azure Pipelines (CHG043) | Dev | Done |
| T8 | Add `.editorconfig` and `PSScriptAnalyzerSettings.psd1` (CHG043) | Dev | Done |
| T9 | Increase Deploy `CommandTimeout` to 600 (CHG043) | Dev | Done |
| T10 | Update CHANGELOG.md with CHG025–CHG044 (CHG044) | Dev | Done |
| T11 | Add Security section to ARCHITECTURE.md (CHG044) | Dev | Done |
| T12 | Fix `Read-Host` PSInvalidOperationException in NonInteractive mode (CHG045) | Dev | Done |
| T13 | Update `.gitignore` to exclude cred-bearing scripts and output folders | Dev | Done |
| T14 | Initialize git repo and submit PR to Azure DevOps | Dev | Pending |

---

## Dependencies

- **Parent:** US — CI/CD On-Premise Database Pipeline (see `US_CICD_OnPremise_DatabasePipeline_ParentStory.md`)
- **Blocks:** Pipeline integration story (Azure Pipelines trigger on source-controlled extraction output)
- **External:** SQL Server 2016+ instance accessible from build agent (Windows Auth or SA credentials in pipeline secrets)
- **External:** Azure DevOps project with Pester 5 and PSScriptAnalyzer available on build agent

---

## Notes

- Extraction output is **never committed to source control** — only the tool scripts themselves are versioned.
- Mock mode (M-mode) does not require access to cross-database instances at deployment time, making it suitable for isolated developer workstations.
- The `_deployment_manifest.json` format is stable across tool versions; consumers (deploy scripts, future pipeline stages) can rely on the schema.
- Linked server 4-part references are detected via regex scan of object body text — they are flagged in `_dependency_log.txt` but do not block extraction.
