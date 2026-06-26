# CHG031 — Fix: PropertyNotFoundStrict in Export-DeploymentManifest

**Date:** 2026-03-12
**Author:** Jonathan Garcia
**Files Changed:** `Modules/SqlExtractDependencies.psm1`
**Pester Impact:** 0 regressions (170/170 passing after fix)

---

## Problem

When `DBobjectExtract.ps1` was run in Dependency-aware mode (`-ExtractionMethod D`) with
`-ExportManifest Y` against a full 50-database instance, the manifest export threw:

```
The property 'Count' cannot be found on this object.
At C:\DbExtractTool\Modules\SqlExtractDependencies.psm1:263 char:37
+     foreach ($level in $DbLevels) { $totalDbs += $level.Count }
```

**Root cause:**

`$DbLevels` is an array-of-arrays returned by `Invoke-TopologicalSortWithLevels` via
`Resolve-DatabaseOrder`. When a deployment level contains exactly **one** database,
PowerShell's pipeline/return unwrapping collapses the single-element inner array to a
bare string. Calling `.Count` on a bare string fails under `Set-StrictMode -Version Latest`.

This is the same pattern fixed in CHG029, but in a different function that was previously
untested with production data (the manifest export path was not exercised in the extraction
trial because `-ExportManifest Y` was not passed).

**Why unit tests did not catch it:**

The unit test for `Export-DeploymentManifest` constructs `$DbLevels` via a literal:
```powershell
$script:dbLevels = @(, @('AppDB'))
```
The `@(, @('AppDB'))` syntax explicitly preserves the inner array structure. Real production
data flows through a pipeline where single-element arrays are unwrapped — a type-system
difference not exercised by the test.

---

## Fix

### Change 1 — Line 263: `$totalDbs` accumulation

```powershell
# Before
foreach ($level in $DbLevels) { $totalDbs += $level.Count }

# After
foreach ($level in $DbLevels) { $totalDbs += @($level).Count }
```

### Change 2 — Line 287: `$DbDependsOn[$db]` dependency check (preemptive)

```powershell
# Before
if ($DbDependsOn.ContainsKey($db) -and $DbDependsOn[$db].Count -gt 0) {

# After
if ($DbDependsOn.ContainsKey($db) -and @($DbDependsOn[$db]).Count -gt 0) {
```

### Change 3 — Line 399 in `Export-DeploymentOrder`: `$depList` after pipeline sort

```powershell
# Before
$depStr = if ($depList.Count -gt 0) { ... } else { ... }

# After
$depStr = if (@($depList).Count -gt 0) { ... } else { ... }
```

`$depList` is built by `$depList | Select-Object -Unique | Sort-Object` — a pipeline that
returns a single string when only one dependency exists, losing the array wrapper.

---

## Behavior After Fix

`Export-DeploymentManifest` completes without error regardless of whether any deployment
level contains one or many databases, and regardless of whether any database has one or
many dependencies.

---

## Verified By

Pester: 170/170 passing after fix.
Command B re-run (phased extraction with `-ExportManifest Y`) completes and produces
`_deployment_manifest.json` — to be confirmed by user re-run.
