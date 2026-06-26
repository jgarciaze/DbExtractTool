# CHG016 — Add Dependency Analysis Mode to DBobjectExtract.ps1

## Problem

There was no way to produce a structured human-readable dependency report for
one or more databases without running a full extraction. Users needed a fast
way to inspect:
- E/R structure (tables, FK chains, deployment order)
- Internal object dependencies (views, SPs, functions, triggers referencing
  other objects within the same database)
- Cross-database dependencies — both outgoing (objects this DB references
  externally) and incoming (objects in other DBs that reference this DB)

## Root Cause

The extraction script (`DBobjectExtract.ps1`) had only one
operational mode: extract DDL scripts. No analysis-only mode existed.

## Files Modified

- `Scripts\DBobjectExtract.ps1`
  - Added prompt 4: Mode — [E]xtraction / D(ependency Analysis)
  - In Analysis mode: collects database list + output folder, returns early
  - Renumbered existing prompts 4→5, 5→6, 6→7, 7→8, 8→9
  - Updated config summary block to be mode-aware
  - Added dispatch: if Mode='D' → `Invoke-DependencyAnalysisMode`
  - Added `Resolve-AnalysisDatabaseList` helper function
  - Added `Invoke-DependencyAnalysisMode` function

- `Modules\SqlExtractCore.psm1`
  - Added `Get-TableListQuery` (returns all non-system tables)
  - Added `Get-ProgrammableObjectListQuery` (returns views/SPs/functions/triggers)

- `Modules\SqlExtractDependencies.psm1`
  - Added `Export-DependencyAnalysisReport` function

## Solution Strategy

Added a new top-level mode selection immediately after prompt 3 (Trust Server
Certificate). Selecting `D` bypasses all extraction-specific prompts and asks
only for database list and output folder.

`Invoke-DependencyAnalysisMode` calls `Export-DependencyAnalysisReport` for
each database. That function reuses 100% of existing query infrastructure:
- `Get-TableListQuery` + `Get-ForeignKeysQuery` → Section 1 (E/R)
- `Resolve-TableOrder` → FK-based deployment levels
- `Get-ProgrammableObjectListQuery` + `Get-ObjectDependenciesQuery` → Section 2
- `Get-CrossDbDependenciesQuery` + `Get-CrossDbSynonymQuery`
  + `Get-CrossDbLinkedServerScanQuery` → Section 3 outgoing
- Reverse scan of AllDatabases → Section 3 incoming

Output file per database: `<Database>_dependency_analysis.txt`

## Solution Example

```
# New prompt flow (Analysis mode):
1. SQL Server Instance
2. Authentication
3. Trust Server Certificate
4. Mode — [E]xtraction / D(ependency Analysis) → user presses D
   Database(s) to analyze — name, comma-separated list, or Enter for all
   Output folder path

# New prompt flow (Extraction mode — unchanged behavior):
1. SQL Server Instance
2. Authentication
3. Trust Server Certificate
4. Mode — [E]xtraction / D(ependency Analysis) → user presses E (or Enter)
5. Database extraction - [D]ependency-aware / S(ingle)
6. Object types
7. Object body
8. Output folder path
9. Export deployment manifest
```

## Summary

Users can now run `DBobjectExtract.ps1`, choose `D` at the
mode prompt, and receive one structured report per database listing all E/R
relationships, internal object dependencies, and cross-database references
(outgoing and incoming) without generating any DDL scripts.

## Verification

1. Run `DBobjectExtract.ps1`, choose `D` at mode prompt
2. Enter `WireCompliance` as the database, enter an output folder
3. Open `WireCompliance_dependency_analysis.txt` — confirm:
   - Executive summary counts match SQL object counts
   - Section 1 shows FK chain levels
   - Section 2 shows per-object internal deps grouped by type
   - Section 3.1 shows cross-DB outgoing refs including linked server refs
   - Section 3.2 shows incoming refs from other scanned databases
