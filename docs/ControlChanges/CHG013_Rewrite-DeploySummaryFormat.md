# CHG013 — Rewrite Write-DeploySummary to Match SummaryModel Format

## Problem

`Write-DeploySummary` produced a plain, minimally-formatted text file with 7
generic error categories and no per-script timestamps. The output did not match
the professional, structured format required by the team's reporting standard
(modeled in `SummaryModel\deploy_errors_categorized.txt`).

## Root Cause

The original function was a first-pass implementation focused on correctness, not
presentation. It used hardcoded regex buckets that matched internal extraction
bugs (CHG002–CHG007) rather than real SQL Server deployment error patterns. It
also had no `Mode` label in the header and captured no execution timestamps.

## Files Modified

- `Scripts\Deploy-SqlExtract.ps1`
  - Line ~433: Added `Time` property to error object in `Deploy-FromManifest`
  - Line ~557: Added `Time` property to error object in `Deploy-FromFlatOutput`
  - Lines ~582–586: Added `[string]$Mode = ''` parameter to `Write-DeploySummary`
  - Lines ~591–700: Full rewrite of `Write-DeploySummary` body
  - Line ~834: Added `-Mode $modeName` to `Write-DeploySummary` call in `Main`

## Solution Strategy

1. **Add `Time` capture** at each error recording point so the summary can show
   per-script execution timestamps (`HH:mm:ss`).
2. **Add `Mode` parameter** to `Write-DeploySummary` and pass `$modeName` from
   `Main`, so the header displays the deployment structure and scope.
3. **Rewrite the function body** to produce:
   - 100-char `====` header with Target / Date / Mode
   - EXECUTIVE SUMMARY section with right-aligned numeric metrics
   - ERROR DISTRIBUTION BY CATEGORY table (count + %)
   - Per-category detail sections with script path + `[HH:MM:SS]` + `>> error`
4. **Replace 7 old categories with 14** that match real SQL Server deployment
   errors. First-match wins; CAT14 is the catch-all.

## Solution Example

**Before (error recording):**
```powershell
$errorList += [PSCustomObject]@{ Script = $relPath; Error = $result.Error }
```

**After:**
```powershell
$errorList += [PSCustomObject]@{ Script = $relPath; Error = $result.Error; Time = (Get-Date -Format 'HH:mm:ss') }
```

**Before (summary header):**
```
============================================
         DEPLOYMENT SUMMARY
============================================
Date:      2026-02-24 17:30:00
```

**After:**
```
====================================================================================================
DEPLOYMENT ERROR REPORT - CATEGORIZED
Target: localhost,1433  |  Date: 2026-02-24  |  Mode: Phased (D-mode) | Single DB: WireCompliance
====================================================================================================
```

## Summary

Rewrote `Write-DeploySummary` to exactly replicate the SummaryModel report
format: 100-char separators, aligned executive summary metrics, error
distribution table with percentages, and per-category sections with
timestamps. Added 14 SQL-Server-specific error categories covering the most
common deployment failure patterns (linked server, object exists, column/type
mismatch, FK conflicts, permissions, syntax errors).
