# User Story — CI/CD On-Premise Database Pipeline

**Work Item Type:** User Story (Parent / Initiative-Level)
**Parent:** Feature — Database Release Automation
**Area Path:** Engineering / Database Platform
**Iteration:** Database Platform — Program Increment Q2-2026
**Priority:** 1 (Critical)
**Story Points:** 55
**State:** Active
**Tags:** ci-cd, database, on-premise, sql-server, devops, pipeline, automation, release-management

---

## User Story

**As a** Release Manager / Database Platform Engineer at Intermex Wire Transfer,
**I want** an end-to-end CI/CD pipeline that automates the extraction, versioning, validation, and deployment of SQL Server database objects across our on-premise environment,
**So that** every schema change is source-controlled, peer-reviewed, deterministically ordered, security-validated, and promoted through environments (Dev → QA → Production) without manual scripting — reducing deployment risk, eliminating environment drift, and enabling the database layer to move at the same velocity as application code.

---

## Background / Strategic Context

Intermex operates a multi-database SQL Server environment on-premise (SQL Server 2016+) supporting wire transfer operations, compliance reporting, and audit functions. The current state:

| Pain Point | Impact |
|---|---|
| Manual DDL scripting before each deployment | Human error; inconsistent object ordering |
| No source control for schema objects | No history, no rollback reference, no diff on PR |
| Cross-database dependencies resolved ad hoc | Silent failures when objects deploy before dependencies |
| No automated schema validation in CI | Broken DDL reaches QA/Production |
| Credentials passed manually in deployment runbooks | Security exposure; no audit trail |
| Environment drift between Dev/QA/Production | "Works on Dev" failures in Production |

The CI/CD On-Premise Database Pipeline initiative resolves all of these by treating the SQL Server schema as **code**: extracted, versioned, reviewed, and promoted through a disciplined pipeline with the same rigor as application source code.

DbExtractTool is the foundational component of this pipeline — providing the extraction and deployment engine. Subsequent pipeline stages (artifact publishing, environment promotion, approval gates, rollback) build on top of it.

---

## Scope

This parent story covers the complete pipeline lifecycle. Child stories detail each component:

| Child Story | Component | Description |
|---|---|---|
| **CS-1** | DbExtractTool | PowerShell DDL extraction + deployment engine; 3-phase output; cross-DB dependency graph; mock environment generation; security hardening; CI gate |
| **CS-2** *(future)* | Pipeline Trigger & Artifact Publishing | Azure Pipelines trigger on schema source branch; publish extracted `.sql` artifacts and manifest per build |
| **CS-3** *(future)* | Environment Promotion Gates | Approval workflow: Dev extraction auto-deploys to QA; QA → Production requires change-board sign-off |
| **CS-4** *(future)* | Rollback & Tracking Table | Per-object deployment tracking in SQL; automated rollback of failed deployment runs |
| **CS-5** *(future)* | Integration Test Framework | Pipeline stage that validates extracted DDL against an isolated SQL Server Docker/VM instance before promotion |
| **CS-6** *(future)* | Operator Audit Trail | `$env:USERDOMAIN\$env:USERNAME` recorded per deployment action; dashboard in Azure DevOps or PowerBI |

---

## Pipeline Architecture

