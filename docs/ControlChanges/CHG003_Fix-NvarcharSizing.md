# CHG003 — Fix NVARCHAR Sizing (Byte Length vs Character Length)

**Date:** 2026-02-13 (approx)
**Category:** Bug Fix
**Status:** Applied

## Problem
~20 deployment errors: `The size (8000) given to the parameter exceeds the maximum
allowed (4000)`. NVARCHAR and NCHAR parameters were emitted with byte counts instead
of character counts, causing SQL Server to reject sizes above 4000.

## Root Cause
`sys.parameters.max_length` stores the byte length, not the character length.
For NVARCHAR (2 bytes per character), `nvarchar(4000)` has `max_length = 8000`.
The query was casting `max_length` directly to the size string without dividing
by 2 for Unicode types. This affected both parameter definitions and scalar
function return types in `Get-ProgrammableObjectsSignatureQuery`.

## Files Modified
- `Modules/SqlExtractCore.psm1` — `Get-ProgrammableObjectsSignatureQuery` (~line 359):
  split the size CASE expression into separate branches for Unicode vs non-Unicode
  types; added `/ 2` division for NVARCHAR and NCHAR

## Solution Strategy
Split the single varchar/nvarchar CASE block into two branches: one for Unicode
types that divides `max_length` by 2, and one for non-Unicode types that uses the
raw value. Apply the same fix to all 6 size expressions (2 branches × 3 object types).

## Solution Example
```sql
-- Before (all string types treated the same)
CASE WHEN TYPE_NAME(p.user_type_id) IN ('varchar', 'nvarchar', 'char', 'nchar')
    THEN '(' + CAST(p.max_length AS VARCHAR) + ')'
END
-- nvarchar(4000) → rendered as nvarchar(8000) ❌

-- After (Unicode types divided by 2)
CASE
    WHEN TYPE_NAME(p.user_type_id) IN ('nvarchar', 'nchar')
        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX'
                        ELSE CAST(p.max_length / 2 AS VARCHAR) END + ')'
    WHEN TYPE_NAME(p.user_type_id) IN ('varchar', 'char', 'varbinary')
        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX'
                        ELSE CAST(p.max_length AS VARCHAR) END + ')'
END
-- nvarchar(4000) → rendered as nvarchar(4000) ✓
```

## Summary
Dividing `max_length` by 2 for NVARCHAR/NCHAR columns in the signature query
eliminated ~20 "size exceeds maximum" errors for stored procedure and function
parameters.
