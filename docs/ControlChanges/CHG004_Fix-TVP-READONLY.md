# CHG004 — Fix TVP READONLY Keyword

**Date:** 2026-02-13 (approx)
**Category:** Bug Fix
**Status:** Applied

## Problem
~40 deployment errors: `Msg 2323: Table-valued parameter ... must be declared
with the READONLY option`. Stored procedures that accept table-valued parameters
(TVPs) were generated without the required `READONLY` keyword, making the DDL
syntactically invalid.

## Root Cause
`Get-ProgrammableObjectsSignatureQuery` was not distinguishing TVP parameters from
scalar parameters. It applied the same size/type formatting to all parameters.
TVP parameters have `is_table_type = 1` in `sys.types` and require no size
specification — only the type name followed by `READONLY`.

## Files Modified
- `Modules/SqlExtractCore.psm1` — `Get-ProgrammableObjectsSignatureQuery` (~line 359):
  added INNER JOIN to `sys.types` (aliased `tp`) on `p.user_type_id`; added outer
  CASE to detect `tp.is_table_type = 1` and emit the TVP form; applied to all three
  sub-queries (stored procedures, scalar functions, table functions)

## Solution Strategy
Join the parameter query to `sys.types` to detect table-type parameters, then emit
a specialized TVP form (`TypeName READONLY`) instead of the standard scalar form.
The existing OUTPUT detection moves into the inner CASE (non-TVP branch only).

## Solution Example
```sql
-- Before (no TVP detection)
SELECT ...
    p.name + ' ' + TYPE_NAME(p.user_type_id) + <size logic>
    + CASE WHEN p.is_output = 1 THEN ' OUTPUT' ELSE '' END
-- @AgencyList AgencyInfoShortArrayUpdate  ← missing READONLY ❌

-- After (TVP branch added)
SELECT ...
    CASE WHEN tp.is_table_type = 1
        THEN p.name + ' ' + TYPE_NAME(p.user_type_id) + ' READONLY'
    WHEN p.is_output = 1
        THEN p.name + ' ' + TYPE_NAME(p.user_type_id) + <size logic> + ' OUTPUT'
    ELSE
        p.name + ' ' + TYPE_NAME(p.user_type_id) + <size logic>
    END
-- @AgencyList AgencyInfoShortArrayUpdate READONLY  ✓
```

## Summary
Adding a TVP detection join and a dedicated `READONLY` branch to the parameter
query eliminated ~40 "must be declared with READONLY" errors for stored procedures
that accept table-valued parameters.
