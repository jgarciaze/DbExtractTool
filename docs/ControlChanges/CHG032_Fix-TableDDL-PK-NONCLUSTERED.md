# CHG032 — Fix: "Cannot create more than one clustered index" in New-TableDDL

**Date:** 2026-03-12
**Author:** Jonathan Garcia
**Files Changed:** `Modules/SqlExtractCore.psm1`
**Pester Impact:** 0 regressions (170/170 passing after fix)

---

## Problem

When `Deploy-SqlExtract.ps1` ran in flat mode against a real extracted database
(Run 3 of the deploy trial), SQL Server rejected several table creation scripts:

```
Error: Cannot create more than one clustered index on table 'dbo.TableName'.
Drop the existing clustered index 'PK_TableName' before creating another.
```

**Root cause:**

`New-TableDDL` emitted `PRIMARY KEY` (or `UNIQUE`) constraints without specifying
`CLUSTERED` or `NONCLUSTERED`. SQL Server defaults a `PRIMARY KEY` without either
keyword to `CLUSTERED`. If the same table also has a separate clustered index on
a different column (e.g., a date column), SQL Server raises a conflict because only
one clustered index is allowed per table.

The constraint query (`Get-TableConstraintsQuery`) already returns `IndexType`
(`CLUSTERED` or `NONCLUSTERED`) for each constraint. That value was not being used
when building the DDL.

---

## Fix

**File:** `Modules/SqlExtractCore.psm1`
**Function:** `New-TableDDL`
**Location:** Constraint DDL assembly block (lines ~979-981)

```powershell
# Before
$type    = if ($con.ConstraintType -eq 'PK') { 'PRIMARY KEY' } else { 'UNIQUE' }
$colDefs += "    CONSTRAINT [$($con.ConstraintName)] $type ($($con.KeyColumns))"

# After
$type      = if ($con.ConstraintType -eq 'PK') { 'PRIMARY KEY' } else { 'UNIQUE' }
$clustered = if ($con.IndexType -eq 'CLUSTERED') { ' CLUSTERED' } else { ' NONCLUSTERED' }
$colDefs  += "    CONSTRAINT [$($con.ConstraintName)] $type$clustered ($($con.KeyColumns))"
```

---

## Behavior After Fix

`New-TableDDL` now emits the correct `CLUSTERED` or `NONCLUSTERED` keyword for
every `PRIMARY KEY` and `UNIQUE` constraint, matching the source server's index
configuration. Tables with a clustered index on a non-PK column deploy without error.

---

## Note on Phased Extraction

This fix applies only to `New-TableDDL` (flat mode). In phased mode, `New-TableDDLNoConstraints`
is used for Phase1_Structure — PK constraints go to Phase2_Constraints as
`ALTER TABLE ADD CONSTRAINT PRIMARY KEY CLUSTERED/NONCLUSTERED`, where the
`CLUSTERED/NONCLUSTERED` keyword is emitted by a separate query. CHG032 is not
needed for the phased path.

---

## Verified By

Pester: 170/170 passing after fix.
Run 3 (Live + Flat + Single DB): WireCompliance deployed successfully after fix.