```
┌─────────────────────────────────────────────────────────────────┐
│                   SOURCE CONTROL (Azure DevOps)                  │
│  Branch: feature/schema-change                                   │
│  Commit: .sql scripts + deployment manifest (auto-generated)     │
└───────────────────────────┬─────────────────────────────────────┘
                            │ PR Trigger
                            ▼
┌─────────────────────────────────────────────────────────────────┐
│                    CI STAGE — Azure Pipelines                    │
│  1. Pester 5 unit tests (226 tests, 0 failures required)         │
│  2. PSScriptAnalyzer lint (0 warnings/errors required)           │
│  3. Code coverage report published as artifact                   │
│  GATE: All checks pass → PR merge unblocked                      │
└───────────────────────────┬─────────────────────────────────────┘
                            │ Merge to main
                            ▼
┌─────────────────────────────────────────────────────────────────┐
│               EXTRACTION STAGE — DbExtractTool (CS-1)            │
│  DBobjectExtract.ps1 -Mode D (Dependency-Aware)                  │
│  Output: Phase1_Structure / Phase2_Constraints / Phase3_Prog.    │
│  Artifact: _deployment_manifest.json + _deployment_order.txt     │
└───────────────────────────┬─────────────────────────────────────┘
                            │ Artifact promoted
                            ▼
┌─────────────────────────────────────────────────────────────────┐
│            DEPLOYMENT STAGE — Dev Environment                    │
│  Deploy-SqlExtract.ps1 reads manifest → deploys in order         │
│  Full structured log: _deploy_log.txt                            │
│  Auto-creates target databases if absent                         │
│  GATE: 0 failed objects → promote to QA artifact                │
└───────────────────────────┬─────────────────────────────────────┘
                            │ Approval gate (CS-3)
                            ▼
┌─────────────────────────────────────────────────────────────────┐
│            DEPLOYMENT STAGE — QA Environment                     │
│  Same manifest + Deploy-SqlExtract.ps1 (DryRun first)            │
│  GATE: Change board approval → Production deploy                 │
└─────────────────────────────────────────────────────────────────┘
```

---

## Acceptance Criteria

### AC-1 — Source-Controlled Schema
- [ ] All SQL Server schema objects (schemas, types, tables, constraints, indexes, views, stored procedures, functions, triggers) from the Intermex on-premise environment are extractable as `.sql` files and committable to Azure DevOps source control.
- [ ] No environment-specific data (server names, credentials, connection strings) is committed to source control.
- [ ] Schema history is queryable via `git log` — every deployment-impacting change has a corresponding commit with a reviewer-approved PR.

### AC-2 — Deterministic Deployment Order
- [ ] The pipeline resolves all cross-database object dependencies before deployment begins.
- [ ] Objects are deployed in an order that guarantees no object references an undeployed dependency.
- [ ] Circular dependencies are detected and surfaced as a pre-deployment error (not a silent runtime failure).
- [ ] The deployment order is reproducible: running the pipeline twice against the same source state produces identical ordering.

### AC-3 — Security Requirements
- [ ] No credentials appear in any pipeline artifact, log file, or source-controlled file.
- [ ] All database name and server/instance inputs are validated against injection patterns before any connection is opened (`Assert-SafeDatabaseName`, `Assert-SafeInstanceName`).
- [ ] SQL Server credentials are handled as `SecureString` with BSTR zeroing in `try/finally` — no plaintext password in process memory.
- [ ] SQL literal injection is mitigated by escaping single-quotes in all dynamically-constructed SQL `WHERE` clauses.
- [ ] Pipeline secrets (SQL credentials for non-Windows-Auth environments) are stored exclusively in Azure DevOps variable groups (marked secret) and never echoed to logs.

### AC-4 — CI Quality Gate
- [ ] The Azure Pipelines CI gate blocks PR merge on any unit test failure.
- [ ] PSScriptAnalyzer lint is enforced at Warning and Error severity — 0 issues required to pass.
- [ ] Code coverage is measured per pipeline run and published as a downloadable artifact.
- [ ] No `continueOnError: true` bypasses exist in the pipeline YAML.

### AC-5 — Environment Parity
- [ ] The same extraction script and deployment script are used in all environments (Dev, QA, Production) — no environment-specific code paths.
- [ ] Environment targeting is achieved exclusively through parameters (`-Instance`, `-Database`, `-AuthMethod`) and pipeline variable group substitution.
- [ ] A mock environment mode (M-mode) allows developers to stand up a complete local schema on an isolated SQL Server instance without requiring access to cross-database production instances.

### AC-6 — Auditability
- [ ] Every deployment run produces a structured log (`_deploy_log.txt`) recording: timestamp, environment, database, object, outcome (Success/Skipped/Failed), and duration.
- [ ] The deployment manifest (`_deployment_manifest.json`) is retained as a pipeline artifact and tied to the build ID, providing a permanent record of what was deployed in each run.
- [ ] Dry-run mode (`-DryRun`) allows release managers to preview the full deployment plan before execution — no DDL is submitted to the server.

