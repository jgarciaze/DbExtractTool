# CHG038 — Get-StubColumnRefs: Column→SQL-Type Ordered Map

## Problem
`Get-StubColumnRefs` returned a plain `string[]` of column names per table. All stub
columns were emitted as `NVARCHAR(255)`, causing `Msg 8117` failures at SP compile time
when stored procedures passed those columns to `SUM()`/`AVG()` aggregate functions.

## Root Cause
The accumulator was a `HashSet[string]` — it stored column names only, with no type
information. There was no mechanism to distinguish a text column from a numeric one.

## Solution
Rewrote `Get-StubColumnRefs` to return:
```
hashtable: { 'TABLE_UPPER' => [ordered]@{ col = 'SQL_TYPE' } }
```
Key changes:
- Accumulator changed from `HashSet[string]` to `[ordered]@{}` (case-insensitive ordered dict)
- Added **alias scan** (4-part ref → alias → `alias.col` → `NVARCHAR(255)`)
- Added **bare agg scan**: `SUM/AVG/MIN/MAX(col)` → `DECIMAL(18,2)` (unconditional overwrite)
- Added **bare GROUP BY scan**: bare column names → `NVARCHAR(255)` (only if not already captured)
- Final output sorted alphabetically per table

Updated all four consumers:
- `Invoke-CrossDbAvailabilityCheck` — replaced inline scan with `Get-StubColumnRefs` call
- `Export-MockEnvironmentScript` catch block — reads `col→type` map for `CREATE TABLE` defs
- `Export-StubRepairScript` — reads `col→type` map for `ALTER TABLE ADD COLUMN` stmts
- `Export-LostObjectsReport` — fixed `@($_).Count` → `$_.Count`

## Files Changed
- `Modules/SqlExtractDependencies.psm1` — `Get-StubColumnRefs` full rewrite; all consumers updated
- `Tests/SqlExtractDependencies.Tests.ps1` — 7 existing tests updated; 4 new tests added

## Test Result
195/195 Pester tests passing.
