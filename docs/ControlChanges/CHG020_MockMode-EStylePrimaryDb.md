# CHG020 - Use "E"-Style Stubs for Primary DB in Mock Mode + Fix SQL Execution Errors

## Problem

Three issues found in the generated mock environment SQL script (`*_mock_environment.sql`):

1. **Full body in primary DB**: Mock mode forced `ObjectBody = 'F'`, so STEP 5 embedded real
   production code (full SP/function/view definitions) instead of empty stubs. A mock
   environment only needs type signatures and column structures for compilation testing.

2. **SQL execution error - separator line**: The file-level `====...====` separator (lines 1
   and 6) had no `--` comment prefix. SQL Server tried to parse `=====` as SQL, throwing
   `Incorrect syntax near '='` at line 1.

3. **SQL execution error - SP EXEC stub**: `EXEC('CREATE PROCEDURE ... AS BEGIN END;')` caused
   `Incorrect syntax near ';'`. The trailing `;` after `END` inside the EXEC string failed
   the CREATE, making the subsequent ALTER also fail with `Invalid object name`.

4. **SQL execution error - exception message newline**: The catch block wrote
   `$_.Exception.Message` directly. Multi-line exception messages (e.g. `Cannot open
   database 'X'...\nLogin failed for user 'DOMAIN\user'.`) created un-commented SQL lines
   in the output. The second line `Login failed for user 'X'."` contained keyword `for` and
   apostrophes, triggering `Incorrect syntax near the keyword 'for'` and cascading
   `identifier too long` errors at and after the affected line.

## Root Cause

1. `DBobjectExtract.ps1` line 169: `$config.ObjectBody` was hardcoded to `'F'`
   for Mock mode.
2. `Export-MockEnvironmentScript`: `$sep = '=' * 100` produced plain `=` characters with no
   `--` prefix.
3. `Export-MockEnvironmentScript` STEP 2 'P' case: minimal EXEC stub used `AS BEGIN END;`
   (semicolon after `END` inside the EXEC string).
4. `Export-MockEnvironmentScript` STEP 2 catch block: `$_.Exception.Message` not sanitized.

## Files Modified

| File | Change |
|------|--------|
| `Scripts\DBobjectExtract.ps1` | `'F'` -> `'E'`; update 2 comments |
| `Modules\SqlExtractDependencies.psm1` | Fix `$sep`, fix EXEC stub, strip newlines from exception message, update header string |

## Solution Strategy

**Fix 1 (primary DB body):** Change `$config.ObjectBody = 'F'` to `$config.ObjectBody = 'E'`
for Mock mode. This makes `Invoke-PhasedDatabaseExtraction` use
`Get-ProgrammableObjectsSignatureQuery` (signatures only) instead of the full-body query,
so STEP 5 emits empty stubs identical in quality to the regular "E" extraction option.

**Fix 2 (separator):** Change `$sep = '=' * 100` to `$sep = "-- $('=' * 97)"`. Both
`$lines.Add($sep)` calls in the header block now emit valid SQL line comments.

**Fix 3 (EXEC stub):** Change `AS BEGIN END;` to `AS BEGIN RETURN 0; END` - removes the
trailing semicolon after END (consistent with the function EXEC stub pattern) and adds an
explicit RETURN so the minimal body is unambiguous.

**Fix 4 (exception message):** Chain `.Split([char]10)[0].TrimEnd([char]13)` on the
exception message to extract only the first line before any embedded newline, preventing
multi-line exception text from creating un-commented SQL lines.

## Solution Example

### Fix 1 - ObjectBody for Mock mode

**Before:**
```powershell
$config.ObjectBody = if ($dbChoice -eq 'M') { 'F' } else { 'N/A' }
```
**After:**
```powershell
$config.ObjectBody = if ($dbChoice -eq 'M') { 'E' } else { 'N/A' }
```

### Fix 2 - Separator

**Before (generates `====...====` without comment prefix):**
```powershell
$sep = '=' * 100
```
**After (generates `-- ===...===`):**
```powershell
$sep = "-- $('=' * 97)"
```

### Fix 3 - EXEC stub for SPs

**Before:**
```powershell
$lines.Add("    EXEC('CREATE PROCEDURE [$schm].[$name] AS BEGIN END;');")
```
**After:**
```powershell
$lines.Add("    EXEC('CREATE PROCEDURE [$schm].[$name] AS BEGIN RETURN 0; END');")
```

### Fix 4 - Exception message newline stripping

**Before:**
```powershell
$lines.Add("-- ERROR querying [$cdb]: $($_.Exception.Message)")
```
**After:**
```powershell
$lines.Add("-- ERROR querying [$cdb]: $($_.Exception.Message.Split([char]10)[0].TrimEnd([char]13))")
```

## Summary

Four fixes applied to make the mock environment script correctly use E-style stubs for all
programmable objects (both primary DB and cross-DB), and to ensure the generated SQL file
executes without syntax errors. The primary DB's SPs, functions, and views now emit the same
empty stub format as the cross-DB dependency stubs (parameter signatures, empty body, no
production logic). The file-level header separator is now a SQL comment. The SP minimal
EXEC stub uses an unambiguous `RETURN 0` body. Exception messages are single-line to prevent
un-commented SQL output. Parse check confirmed all 5 files clean after implementation.
