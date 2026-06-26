# CHG034 — Add Cross-DB Availability Check and Lost Objects Pre-Deployment Risk Report

**Date:** 2026-03-30
**Author:** Jonathan Garcia
**Files Changed:** `Modules/SqlExtractDependencies.psm1`, `Modules/SqlExtractDependencies.psd1`, `Scripts/DBobjectExtract.ps1`
**Pester Impact:** Additive — no existing functionality changed

---

## Problem

When a cross-DB database (e.g. `WIRETRANSFERS`) is inaccessible during mock extraction,
`Export-MockEnvironmentScript` falls back to blind stubs:

```sql
CREATE TABLE [dbo].[Deny_List] ([_stub_col] BIT);
```

MSOLEDBSQL19 eagerly validates column names at `CREATE PROCEDURE` time via the loopback
linked server, causing **Msg 8180 "Statement(s) could not be prepared"** and silently
dropping the affected stored procedures. There was no pre-deployment warning — failures
were only discovered after running the deploy script and reading `_deploy_summary.txt`.

---

## Solution

Add two new functions to `SqlExtractDependencies.psm1`:

### `Invoke-CrossDbAvailabilityCheck` (Point E)

Called in `Invoke-MockSingleDbExtraction` immediately after `$crossDbNames` is built.
For each cross-DB:

1. Announces intent and current user before connecting.
2. Attempts `SELECT 1` with current credentials.
3. On access denied: prompts for alternate credentials (blank = skip gracefully).
4. On failure or skip: scans all Phase3 SP/view/function DDL files for column references
   to tables in that database, populating `$blindStubMap`.

Returns `PSCustomObject` with `Accessible`, `Blind`, `Skipped`, and `BlindStubMap`.

### `Export-LostObjectsReport`

Called after `Export-DeploymentOrder`, before `Export-MockEnvironmentScript`.
Reads `$blindStubMap` directly (no file parsing).

Writes `[DB]_lost_objects_report.txt` listing:
- All blind-stub databases and how many table columns were inferred
- Each Phase3 object that references a blind-stub table (AT-RISK)
- Summary with total at-risk count and remediation instruction (`-RefineStubs Y`)

If no blind stubs exist, writes a clean "0 at-risk objects" report.

---

## Key Design Decision

`$blindStubMap` is built **once** by `Invoke-CrossDbAvailabilityCheck` and consumed by:
- `Export-LostObjectsReport` (CHG034 — risk report)
- `Export-MockEnvironmentScript` (CHG036 — stub enrichment, if `-RefineStubs Y`)

This avoids duplicate SP body scanning and file parsing.

---

## Files Changed

### `Modules/SqlExtractDependencies.psm1`
- Added `Invoke-CrossDbAvailabilityCheck` (before `New-DatabaseDependencyGraph`)
- Added `Export-LostObjectsReport` (before `Export-MockEnvironmentScript`)

### `Modules/SqlExtractDependencies.psd1`
- Added `Invoke-CrossDbAvailabilityCheck` and `Export-LostObjectsReport` to `FunctionsToExport`

### `Scripts/DBobjectExtract.ps1`
- `Invoke-MockSingleDbExtraction`: Early `$allScripts` init (needed by availability check)
- Added availability check call after `$crossDbNames` is built (step 2a)
- Added `Export-LostObjectsReport` call after deployment order export (step 4a)
- Updated `Export-MockEnvironmentScript` call to pass `-BlindStubMap`

---

## Output (new file)

```
OutputPath/
└── [DB]_lost_objects_report.txt    ← NEW: pre-deployment risk report
```

### Sample output (blind stubs detected)
```
========================================================
  LOST OBJECTS PRE-DEPLOYMENT RISK REPORT
  Generated: 2026-03-30 10:00:00
  Instance:  SQLMAIN  |  Database: WireCompliance
========================================================

BLIND-STUB DATABASES (inaccessible during extraction):
  · WIRETRANSFERS  — 3 tables, 11 columns inferred
  · RISKDB         — 1 table,  3 columns inferred

---
  [WIRETRANSFERS]
---
  AT-RISK  dbo.usp_CheckDenyList
    File → Phase3_Programmable/WireCompliance/StoredProcedures/0042_...sql
    WIRETRANSFERS.Deny_List : BirthDate, Country, Name

  [ + 152 more at-risk objects referencing [WIRETRANSFERS] ]

========================================================
  SUMMARY
  Blind-stub databases  : 2
  Total at-risk objects : 154
  → Deploy as-is: ~154 SPs may fail with Msg 8180.
  → Re-extract with -RefineStubs Y to fix stubs.
========================================================
```

---

## Verification

1. Run M-mode against a dev instance where `WIRETRANSFERS` does not exist
2. Observe availability check output — announces intent, detects as blind, scans SP bodies
3. Confirm `[DB]_lost_objects_report.txt` is written to output path
4. Report shows correct AT-RISK object count
5. Run with all cross-DBs accessible → report shows 0 at-risk objects
6. Run with blank credentials at prompt → graceful skip, at-risk objects still reported
