# CHG019 — Improve Mock Stub Quality to Match "E" (Empty Stub) Option

## Problem

The mock environment script generated minimal, non-compilable stubs for cross-DB objects:
- Tables: `CREATE TABLE [sch].[name] ([_mock_id] INT NULL)` — wrong columns
- Views: `CREATE VIEW ... AS SELECT NULL AS [_mock_col]` — no real column structure
- SPs: `CREATE PROCEDURE ... AS BEGIN RETURN; END` — no parameter signatures
- Functions: `CREATE FUNCTION ... RETURNS INT AS BEGIN RETURN 0; END` — no parameters

Primary DB views and SPs that reference these objects failed to compile because column
names and parameter types did not match the real objects.

## Root Cause

`Export-MockEnvironmentScript` used hardcoded generic stubs via `EXEC()` strings instead
of querying the actual column and parameter metadata from the cross-DB databases.

## Files Modified

| File | Change |
|------|--------|
| `Modules\SqlExtractCore.psm1` | Added `o.object_id` to `Get-MockObjectsQuery` |
| `Modules\SqlExtractDependencies.psm1` | Rewrote STEP 2 stub generation in `Export-MockEnvironmentScript` |

## Solution Strategy

**Fix 1:** Add `o.object_id` to `Get-MockObjectsQuery`'s SELECT so downstream code can
join column and signature metadata by object ID (not just by name).

**Fix 2:** Replace the STEP 2 stub generation logic with a 4-query approach:
1. `Get-MockObjectsQuery` — object list (type + object_id)
2. `Get-TableColumnsQuery` — ALL table columns for the cross-DB DB (filtered by object_id)
3. `Get-ViewColumnsQuery` — ALL view columns (filtered by object_id)
4. `Get-ProgrammableObjectsSignatureQuery` — ALL SP/function signatures (filtered by object_id)

Build `object_id`-keyed lookup maps, then for each referenced object call the existing
DDL generation functions already used by the "E" extraction option:
- `New-TableDDLNoConstraints` — full columns, identity, no constraints (Phase 1 style)
- `New-EmptyView` — `CAST(NULL AS type) AS [col]` for every column, `WHERE 1 = 0`
- `New-EmptyStoredProcedure` — full `@param type` list, `RETURN 0`
- `New-EmptyScalarFunction` — full params + correct `RETURNS type`
- `New-EmptyTableFunction` — full params, placeholder TABLE output

For views, SPs, and functions, the CREATE-stub-then-ALTER pattern is used because SQL
Server requires these DDL statements to be the first in their batch.

If the cross-DB database is inaccessible (caught by the existing try/catch), the function
falls back to the error comment and manual stub note — no change to that path.

## Solution Example

### Before — Table stub
```sql
IF OBJECT_ID(N'[dbo].[TableName]') IS NULL
    EXEC('CREATE TABLE [dbo].[TableName] ([_mock_id] INT NULL)');
GO
```

### After — Table stub (proper columns)
```sql
IF OBJECT_ID(N'[dbo].[TableName]') IS NULL
CREATE TABLE [dbo].[TableName]
(
    [AgencyId] INT IDENTITY(1,1) NOT NULL,
    [AgencyName] NVARCHAR(200) NOT NULL,
    [IsActive] BIT NOT NULL
);
GO
```

### Before — View stub
```sql
IF OBJECT_ID(N'[dbo].[ViewName]', 'V') IS NULL
    EXEC('CREATE VIEW [dbo].[ViewName] AS SELECT NULL AS [_mock_col];');
GO
```

### After — View stub (proper columns)
```sql
IF OBJECT_ID(N'[dbo].[ViewName]', 'V') IS NULL
    EXEC('CREATE VIEW [dbo].[ViewName] AS SELECT NULL AS [_mock];');
GO
ALTER VIEW [dbo].[ViewName]
AS
    SELECT
        CAST(NULL AS INT) AS [AgencyId],
        CAST(NULL AS NVARCHAR(200)) AS [AgencyName],
        CAST(NULL AS NVARCHAR(100)) AS [CompanyName]
    WHERE 1 = 0;
GO
```

## Summary

Cross-DB mock stubs now have the same quality as the "E" body option in regular extraction.
Tables show all real columns with correct types and identity. Views show all real columns
as typed NULLs. SPs and functions include the correct parameter signatures. The existing
try/catch fallback still handles inaccessible databases gracefully. Parse check confirmed
all 4 files clean after implementation.
