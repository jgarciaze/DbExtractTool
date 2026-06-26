# CHG011 — Fix Folder Validation for Phased Extraction Output

**Date:** 2026-02-24
**Category:** Bug Fix
**Status:** Applied

## Problem
When using Single or List scope on a D-mode (phased) extraction output, the script
incorrectly reported database folders as missing:

```
WARNING: The following database folder(s) were not found in the source path:
  - WireCompliance
Source path: C:\DDLScriptsNew
```

The database `WireCompliance` existed but was nested inside `Phase1_Structure\`.

## Root Cause
Two bugs introduced in CHG010:

**Bug A (validation):** The folder check always looked for `$sourcePath\{DbName}`
directly — correct for flat output, but wrong for phased output where databases
live at `$sourcePath\Phase1_Structure\{DbName}`.

**Bug B (dispatch):** Single/List scope was hardcoded to `Deploy-FromFlatOutput`
regardless of manifest. `Deploy-FromFlatOutput` excludes `Phase*` folders, so
it could never find or deploy databases from a phased extraction output.

## Files Modified
- `Scripts/Deploy-SqlExtract.ps1`:
  - `Get-DeployParameters` (~line 89): smarter validation detects phased vs flat
  - `Deploy-FromManifest` (~line 334): added `$DatabaseFilter` parameter + skip logic
  - `Main` (~line 649): removed `DeployScope -eq 'A'` restriction from `$isManifestMode`
  - `Main` (~line 688): passes `$config.DatabaseFilter` to `Deploy-FromManifest`

## Solution Strategy
Detect the extraction structure type by checking for the `Phase1_Structure`
subdirectory. For phased output, scan Phase* subfolders to validate DB existence.
For dispatch, allow manifest mode for all scopes (not just All) and pass the filter
down to `Deploy-FromManifest` to skip databases outside the requested set.

## Solution Example
```powershell
# Before (Bug A) — always checks root level
$missingFolders = @($databaseFilter | Where-Object {
    -not (Test-Path (Join-Path $sourcePath $_))
})

# After — detects structure and checks correct path
$isPhased = Test-Path (Join-Path $sourcePath 'Phase1_Structure')
$missingFolders = @($databaseFilter | Where-Object {
    $dbName = $_
    if ($isPhased) {
        -not (Get-ChildItem -Path $sourcePath -Directory -Filter 'Phase*' |
              Where-Object { Test-Path (Join-Path $_.FullName $dbName) } |
              Select-Object -First 1)
    } else {
        -not (Test-Path (Join-Path $sourcePath $dbName))
    }
})

# Before (Bug B) — manifest only for scope=A
$isManifestMode = $config.UseManifest -and ($config.DeployScope -eq 'A') -and (Test-Path $manifestPath)

# After — manifest applies to all scopes; filter passed through
$isManifestMode = $config.UseManifest -and (Test-Path $manifestPath)
# ...
$result = Deploy-FromManifest ... -DatabaseFilter $config.DatabaseFilter
```

## Summary
Single/List scope now correctly validates and deploys databases from both flat and
phased extraction outputs. For phased output (D-mode), the manifest is used with
a database filter so only the requested database(s) are processed.
