# CHG022 – Fix Duplicate CREATE DATABASE from Case-Insensitive DB Name Handling

## Problem

The generated mock environment script contained 3 duplicate `CREATE DATABASE [WIRESEARCH]` statements for the same logical database. SQL Server database names are case-insensitive, but three dependency scan sources return the same DB name with different casing:

| Source | Column / Method | Example returned |
|---|---|---|
| `sys.sql_expression_dependencies` | `referenced_database_name` | `WIRESEARCH` |
| `sys.synonyms` via `PARSENAME()` | case from synonym definition | `WireSearch` |
| Module text regex scan | case from programmer's code | `wiresearch` |

PowerShell's `Select-Object -Unique` uses `Object.Equals()` which is **case-sensitive**, so `"WIRESEARCH"`, `"WireSearch"`, `"wiresearch"` were not deduplicated — all three passed into `$allDbsToCreate`, producing 3 `CREATE DATABASE` blocks.

A secondary issue: PowerShell hashtables use case-sensitive keys by default, causing `$depsByDb` to accumulate separate entries per casing variant and miss stub objects on lookup.

## Root Cause Locations

| File | Lines | Issue |
|---|---|---|
| `SqlExtractDependencies.psm1` | 153–155 | Linked-server scan: `$targetDb` not normalized, `-eq` / `-notcontains` are case-sensitive |
| `SqlExtractDependencies.psm1` | 787–789 | `Export-MockEnvironmentScript`: `-Unique` and `-ne $PrimaryDatabase` are case-sensitive |
| `SqlExtractDependencies.psm1` | 806–816 | `$depsByDb` hashtable keys use raw (mixed-case) `target_database` |
| `DBobjectExtract.ps1` | 362–365 | `Invoke-MockSingleDbExtraction`: same `-Unique` / `-ne` case-sensitivity |

## Changes

### Modules/SqlExtractDependencies.psm1

**Lines 153–155** — Normalize `$targetDb` to uppercase before comparisons; use `-ieq`:
```powershell
$targetDb = $hit.Groups[1].Value.ToUpper()
if ($targetDb -ieq $db) { continue }
if (($Databases | ForEach-Object { $_.ToUpper() }) -notcontains $targetDb) { continue }
```

**Lines 787–791** — Normalize before `-Unique` and compare against `.ToUpper()`:
```powershell
$crossDbNames = @($CrossDbDeps |
    Select-Object -ExpandProperty target_database |
    ForEach-Object { if ($_) { $_.ToUpper() } } |
    Select-Object -Unique |
    Where-Object { $_ -and $_ -ne $PrimaryDatabase.ToUpper() })
```

**Lines 806–816** — Use normalized `$dbKey` as hashtable key:
```powershell
$dbKey = $dep.target_database.ToUpper()
if (-not $depsByDb.ContainsKey($dbKey)) { ... }
$depsByDb[$dbKey].Add(...)
```

### DBobjectExtract.ps1

**Lines 362–367** — Same normalization as above for `$crossDbNames`:
```powershell
$crossDbNames = @($outgoingDeps |
    Select-Object -ExpandProperty target_database |
    ForEach-Object { if ($_) { $_.ToUpper() } } |
    Select-Object -Unique |
    Where-Object { $_ -and $_ -ne $dbName.ToUpper() })
```

## Result

All `target_database` values are normalized to uppercase before any deduplication, comparison, or hashtable operation. The generated mock environment script now produces exactly one `CREATE DATABASE` block and one stub section per logical cross-DB database, regardless of how different sources cased the name.
