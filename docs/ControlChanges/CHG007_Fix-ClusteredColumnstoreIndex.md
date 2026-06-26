# CHG007 — Fix Clustered Columnstore Index DDL

**Date:** 2026-02-24
**Category:** Bug Fix
**Status:** Applied

## Problem
3 deployment errors: `Incorrect syntax near ')'`.
Clustered Columnstore Indexes (CCIs) such as `CCI_DailyAgencyWires` were emitted
with an empty column list and the wrong index type:

```sql
CREATE NONCLUSTERED INDEX [CCI_DailyAgencyWires]
    ON [dbo].[DailyAgencyWires] ()
    INCLUDE (...);
```

Both `()` (empty column list) and `NONCLUSTERED` are invalid for a columnstore.

## Root Cause
- CCI indexes have no key columns — `Get-IndexesQuery` returns `NULL` for `KeyColumns`
  via `STUFF()` — so the DDL generators emitted `($null)` → `()`
- `New-IndexDDL` used `if ($IndexType -eq 'CLUSTERED')` (exact match), so
  `CLUSTERED COLUMNSTORE` fell through to the NONCLUSTERED branch

## Files Modified
- `Modules/SqlExtractPhased.psm1` — `New-IndexDDL`: added columnstore early-return
  guard before the normal index logic
- `Modules/SqlExtractCore.psm1` — `New-TableDDL`: added columnstore branch in the
  inline index loop (same logic)

## Solution Strategy
Detect `COLUMNSTORE` in `IndexType` using `-match` before entering the normal index
path. Emit the correct DDL directly — no column list, no INCLUDE, no semicolon
after a parenthesized clause.

## Solution Example
```powershell
# Before — no columnstore check, always emits ()
$idxType = if ($Index.IndexType -eq 'CLUSTERED') { 'CLUSTERED ' } else { 'NONCLUSTERED ' }
$ddl = "CREATE ${unique}${idxType}INDEX [$($Index.IndexName)]`n    ON [$SchemaName].[$TableName] ($($Index.KeyColumns))"

# After — columnstore handled first
if ($Index.IndexType -match 'COLUMNSTORE') {
    return "CREATE $($Index.IndexType) INDEX [$($Index.IndexName)]`n    ON [$SchemaName].[$TableName];"
}
$idxType = if ($Index.IndexType -eq 'CLUSTERED') { 'CLUSTERED ' } else { 'NONCLUSTERED ' }
$ddl = "CREATE ${unique}${idxType}INDEX [$($Index.IndexName)]`n    ON [$SchemaName].[$TableName] ($($Index.KeyColumns))"
```

**Correct output:**
```sql
CREATE CLUSTERED COLUMNSTORE INDEX [CCI_DailyAgencyWires]
    ON [dbo].[DailyAgencyWires];
```

## Summary
Adding a `-match 'COLUMNSTORE'` guard before the normal index path eliminated the 3
empty-parenthesis syntax errors and ensured CCI indexes are emitted with the correct
type and no column clause.
