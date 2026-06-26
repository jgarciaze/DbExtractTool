# CHG010 — Add Multi-Scope Deployment Options

**Date:** 2026-02-24
**Category:** Enhancement
**Status:** Applied

## Problem
The deploy script had no way to target a specific database — it always processed
all databases discovered in the source path. Users needing to re-deploy a single
database (e.g., after a partial failure or a schema change) had to either run the
full deployment or manually copy files to a temporary folder.

In addition, the manifest vs. flat mode was chosen automatically based on whether
`_deployment_manifest.json` existed — there was no explicit user control.

## Root Cause
`Get-DeployParameters` had no scope prompt, and `Deploy-FromFlatOutput` had no
filter parameter. Mode detection in `Main` was purely file-existence-based with no
user input.

## Files Modified
- `Scripts/Deploy-SqlExtract.ps1` — three sections modified:
  - `Get-DeployParameters`: new prompts for scope, DB names, folder validation,
    manifest toggle (with retry loop)
  - `Deploy-FromFlatOutput`: new `$DatabaseFilter` parameter + filter block
  - `Main`: updated mode detection, label, and dispatch call

## Solution Strategy
Introduce a `do-while` retry loop inside `Get-DeployParameters` that wraps the new
scope and manifest questions. This allows the script to loop back to Question 1
(scope selection) whenever input is invalid — a missing folder or a missing manifest
the user didn't expect. The filter is applied inside `Deploy-FromFlatOutput` after
folder discovery; the validation happens earlier at prompt time.

## Solution Example
```powershell
# New prompts added in Get-DeployParameters (Questions 5a–5c):
$scopeInput = Read-Host "Deploy scope - [A]ll / S(ingle) / L(ist)"
# → S: prompts for one DB name, validates folder exists
# → L: prompts for comma-separated names, validates all folders exist
# → missing folder: warns + asks E(nd) or C(ontinue = restart)

# Use manifest?
$manifestInput = Read-Host "Use deployment manifest? [Y]es / N(o)"
# → Y + manifest missing: warns + asks C(ontinue flat) or R(estart)

# New parameter in Deploy-FromFlatOutput:
[string[]]$DatabaseFilter = @()
# applied after folder discovery:
if ($DatabaseFilter.Count -gt 0) {
    $allDirs = @($allDirs | Where-Object { $DatabaseFilter -contains $_.Name })
}
```

## Summary
Users can now deploy all databases, a single named database, or a custom list —
with explicit manifest control and graceful retry when a database folder or manifest
is not found. All existing log and summary output (`_deploy_log.txt`,
`_deploy_summary.txt`) works unchanged for all modes.
