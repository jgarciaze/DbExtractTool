# CHG018 — Fix Cross-DB Login Failures in Mock Mode

## Problem

Running Mock single-DB mode (option M) produced 3 identical red login errors:
```
Exception calling "Open" with "0" argument(s):
"Cannot open database "WireTransfers" requested by the login. The login failed."
At SqlExtractCore.psm1:84 char:9
```
The mock extraction aborted before generating the dependency report and mock SQL script.

## Root Cause

`Invoke-MockSingleDbExtraction` passed both the primary DB and cross-DB databases to
`Export-DependencyAnalysisReport` via `$analysisDbs = @($dbName) + $crossDbNames`.

Inside `Export-DependencyAnalysisReport`, the "incoming refs" scan loop iterated over
the cross-DB databases and called `Invoke-FastQuery` 3 times each (expression deps,
synonym deps, module text scan) with no try/catch. Since the user's login has no access
to those cross-DB databases, each call threw a `SqlException` that terminated the function.

## Files Modified

| File | Change |
|------|--------|
| `Scripts\DBobjectExtract.ps1` | `$analysisDbs = @($dbName)` only (not `+ $crossDbNames`) |
| `Modules\SqlExtractDependencies.psm1` | try/catch wrapping incoming-refs loop body |

## Solution Strategy

**Fix 1 (primary):** In `Invoke-MockSingleDbExtraction`, restrict `$analysisDbs` to only
the primary database. In Mock mode, cross-DB databases are outgoing dependencies — they
are never callers of the primary DB and are typically inaccessible. The report still
captures all outgoing cross-DB refs by scanning the primary DB directly.

**Fix 2 (defensive):** In `Export-DependencyAnalysisReport`, wrap all 3 `Invoke-FastQuery`
calls in the incoming-refs `foreach` loop inside a `try/catch`. When a database is
inaccessible, a NOTE line is added to the report and the loop continues to the next DB.
This protects all modes (D and M) from inaccessible databases in the analysis set.

## Solution Example

### Fix 1 — Before
```powershell
$analysisDbs = @($dbName) + $crossDbNames
```
### Fix 1 — After
```powershell
$analysisDbs = @($dbName)
```

### Fix 2 — Before
```powershell
foreach ($otherDb in ($AllDatabases | Where-Object { $_ -ine $Database })) {
    $otherExpr = @(Invoke-FastQuery ... -Database $otherDb ... | Where-Object ...)
    $otherSyn  = @(Invoke-FastQuery ... -Database $otherDb ... | Where-Object ...)
    $otherMod  = @(Invoke-FastQuery ... -Database $otherDb ...)
    $seenIn = @{}
    ...
}
```
### Fix 2 — After
```powershell
foreach ($otherDb in ($AllDatabases | Where-Object { $_ -ine $Database })) {
    $otherExpr = @(); $otherSyn = @(); $otherMod = @()
    try {
        $otherExpr = @(Invoke-FastQuery ... -Database $otherDb ... | Where-Object ...)
        $otherSyn  = @(Invoke-FastQuery ... -Database $otherDb ... | Where-Object ...)
        $otherMod  = @(Invoke-FastQuery ... -Database $otherDb ...)
    } catch {
        $lines += "  NOTE: [$otherDb] incoming ref scan skipped (cannot connect: ...)"
        continue
    }
    $seenIn = @{}
    ...
}
```

## Summary

Two-part fix eliminates cross-DB login errors in Mock mode. Fix 1 prevents the scan from
targeting inaccessible databases entirely. Fix 2 adds resilience to `Export-DependencyAnalysisReport`
so it never aborts due to an inaccessible database in the analysis set. Parse check
confirmed all 4 files clean after implementation.
