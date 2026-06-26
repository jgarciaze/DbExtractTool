# CHG040 -- Security Input Validation

## Problem

Four injection vectors existed in the codebase:

1. **Connection string injection** in `Invoke-FastQuery` (SqlExtractCore.psm1 line 80):
   `$connStr = $ConnectionString + "Database=$Database;"` -- a database name like `master;Password=X;` injects arbitrary ADO.NET connection string properties.

2. **Connection string injection** in `Invoke-SqlDDL` (Deploy-SqlExtract.ps1 line 461): same pattern.

3. **Instance name injection** in `New-ConnectionString` (SqlExtractCore.psm1 line 59):
   `Server=$($Config.OriginInstance)` -- no format validation.

4. **SQL literal injection** in `Initialize-TargetDatabase` (Deploy-SqlExtract.ps1 line 526):
   `WHERE name = N'$DbName'` -- no single-quote escaping.

## Solution

### New validation functions (SqlExtractCore.psm1)

- `Assert-SafeDatabaseName`: regex `'^[\w\s\-\.]+$'`, max 128 chars, rejects `;`, `'`, `..`, `/`, `\`
- `Assert-SafeInstanceName`: regex `'^[\w\.\\\-]+(,\d+)?$'` -- allows `host`, `host\instance`, `host.fqdn`, `host,port`

### Call sites

- `Invoke-FastQuery`: calls `Assert-SafeDatabaseName` before connection string concatenation
- `Invoke-SqlDDL` (Deploy): calls `Assert-SafeDatabaseName` before connection string concatenation
- `New-ConnectionString`: calls `Assert-SafeInstanceName` before `Server=` assignment
- `Initialize-TargetDatabase` (Deploy): applies `$DbName -replace "'", "''"` as defense-in-depth

### Exports

Both functions added to `SqlExtractCore.psd1` FunctionsToExport.

## Files Changed
- `Modules/SqlExtractCore.psm1` -- new Assert-SafeDatabaseName, Assert-SafeInstanceName functions
- `Modules/SqlExtractCore.psd1` -- updated FunctionsToExport
- `Scripts/Deploy-SqlExtract.ps1` -- validation call in Invoke-SqlDDL, SQL escaping in Initialize-TargetDatabase
- `Tests/SqlExtractCore.Tests.ps1` -- 20 new tests (12 for database name, 7 for instance name, 1 for integration)

## Test Result
215/215 Pester tests passing.
