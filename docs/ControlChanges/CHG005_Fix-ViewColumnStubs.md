# CHG005 — Fix View Column Stubs

**Date:** 2026-02-13 (approx)
**Category:** Bug Fix
**Status:** Applied

## Problem
Stub views (generated in E/stub mode) were emitted as `SELECT 1 AS PlaceholderColumn
WHERE 1 = 0`, with no real columns. Stored procedures and functions that referenced
specific columns from those views failed on deploy because the columns did not exist
in the stub.

## Root Cause
`New-EmptyView` was hardcoded to emit a single placeholder select — it had no access
to the real view schema. The extraction flows were not querying `sys.columns` for
views, so no column metadata was passed to the stub generator.

## Files Modified
- `Modules/SqlExtractCore.psm1` — added `Get-ViewColumnsQuery` function (queries
  `sys.views` + `sys.columns` with full type info); modified `New-EmptyView` to accept
  `$Columns` parameter; updated flat extraction flow (~line 1226) to query and pass
  view columns
- `Modules/SqlExtractPhased.psm1` — updated phased extraction flow (~line 393) to
  query view columns and pass them to `New-EmptyView`; reused `Format-ColumnDataType`
  for type formatting

## Solution Strategy
Introduce a new view-columns query (mirroring the existing table-columns query),
pass the results into `New-EmptyView`, and emit a `CAST(NULL AS type) AS [colname]`
stub for each column. Fall back to the placeholder if no columns are found.

## Solution Example
```powershell
# Before
function New-EmptyView {
    param([string]$SchemaName, [string]$ObjectName)
    return "CREATE VIEW [$SchemaName].[$ObjectName] AS SELECT 1 AS PlaceholderColumn WHERE 1 = 0;"
}

# After
function New-EmptyView {
    param([string]$SchemaName, [string]$ObjectName, [array]$Columns)
    if (-not $Columns -or $Columns.Count -eq 0) {
        return "CREATE VIEW [$SchemaName].[$ObjectName] AS SELECT 1 AS PlaceholderColumn WHERE 1 = 0;"
    }
    $colDefs = $Columns | ForEach-Object {
        $dt = Format-ColumnDataType -Col $_
        "CAST(NULL AS $dt) AS [$($_.ColumnName)]"
    }
    return @"
CREATE VIEW [$SchemaName].[$ObjectName]
AS
    SELECT $($colDefs -join ', ')
    WHERE 1 = 0;
"@
}
```

**Output example:**
```sql
CREATE VIEW [dbo].[AgencyView]
AS
    SELECT
        CAST(NULL AS int) AS [Id],
        CAST(NULL AS nvarchar(100)) AS [Name],
        CAST(NULL AS datetime2) AS [CreatedDate]
    WHERE 1 = 0;
```

## Summary
Querying and injecting real view column metadata into stub views ensures that
downstream objects referencing specific columns can deploy successfully, while
still avoiding dependency on actual view logic.
