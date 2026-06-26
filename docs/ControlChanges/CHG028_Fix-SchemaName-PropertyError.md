# CHG028 – Fix PropertyNotFoundStrict: SchemaName in Dependency Analysis

**Date:** 2026-03-11
**Author:** Jonathan Garcia
**Status:** Applied

---

## Problem

Running `DBobjectExtract.ps1` in Dependency Analysis mode threw:

```
The property 'SchemaName' cannot be found on this object.
At C:\DbExtractTool\Modules\SqlExtractCore.psm1:794
```

Strict mode (`Set-StrictMode -Version Latest`) prevents accessing a property that does not
exist on the current object. The error fires inside `Resolve-TableOrder` when it tries to
read `.SchemaName` from each element of its `$Tables` parameter.

---

## Root Cause

`Export-DependencyAnalysisReport` in `SqlExtractDependencies.psm1` (lines 575–577) was
pre-converting `$tables` (an array of PSCustomObjects with `.SchemaName`/`.TableName`)
into an array of formatted strings before passing them to `Resolve-TableOrder`:

```powershell
# Before — passes strings, not PSCustomObjects
$tableKeys   = @($tables | ForEach-Object { "$($_.SchemaName).$($_.TableName)" })
$orderedTables = @(Resolve-TableOrder -Tables $tableKeys -ForeignKeys $fks)
```

`Resolve-TableOrder` (SqlExtractCore.psm1:793–810) expects PSCustomObjects and immediately
accesses `.SchemaName` and `.TableName` on each element to build its internal `$tableMap`.
Passing plain strings caused the `PropertyNotFoundStrict` error.

The function already performs the PSCustomObject → `"schema.table"` string conversion
internally (line 808), so the pre-conversion in SqlExtractDependencies.psm1 was
both redundant and destructive.

---

## Fix

**File:** `C:\DbExtractTool\Modules\SqlExtractDependencies.psm1`

Remove the `$tableKeys` pre-conversion line and pass `$tables` directly:

```powershell
# After — passes PSCustomObjects as Resolve-TableOrder expects
$orderedTables = @(Resolve-TableOrder -Tables $tables -ForeignKeys $fks)
```

`$tables` is populated earlier in the same function via:
```powershell
$tables = @(Invoke-FastQuery ... -Query (Get-TableListQuery))
```
`Invoke-FastQuery` returns PSCustomObjects with `.SchemaName` and `.TableName` — exactly
what `Resolve-TableOrder` requires.

The downstream code that consumes `$orderedTables` (lines 591–614) uses it as an array
of strings, which is correct because `Resolve-TableOrder` returns sorted string keys in
`"schema.table"` format.

---

## Files Changed

| File | Change |
|------|--------|
| `Modules/SqlExtractDependencies.psm1` | Removed `$tableKeys` pre-conversion; pass `$tables` directly to `Resolve-TableOrder` |

---

## Verification

```powershell
# Unit test suite — all 170 tests must still pass
Invoke-Pester C:\DbExtractTool\Tests -Output Minimal
# Result: Tests Passed: 170, Failed: 0

# Live verification — Dependency Analysis must complete without error
.\Scripts\DBobjectExtract.ps1 -Server <server> -Database <db> -DependencyAnalysis
# Expected: completes and writes _dependency_analysis.txt with FK-ordered table list
```
