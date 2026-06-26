# CHG008 — Fix Invoke-FastQuery Single-Element Array Unrolling

**Date:** 2026-02-24
**Category:** Bug Fix
**Status:** Applied

## Problem
5 deployment errors: `Cannot find the data type 'AgencyInfoShortArrayUpdate'` and
similar. The Marketing database had 1 user-defined type (UDT) that was never
extracted — no `Types/` folder was created for that database. WireSecurity databases
with single UDTs were similarly affected.

## Root Cause
PowerShell unrolls single-element arrays on `return`. `Invoke-FastQuery` builds
`$results = @()`, appends 1 row, then returns it — PowerShell unwraps it to a bare
`[PSCustomObject]`. When these jobs run inside `Start-Job` (separate process),
deserialized objects can lose intrinsic members like `.Count`. As a result:
`$types.Count` returned `$null` → `$null -gt 0` evaluated to `$false` → the entire
Types extraction block was silently skipped.

## Files Modified
- `Modules/SqlExtractPhased.psm1` — `Invoke-PhasedDatabaseExtraction`: wrapped all
  12 `Invoke-FastQuery` result assignments in `@(...)` (schemas, types, tableTypeCols,
  tables, allColumns, allConstraints, allFKs, allIndexes, progObjects, deps,
  viewColumns)
- `Modules/SqlExtractCore.psm1` — `Invoke-DatabaseExtraction`: wrapped all 12
  `Invoke-FastQuery` result assignments in `@(...)` (same set of queries)

## Solution Strategy
Force every `Invoke-FastQuery` result into an array by wrapping each assignment in
`@(...)`. This guarantees `.Count` always works regardless of whether the result
is 0 rows, 1 row, or many rows — and regardless of deserialization context.

## Solution Example
```powershell
# Before — single row result unrolls to PSCustomObject, .Count may be $null in jobs
$types = Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName `
    -Query (Get-UserDefinedTypeQuery)
if ($types -and $types.Count -gt 0) { ... }  # skipped when Count is $null

# After — always an array, .Count is always reliable
$types = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName `
    -Query (Get-UserDefinedTypeQuery))
if ($types -and $types.Count -gt 0) { ... }  # works correctly for 0, 1, or N rows
```

## Summary
Wrapping all `Invoke-FastQuery` assignments in `@(...)` ensures single-row query
results remain arrays across `Start-Job` process boundaries, fixing the silent skip
of UDT extraction for databases with exactly one user-defined type.
