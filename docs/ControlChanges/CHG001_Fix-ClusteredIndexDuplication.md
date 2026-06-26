# CHG001 — Fix Clustered Index Duplication

**Date:** 2026-02-13 (approx)
**Category:** Bug Fix
**Status:** Applied

## Problem
~35 deployment errors: `Cannot create more than one clustered index on table`.
The PRIMARY KEY constraint was emitted without an explicit CLUSTERED/NONCLUSTERED
keyword, so SQL Server defaulted it to CLUSTERED. Tables that also had a separate
clustered index ended up with two clustered indexes — which is illegal.

## Root Cause
`Get-TableConstraintsQuery` did not join `sys.indexes`, so it had no knowledge of
whether a PK/UQ constraint was backed by a CLUSTERED or NONCLUSTERED index.
`New-PrimaryKeyDDL` and `New-UniqueConstraintDDL` therefore always emitted bare
`PRIMARY KEY (cols)` with no index type qualifier.

## Files Modified
- `Modules/SqlExtractCore.psm1` — `Get-TableConstraintsQuery`: added JOIN to
  `sys.indexes` to retrieve `IndexType` (CLUSTERED / NONCLUSTERED) for each constraint
- `Modules/SqlExtractPhased.psm1` — `New-PrimaryKeyDDL`: added `$IndexType` parameter;
  `New-UniqueConstraintDDL`: same pattern; callers updated to pass `-IndexType`

## Solution Strategy
Extend the constraint query to carry index-type metadata, then propagate it into the
DDL generator functions so each constraint emits the correct keyword.

## Solution Example
```powershell
# Before
function New-PrimaryKeyDDL {
    param([string]$SchemaName, [string]$TableName, [string]$ConstraintName, [string]$KeyColumns)
    return "ALTER TABLE [$SchemaName].[$TableName] ADD CONSTRAINT [$ConstraintName] PRIMARY KEY ($KeyColumns);"
}

# After
function New-PrimaryKeyDDL {
    param([string]$SchemaName, [string]$TableName, [string]$ConstraintName, [string]$KeyColumns, [string]$IndexType)
    $idxType = if ($IndexType -eq 'NONCLUSTERED') { 'NONCLUSTERED ' } else { 'CLUSTERED ' }
    return "ALTER TABLE [$SchemaName].[$TableName] ADD CONSTRAINT [$ConstraintName] PRIMARY KEY ${idxType}($KeyColumns);"
}
```

## Summary
Adding index-type metadata to the constraint query and passing it to the DDL
generators eliminated the ~35 "cannot create more than one clustered index" errors.
