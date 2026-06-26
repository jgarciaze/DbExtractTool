# CHG015 — Fix Cross-DB Linked Server Dependency Detection

## Problem

Phase3 deployed 429 stored procedures in WireCompliance and Wiresearch that
reference `[SQLMAIN].[WireTransac].[dbo].ViewAgencyCompanyBrand` via linked
server. All 429 failed with:
```
The OLE DB provider "MSOLEDBSQL19" for linked server "SQLMAIN" does not
contain the table ""WireTransac"."dbo"."ViewAgencyCompanyBrand"".
```
The view existed in the deployment package but was deployed LATER because
WireTransac was incorrectly classified as Level 3 (last in Phase3), while
WireCompliance was Level 0 (first). The SPs tried to reference the view before
WireTransac Phase3 had run.

## Root Cause

`sys.sql_expression_dependencies` does not reliably populate
`referenced_database_name` for 4-part linked server references
(`[server].[database].[schema].[object]`). When the linked server is remote or
unresolvable at extraction time, SQL Server sets `referenced_server_name` but
leaves `referenced_database_name = NULL`. The existing cross-DB dependency
query filters on `WHERE dep.referenced_database_name IS NOT NULL`, so all
4-part linked server references were silently dropped from the dependency graph.

Result: WireCompliance appeared to have no dependencies on WireTransac, so the
topological sort placed it at Level 0. In Phase3, Level 0 databases deploy
first — before WireTransac (Level 3) creates the views those SPs need.

## Files Modified

- `Modules\SqlExtractCore.psm1`
  - Added `Get-CrossDbLinkedServerScanQuery` after `Get-CrossDbSynonymQuery`
- `Modules\SqlExtractDependencies.psm1`
  - Added 3rd scan block in `Get-AllCrossDbDependencies` after the synonym scan

## Solution Strategy

Add a text-scan pass to `Get-AllCrossDbDependencies`. After the existing
`sys.sql_expression_dependencies` and synonym scans, fetch the full SQL module
definition text from `sys.sql_modules` for each database and regex-search for
the 4-part bracketed pattern `[server].[database].[schema].[object]`. Extract
the database name (2nd bracket component), filter to databases in the
deployment set, deduplicate per source-object + target-db pair, and append
as `dependency_source = 'linked_server_scan'` entries. These flow through the
existing `New-DatabaseDependencyGraph` and topological sort without changes.

## Solution Example

```powershell
# New function in SqlExtractCore.psm1
function Get-CrossDbLinkedServerScanQuery {
    return @"
SELECT o.name AS referencing_object, m.definition AS module_text
FROM sys.sql_modules m
INNER JOIN sys.objects o ON o.object_id = m.object_id
WHERE o.is_ms_shipped = 0 AND o.type IN ('P','V','FN','IF','TF','TR');
"@
}

# 3rd scan block in Get-AllCrossDbDependencies (SqlExtractDependencies.psm1)
$lsPattern = '\[[^\]]+\]\.\[([^\]]+)\]\.\[[^\]]+\]\.\[[^\]]+\]'
$hits = [regex]::Matches($row.module_text, $lsPattern, IgnoreCase)
# Group 1 = database name; filter to known DBs; dedup; append to $allDeps
```

## Summary

WireCompliance and Wiresearch reference WireTransac views via 4-part linked
server names that were invisible to the dependency detector. Adding a module
text scan ensures these dependencies are captured so the topological sort
places WireTransac before WireCompliance/Wiresearch in Phase3. After
re-extracting, the 429 SP failures should drop to 0.
