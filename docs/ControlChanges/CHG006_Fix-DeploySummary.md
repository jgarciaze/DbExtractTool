# CHG006 — Fix Deploy Summary (Grouped Error Reporting)

**Date:** 2026-02-13 (approx)
**Category:** Bug Fix / Enhancement
**Status:** Applied

## Problem
The deployment log (`_deploy_log.txt`) was a flat chronological list mixing success
and error lines. There was no error summary, no grouping by error type, and no easy
way to identify patterns across many failures. Users had to manually parse the log
to understand the error distribution.

## Root Cause
`Deploy-FromManifest` and `Deploy-FromFlatOutput` had no error collection logic —
errors were written to the log inline and discarded. The main orchestration had no
summary generation step. The result was an unstructured 500+ line log when errors
were present.

## Files Modified
- `Deploy-SqlExtract.ps1` — both deployment functions (`Deploy-FromManifest`,
  `Deploy-FromFlatOutput`): added `$errorList` array, error accumulation, and
  `Errors` property on return objects; added new `Write-DeploySummary` function;
  updated the main orchestration block to call the summary writer

## Solution Strategy
Accumulate errors into a structured list during deployment, then post-process them:
group by error category (using regex pattern matching), sort by frequency, and write
a human-readable `_deploy_summary.txt` alongside the flat log.

## Solution Example
```powershell
# Before — errors logged inline, no collection
foreach ($script in $scripts) {
    $result = Invoke-SqlScript ...
    if (-not $result.Success) {
        Write-Log "FAIL: $relPath — $($result.Error)"
    }
}

# After — errors collected and returned
$errorList = @()
foreach ($script in $scripts) {
    $result = Invoke-SqlScript ...
    if (-not $result.Success) {
        Write-Log "FAIL: $relPath — $($result.Error)"
        $errorList += [PSCustomObject]@{ Script = $relPath; Error = $result.Error }
    }
}
return [PSCustomObject]@{ ...; Errors = $errorList }
```

**Output `_deploy_summary.txt` example:**
```
=== DEPLOYMENT SUMMARY ===
Date: 2026-02-13  |  Duration: 5.2 min
Total: 523  |  OK: 515  |  Failed: 8

--- Duplicate Clustered Index (3 errors) ---
  Phase1_Structure\Marketing\Tables\0012_dbo.DailyAgencyWires.sql
    Cannot create more than one clustered index...

--- Invalid Syntax near ')' (3 errors) ---
  Phase1_Structure\WireSecurity\Tables\0004_dbo.Wires.sql
    Incorrect syntax near ')'...
```

## Summary
Adding structured error collection and a categorized summary report made it possible
to identify error patterns at a glance, directly driving the prioritization of the
remaining fixes in this project.
