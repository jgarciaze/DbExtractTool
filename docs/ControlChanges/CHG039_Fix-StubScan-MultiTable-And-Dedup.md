# CHG039 — Fix Stub Scan Multi-Table Pollution, Case Collision, and Duplicate SP Emit

## Problems Fixed

Three independent bugs found during live deployment testing against `WireCompliance` mock:

### 1. Msg 209 — Ambiguous column name (162 occurrences)
CHG038's GROUP BY and agg scans ran for **every** target table on every script, regardless
of whether the script referenced that table. A SP that JOINs `Transfers + Senders + Branches`
and has `GROUP BY SndPhone, SndCity` would add those columns to ALL three stubs. When the SP
compiled and JOINed the tables, SQL Server found the column in multiple tables → ambiguous.

### 2. Msg 8117 — Operand type NVARCHAR invalid for SUM (2 occurrences)
`[System.Collections.Specialized.OrderedDictionary]::new()` (the CHG038 accumulator) is
**case-sensitive**. A SP with both `W.TransfAmount` (commented-out block) and `W.transfamount`
(active code) stored two separate keys. When copying to the **case-insensitive** `[ordered]@{}`
output dict, the last alphabetical write won — `TransfAmount = NVARCHAR` overwrote
`transfamount = DECIMAL(18,2)`, reverting the type and breaking any `SUM()` on that column.

### 3. Msg 2714 — Object already exists (215 occurrences)
Two root causes:
- **Extraction**: `Resolve-ProgrammableObjectOrder` built `$objKeys` from `$progObjects` which
  can contain duplicate rows returned by the SQL Server catalog query. The `foreach` loop wrote
  a new file for each duplicate occurrence (different sequence number, identical content).
- **Mock emit**: `Export-MockEnvironmentScript` included every Phase3 file verbatim. With
  duplicate files in the Phase3 folder, the same `CREATE PROCEDURE` appeared twice in the
  generated SQL, causing the second execution to fail.

## Solutions

### Fix 1 + Fix 2 — `Get-StubColumnRefs` (`SqlExtractDependencies.psm1`)
- Changed accumulator from `[System.Collections.Specialized.OrderedDictionary]::new()`
  to `[ordered]@{}` (case-insensitive) — eliminates key case collisions.
- Added `$multiTable` detection inside the `if ($refHits.Count -gt 0)` block:
  checks if any other target table from the same DB is referenced in the same script body.
- **GROUP BY scan**: skipped entirely when `$multiTable = true`.
- **Agg scan**: when `$multiTable = true`, only upgrades columns already present in the
  accumulator (i.e., columns confirmed to belong to this table via alias scan). When
  `$multiTable = false` (single-table script), runs unconditionally as before.

### Fix 3a — `Resolve-ProgrammableObjectOrder` (`SqlExtractCore.psm1`)
Added `| Select-Object -Unique` to `$objKeys` to deduplicate before topological sort.
Prevents duplicate files from being written during future extractions.

### Fix 3b — `Export-MockEnvironmentScript` (`SqlExtractDependencies.psm1`)
Added `$emittedObjects` (`HashSet[string]`, case-insensitive) per phase. Before including a
script, checks if `$s.object_name` was already emitted; skips the file if so. Handles
existing duplicate Phase3 files without requiring a re-extraction.

### Fix 4 — `linked_server_name` PropertyNotFoundStrict (`SqlExtractDependencies.psm1`)
`Where-Object { $_.linked_server_name }` threw under `Set-StrictMode -Version Latest` when
`CrossDbDeps` objects were sourced from the manifest JSON (no `linked_server_name` property).
Changed to `$_.PSObject.Properties['linked_server_name'] -and $_.linked_server_name`.

## Files Changed
- `Modules/SqlExtractDependencies.psm1`
  - `Get-StubColumnRefs`: case-insensitive accumulator + multi-table guard
  - `Export-MockEnvironmentScript`: `$emittedObjects` dedup + `PSObject.Properties` guard
- `Modules/SqlExtractCore.psm1`
  - `Resolve-ProgrammableObjectOrder`: `$objKeys | Select-Object -Unique`

## Deployment Results (WireCompliance mock, localhost)

| Error | Before CHG039 | After CHG039 |
|-------|--------------|--------------|
| Msg 207 (missing column) | 1068 | 641 |
| Msg 209 (ambiguous column) | 162 | **0** |
| Msg 2714 (already exists) | 215 | **0** |
| Msg 8117 (SUM on NVARCHAR) | 2 | **0** |
| Msg 8180/208 (temp table) | 4 | 2 (inherent) |

Remaining 641 Msg 207 come from 3-part cross-DB refs and bare columns in multi-table
SP bodies — both require live schema access and are a separate future work item.

## Test Result
195/195 Pester tests passing.
