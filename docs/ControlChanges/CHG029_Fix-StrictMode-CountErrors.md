# CHG029 – Fix All PropertyNotFoundStrict .Count Errors Under Strict Mode

**Date:** 2026-03-11
**Author:** Jonathan Garcia
**Status:** Applied

---

## Problem

After enabling `Set-StrictMode -Version Latest` in all modules (absent in the original
`FromClaude` codebase), a series of `PropertyNotFoundStrict` errors surfaced during live
end-to-end trial runs. The pattern is identical in every case: PowerShell's `Where-Object`,
`Sort-Object`, and similar pipeline cmdlets return a bare PSCustomObject (not an array) when
the pipeline produces exactly one result. Under strict mode, calling `.Count` on a bare
PSCustomObject throws `PropertyNotFoundStrict` because PSCustomObject has no `.Count` property.

Additionally, variables used in `finally` blocks must be initialized before the `try` block
under strict mode, and `if`-expression assignments in PowerShell can unwrap single-element
arrays, requiring direct variable assignment inside `if` blocks.

---

## Root Cause — Original Code Without Strict Mode

The `FromClaude` original folder had no `Set-StrictMode` or `$ErrorActionPreference = 'Stop'`.
All these bugs existed in the original code but were silently handled by PowerShell's lenient
behavior (`.Count` on `$null` returns `$null`, treating it as zero-length). The current version
added strict mode as a quality improvement, which correctly surfaces these latent bugs.

---

## Fixes Applied

### Fix 1 — `SqlExtractCore.psm1`: `$reader` not initialized before `try` block
**Line ~86**
```powershell
# Before
try {
    $connection.Open()
    $reader = $command.ExecuteReader()
    ...
finally {
    if ($reader) { $reader.Close() }   # ERROR: $reader not set if Open() throws

# After
$reader = $null
try {
    $connection.Open()
    $reader = $command.ExecuteReader()
    ...
finally {
    if ($reader) { $reader.Close() }   # Safe
```

### Fix 2 — `SqlExtractCore.psm1`: `$successCount`/`$failCount` pipeline `.Count`
**Lines 38-39** in `Write-FinalSummary`
```powershell
# Before
$successCount = ($Results | Where-Object { $_.Success }).Count
$failCount    = ($Results | Where-Object { -not $_.Success }).Count

# After
$successCount = @($Results | Where-Object { $_.Success }).Count
$failCount    = @($Results | Where-Object { -not $_.Success }).Count
```

### Fix 3 — `SqlExtractCore.psm1`: `$filtered.Count` in `Resolve-ProgrammableObjectOrder`
**Line ~818**
```powershell
# Before
$filtered = $Objects | Where-Object { $TypeFilter -contains $_.ObjectType.Trim() }
if (-not $filtered -or $filtered.Count -eq 0) { return @() }

# After
$filtered = @($Objects | Where-Object { $TypeFilter -contains $_.ObjectType.Trim() })
if ($filtered.Count -eq 0) { return @() }
```

### Fix 4 — `SqlExtractCore.psm1`: Array-wrapping pipeline results used with `.Count`
In `Invoke-DatabaseExtraction`:
```powershell
# sortedTableKeys, sortedFKs, viewOrder, fnOrder, spOrder, triggers
$sortedTableKeys = @(Resolve-TableOrder -Tables $tables -ForeignKeys $allFKs)
$sortedFKs = @($allFKs | Sort-Object ...)
$viewOrder = @(Resolve-ProgrammableObjectOrder ...)
$fnOrder   = @(Resolve-ProgrammableObjectOrder ...)
$spOrder   = @(Resolve-ProgrammableObjectOrder ...)
$triggers  = @($progObjects | Where-Object { ... } | Sort-Object ...)
```

### Fix 5 — `SqlExtractPhased.psm1`: Same pattern in `Invoke-PhasedDatabaseExtraction`
Same `@()` wrapping applied to `$sortedTableKeys`, `$sortedFKs`, `$viewOrder`, `$fnOrder`,
`$spOrder`, and `$triggers`.

### Fix 6 — `SqlExtractDependencies.psm1`: `$deps` if-expression unwrapping
**Line ~687** in `Export-DependencyAnalysisReport`

PowerShell's `if` expression pipelines its block output, unwrapping single-element arrays
on assignment. Direct assignment inside the `if` block preserves the array:
```powershell
# Before (if-expression unwraps single-element @() on assignment)
$deps = if ($depMap.ContainsKey($fullName)) { @($depMap[$fullName]) } else { @() }

# After (direct assignment preserves the array)
$deps = @()
if ($depMap.ContainsKey($fullName)) { $deps = @($depMap[$fullName]) }
```

### Fix 7 — `SqlExtractDependencies.psm1`: `$tableParents` pipeline `.Count`
**Line ~596**
```powershell
# Before
($tableParents[$t] | Where-Object { -not $placed.ContainsKey($_) }).Count -eq 0

# After
(@($tableParents[$t] | Where-Object { -not $placed.ContainsKey($_) })).Count -eq 0
```

### Fix 8 — `SqlExtractDependencies.psm1`: `$outgoingAll` pipeline `.Count`
**Lines ~729-730**
```powershell
# Before
$cnt    = ($outgoingAll | Where-Object { $_.target_database -ieq $tDb }).Count
$objCnt = ($outgoingAll | Where-Object { ... } | Select-Object -Unique).Count

# After
$cnt    = @($outgoingAll | Where-Object { $_.target_database -ieq $tDb }).Count
$objCnt = @($outgoingAll | Where-Object { ... } | Select-Object -Unique).Count
```

---

## Files Changed

| File | Changes |
|------|---------|
| `Modules/SqlExtractCore.psm1` | Fixes 1, 2, 3, 4 |
| `Modules/SqlExtractPhased.psm1` | Fix 5 |
| `Modules/SqlExtractDependencies.psm1` | Fixes 6, 7, 8 |

---

## Verification

### Unit Tests
```powershell
Invoke-Pester C:\DbExtractTool\Tests -Output Minimal
# Result: Tests Passed: 170, Failed: 0
```

### Live End-to-End Trial (all 6 mode combinations passed)

| Run | Mode | Result |
|-----|------|--------|
| 1 | DBobjectExtract -Mode D (Dependency Analysis, 50 DBs) | PASSED — 50/50 reports written |
| 2 | DBobjectExtract -Mode E -ExtractionMethod S -ObjectBody E | PASSED — 452 objects |
| 3 | DBobjectExtract -Mode E -ExtractionMethod S -ObjectBody F | PASSED — 452 objects |
| 4 | DBobjectExtract -Mode E -ExtractionMethod D (all 50 DBs, phased) | PASSED — 5,032 objects, 0 failures |
| 5 | DBobjectExtract -Mode E -ExtractionMethod M (Mock, WireCompliance) | PASSED — 670 objects + mock script |
| 6 | InteractiveExtract -ExtractionMethod S | PASSED — 452 objects |
