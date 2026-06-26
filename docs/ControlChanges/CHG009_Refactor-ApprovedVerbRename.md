# CHG009 — Refactor: Rename Functions to Approved PowerShell Verbs

**Date:** 2026-02-24
**Category:** Refactoring
**Status:** Applied

## Problem
Every time the three extraction modules were imported, PowerShell emitted multiple
warnings:

```
WARNING: The names of some imported commands from the module 'SqlExtractCore' include
unapproved verbs that might make them less discoverable...
WARNING: Some imported command names contain one or more of the following restricted
characters: # , ( ) { } [ ] & - / \ $ ^ ; : " ' < > | ? @ ` * % + = ~
```

These are cosmetic warnings (code runs fine), but they add noise to extraction
run output and indicate non-compliance with PowerShell naming standards.

## Root Cause
- 16 functions used the unapproved verb `Generate-` (not in `Get-Verb` list)
- 2 functions used the unapproved verb `Build-`
- 1 function (`Generate-TableDDL-NoConstraints`) had an extra hyphen in the noun
  portion, triggering the restricted-character warning for command names

## Files Modified
- `Modules/SqlExtractCore.psm1` — 11 function definitions renamed + all internal
  call sites updated
- `Modules/SqlExtractPhased.psm1` — 6 function definitions renamed + all call sites
  (including cross-module calls to SqlExtractCore functions)
- `Modules/SqlExtractDependencies.psm1` — 1 function definition renamed
- `DBobjectExtract.ps1` — 2 cross-module call sites updated
- `InteractiveExtract.ps1` — 1 cross-module call site updated
- `Deploy-SqlExtract.ps1` — 1 cross-module call site updated
- `Backup SqlExtract/Deploy-SqlExtract.ps1` — 1 cross-module call site updated
- `ARCHITECTURE.md` — all function references updated to new names

## Solution Strategy
Replace `Generate-` and `Build-` with `New-` (the approved PowerShell verb for
"creates a resource") across all definitions and call sites using `replace_all`
edits. Rename `Generate-TableDDL-NoConstraints` to `New-TableDDLNoConstraints`
(removes both the unapproved verb and the extra hyphen in one rename).

## Solution Example
```powershell
# Before (18 functions affected — two representative examples)
function Generate-SchemaDDL { ... }
function Build-ConnectionString { ... }

$ddl = Generate-SchemaDDL -SchemaName $s.SchemaName
$connStr = Build-ConnectionString -Config $config

# After
function New-SchemaDDL { ... }
function New-ConnectionString { ... }

$ddl = New-SchemaDDL -SchemaName $s.SchemaName
$connStr = New-ConnectionString -Config $config
```

**Full rename map:**

| Old Name | New Name |
|---|---|
| `Generate-SchemaDDL` | `New-SchemaDDL` |
| `Generate-ScalarTypeDDL` | `New-ScalarTypeDDL` |
| `Generate-TableTypeDDL` | `New-TableTypeDDL` |
| `Generate-TableDDL` | `New-TableDDL` |
| `Generate-ForeignKeyDDL` | `New-ForeignKeyDDL` |
| `Generate-EmptyStoredProcedure` | `New-EmptyStoredProcedure` |
| `Generate-EmptyScalarFunction` | `New-EmptyScalarFunction` |
| `Generate-EmptyTableFunction` | `New-EmptyTableFunction` |
| `Generate-EmptyView` | `New-EmptyView` |
| `Generate-EmptyTrigger` | `New-EmptyTrigger` |
| `Generate-TableDDL-NoConstraints` | `New-TableDDLNoConstraints` |
| `Generate-PrimaryKeyDDL` | `New-PrimaryKeyDDL` |
| `Generate-UniqueConstraintDDL` | `New-UniqueConstraintDDL` |
| `Generate-CheckConstraintDDL` | `New-CheckConstraintDDL` |
| `Generate-DefaultConstraintDDL` | `New-DefaultConstraintDDL` |
| `Generate-IndexDDL` | `New-IndexDDL` |
| `Build-ConnectionString` | `New-ConnectionString` |
| `Build-DatabaseDependencyGraph` | `New-DatabaseDependencyGraph` |

## Summary
Renaming 18 functions to use the approved `New-` verb eliminates all PowerShell
import warnings, brings the modules into full compliance with `Get-Verb` standards,
and removes noise from extraction run output.
