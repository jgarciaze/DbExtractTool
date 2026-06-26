# CHG002 — Fix Double @@ Parameter Prefix

**Date:** 2026-02-13 (approx)
**Category:** Bug Fix
**Status:** Applied

## Problem
~40 deployment errors: `Incorrect syntax near '@@PinNumber'`, `'@@version'`, etc.
Stored procedure and function parameters were rendered with a double `@@` prefix
instead of a single `@`, causing invalid T-SQL syntax. The collision with SQL Server
system globals (e.g., `@@version`, `@@error`) made the errors particularly confusing.

## Root Cause
`sys.parameters.name` already includes the `@` prefix (e.g., `@PinNumber`).
The query in `Get-ProgrammableObjectsSignatureQuery` was concatenating an additional
`'@'` prefix on top: `'@' + p.name` → `@@PinNumber`. This occurred in three
sub-queries (for stored procedures, scalar functions, and table functions) with two
branches each (parameter definition + return type) — 6 total occurrences.

## Files Modified
- `Modules/SqlExtractCore.psm1` — `Get-ProgrammableObjectsSignatureQuery` (~line 359):
  removed `'@' +` prefix from all 6 parameter-name concatenations

## Solution Strategy
Remove the manually added `@` prefix from the query since `sys.parameters.name`
already includes it. No PowerShell code changes needed — SQL query only.

## Solution Example
```sql
-- Before
SELECT ... p.name + ' ' + TYPE_NAME(p.user_type_id) ...
-- rendered as: @@PinNumber nvarchar(50)

-- After
SELECT ... p.name + ' ' + TYPE_NAME(p.user_type_id) ...
-- rendered as: @PinNumber nvarchar(50)
```
*(The fix was removing the `'@' +` that prefixed `p.name` in the CONCAT expression.)*

## Summary
A one-character SQL fix — dropping the redundant `'@' +` — eliminated ~40 syntax
errors caused by double-prefixed parameter names in generated stored procedure DDL.