### AC-7 — Developer Self-Service
- [ ] Developers can run extraction and deployment locally using the same scripts as CI — no special tooling or manual steps beyond having PowerShell 5.1 and `sqlcmd` / `System.Data.SqlClient` available.
- [ ] A `-Help` switch on all orchestrator scripts provides complete parameter reference without reading documentation.
- [ ] The Pester test suite runs without a live SQL Server connection — all SQL-dependent functions are covered by mock/stub-based tests.

### AC-8 — Non-Functional Requirements
- [ ] Extraction of a 500+ object, multi-database schema completes in under 10 minutes on a standard build agent.
- [ ] Deployment of a 500+ object manifest completes in under 20 minutes with `CommandTimeout = 600` per object.
- [ ] The toolkit is compatible with SQL Server 2016, 2017, 2019, and 2022 (both on-premise and Azure SQL Managed Instance with linked server support).
- [ ] All scripts and modules run on PowerShell 5.1 (Windows) — no PowerShell 7 / .NET Core dependency.

---

## Definition of Done

- [ ] CS-1 (DbExtractTool) is complete with all acceptance criteria passing
- [ ] A working end-to-end extraction → commit → CI → deploy flow is demonstrated in the Dev environment
- [ ] The pipeline runs automatically on PR creation against the main schema branch
- [ ] Security review sign-off: no injection vectors, no credential exposure in artifacts
- [ ] Change Management sign-off: deployment SOP updated to reference the automated pipeline
- [ ] At least two engineers have successfully performed a full end-to-end run independently (bus-factor mitigation)
- [ ] Post-implementation report documents: objects extracted, deployment duration, error rate, environment coverage

---

## Risks and Mitigations

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Linked server references blocking extraction | Medium | High | CHG015 regex scan detects 4-part refs; `_dependency_log.txt` warns; mock mode generates stubs |
| Circular cross-database dependencies | Low | High | Kahn's algorithm detects cycles pre-deployment; surfaced as terminating error |
| Build agent lacks SQL Server connectivity | Medium | Medium | Windows Auth to on-premise instance; fallback SA credentials in pipeline secret group |
| Large schema exceeds CommandTimeout | Low | Medium | `CommandTimeout = 600`; per-object timeout isolates failures without aborting full run |
| Developer runs on PowerShell 7 | Low | Low | `#Requires -Version 5.1` + `[System.Data.SqlClient]` usage enforces 5.1 context |
| Hardcoded credentials accidentally committed | Low | Critical | `.gitignore` excludes all runner scripts; `Assert-Safe*` guards reviewed in PR |

---

## Success Metrics

| Metric | Baseline (Today) | Target |
|---|---|---|
| Manual deployment steps per release | ~15 steps | 0 manual steps (pipeline-driven) |
| Deployment ordering errors per release | 2-3 avg | 0 (manifest-enforced order) |
| Schema change review coverage | 0% (no PRs) | 100% (every change via PR) |
| Time from schema change to QA availability | 1-2 days (manual) | < 2 hours (automated) |
| Credential-related incidents | Unknown | 0 (secrets in vault only) |
| Test coverage (pipeline scripts) | 0% | > 80% (Pester, measured per run) |

---

## Related Documents

| Document | Location |
|---|---|
| DbExtractTool Architecture | `docs/ARCHITECTURE.md` |
| Extraction User Guide | `docs/DBobjectExtract.md` |
| Deployment User Guide | `docs/Deploy-SqlExtract.README.md` |
| Developer Happy Path Scenarios | `docs/HappyPath-DeveloperGuide.md` |
| Change Log | `CHANGELOG.md` |
| Child Story — DbExtractTool | `docs/UserStories/US_DbExtractTool_ChildStory.md` |
| CI Pipeline Definition | `azure-pipelines.yml` |
