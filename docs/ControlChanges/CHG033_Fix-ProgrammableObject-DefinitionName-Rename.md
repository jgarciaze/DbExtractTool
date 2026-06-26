# CHG033 — Fix: Renamed Objects Deploy with Original Name (sp_rename / __OLD pattern)

**Date:** 2026-03-12
**Author:** Jonathan Garcia
**Files Changed:** `Modules/SqlExtractCore.psm1`, `Modules/SqlExtractPhased.psm1`
**Pester Impact:** 0 regressions (170/170 passing after fix)

---

## Problem

When `Deploy-SqlExtract.ps1` ran in flat mode (Run 3), SQL Server raised "object
already exists" errors for several stored procedures:

```
Error: There is already an object named 'dbo.ConfigParam_Delete' in the database.
```

Multiple backup procedures (suffixed `__OLD`, `_BACKUP`, `_OLDmmddyyyy`) failed
with the same underlying name, blocking the transaction.

**Root cause:**

When developers create a backup copy of a procedure via `sp_rename`, SQL Server
records the new name in `sys.objects.name` but does **not** update the stored
procedure definition text in `sys.sql_modules`. `OBJECT_DEFINITION()` returns the
original `CREATE PROCEDURE dbo.OriginalName` statement — the definition the
procedure was first created with.

The extraction tool uses `$obj.Definition` (which calls `OBJECT_DEFINITION()`)
directly for Views, Functions, StoredProcedures, and Triggers. When two or more
objects share the same original definition name (e.g., the current procedure and
several `__OLD` backups made from it), every one of them generates a script
containing `CREATE PROCEDURE dbo.OriginalName`. Deploying them sequentially causes
a collision after the first one succeeds.

---

## Fix

### New Helper Function — `Repair-ObjectDefinitionName`

Added to `Modules/SqlExtractCore.psm1` (before `Format-FileContent`):

```powershell
function Repair-ObjectDefinitionName {
    param([string]$Definition, [string]$SchemaName, [string]$ObjectName)
    $canonical = "[$SchemaName].[$ObjectName]"
    $pattern = '(?i)(CREATE\s+(?:OR\s+ALTER\s+)?(?:PROCEDURE|PROC|FUNCTION|VIEW|TRIGGER)\s+)(\[[^\]]+\]\.|\w+\.)?(\[[^\]]+\]|\w+)'
    return [regex]::Replace($Definition, $pattern, ('${1}' + $canonical))
}
```

The regex matches:
- `CREATE` (or `CREATE OR ALTER`) followed by object type keyword
- An optional schema qualifier (bracketed or plain)
- The object name (bracketed or plain)

It replaces whatever name appears in the definition with the canonical
`[SchemaName].[ObjectName]` from `sys.objects` — the authoritative current name.

### Application in `SqlExtractCore.psm1` — `Invoke-DatabaseExtraction`

All 4 `$isFullBody` call sites changed from:

```powershell
$ddl = $obj.Definition
```

To:

```powershell
$ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName
```

Applies to: Views, Functions, StoredProcedures, Triggers.

### Application in `SqlExtractPhased.psm1`

Same 4 call sites updated identically:
- Views (line ~436)
- Functions (line ~456)
- StoredProcedures (line ~479)
- Triggers (line ~493)

---

## Behavior After Fix

Every extracted programmable object script now contains `CREATE ... [SchemaName].[ObjectName]`
matching the object's current name in `sys.objects`, regardless of how many times it
was renamed via `sp_rename`. Backup procedures (`__OLD`, `_BACKUP`, date-suffix copies)
each get their own correct name and deploy independently without collision.

---

## Verified By

Pester: 170/170 passing after fix.
Run 3 (re-run after fix): WireCompliance deployed 0 object-name collision errors.
Run 8 (Live + Manifest + All): 5,032 scripts deployed across 43 databases — 0 object-name
collision errors.
