# CHG012 — Fix Phased Output Dispatch in Deploy Main

**Date:** 2026-02-24
**Category:** Bug Fix
**Status:** Applied

## Problem
Deploying a single database from a D-mode (phased) extraction output failed with:
```
Mode: Single DB: WireCompliance
No database folders found in source path.
```
The deployment completed immediately with 0 scripts executed.

## Root Cause
`$isPhased` detection was added in CHG011 only inside `Get-DeployParameters`
(for folder existence validation). It was never wired into `Main`'s dispatch logic.

`Main` still routed to `Deploy-FromFlatOutput` whenever `$isManifestMode` was false
(e.g. user answered "N" to the manifest question, or manifest wasn't found).
`Deploy-FromFlatOutput` explicitly filters out `Phase*` directories:
```powershell
Where-Object { $_.Name -notlike 'Phase*' -and $_.Name -notlike '_*' }
```
For a D-mode source path, this left zero directories — hence "No database folders found."

`Deploy-FromFlatOutput` is fundamentally incompatible with phased extraction output
because all file paths are nested as `Phase1_Structure\DbName\Subfolder\file.sql`.
Only `Deploy-FromManifest` can navigate those paths (it reads them directly from
`_deployment_manifest.json`).

## Files Modified
- `Scripts/Deploy-SqlExtract.ps1` — `Main` function:
  - Added `$isPhased` detection via `Test-Path Phase1_Structure`
  - Added error + abort when phased output has no manifest
  - `$isManifestMode` now set based on structure type, not just user preference
  - Updated mode/structure labels in console output

## Solution Strategy
Detect the extraction structure type in `Main` by checking for `Phase1_Structure\`.
For phased output, always force manifest mode and abort with a clear message if the
manifest is missing. For flat output, preserve the existing user-preference logic.

## Solution Example
```powershell
# Before — mode decided purely by user preference; phased structure ignored
$isManifestMode = $config.UseManifest -and (Test-Path $manifestPath)

# After — structure type drives the decision
$isPhased = Test-Path (Join-Path $sourcePath 'Phase1_Structure')
if ($isPhased) {
    if (-not (Test-Path $manifestPath)) {
        Write-Host "ERROR: Phased output requires _deployment_manifest.json" -ForegroundColor Red
        return
    }
    $isManifestMode = $true       # always manifest for phased output
} else {
    $isManifestMode = $config.UseManifest -and (Test-Path $manifestPath)
}
```

## Summary
Phased (D-mode) extraction output is now always deployed via `Deploy-FromManifest`
regardless of the user's manifest preference, and a clear error is shown if the
manifest file is missing. Flat output behavior is unchanged.
