# CHG021 – Fix Mock Mode: Full Primary DB, E-Style Cross-DB Stubs

## Problem

CHG020 incorrectly forced `ObjectBody = 'E'` for the **primary/target database** when running Mock mode (M). This caused the primary DB's Phase 3 programmable objects (stored procedures, functions, views) to be extracted as empty stubs instead of full production definitions.

The intended behaviour is:
- **Primary/target DB** → Full bodies (`ObjectBody = 'F'`) — real production DDL
- **Cross-DB dependencies** → E-style stubs (parameter signatures + empty body)

## Root Cause

In `DBobjectExtract.ps1`, line 169, CHG020 changed:

```powershell
# CHG020 (wrong):
$config.ObjectBody = if ($dbChoice -eq 'M') { 'E' } else { 'N/A' }
```

Cross-DB stub generation inside `Export-MockEnvironmentScript` never reads `$Config.ObjectBody` — it always calls `New-EmptyStoredProcedure`, `New-EmptyView`, etc. directly. So changing ObjectBody to 'E' only affected the primary DB extraction, not the cross-DB stubs.

## Changes

### DBobjectExtract.ps1

1. **Line 169** — Reverted ObjectBody for M mode from `'E'` to `'F'`:
   ```powershell
   $config.ObjectBody = if ($dbChoice -eq 'M') { 'F' } else { 'N/A' }
   ```

2. **Line 349** — Updated section header to reflect full extraction:
   ```powershell
   Write-SectionHeader "Extracting: $dbName (Full)"
   ```

### Modules/SqlExtractDependencies.psm1

3. **Line 778** — Updated the generated mock script's header comment:
   ```powershell
   $lines.Add("-- Contents  : Primary DB (full objects) + cross-DB dependencies (E-style stubs)")
   ```

## Result

| Scope | ObjectBody | Output |
|---|---|---|
| Primary DB – Phase 1 (Structure) | F – Full | Real table DDL, types, schemas |
| Primary DB – Phase 2 (Constraints) | F – Full | Real PKs, FKs, indexes |
| Primary DB – Phase 3 (Programmable) | F – Full | Real SP/function/view bodies from `OBJECT_DEFINITION()` |
| Cross-DB stubs | Hardcoded E-style | Parameter signatures + `RETURN 0` / `WHERE 1 = 0` |

The mock environment SQL script now contains the full target database alongside lightweight compilable stubs for all cross-DB dependencies.
