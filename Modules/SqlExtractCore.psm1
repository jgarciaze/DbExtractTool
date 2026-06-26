#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# ============================================================
# SqlExtractCore.psm1
# Shared foundation module for SQL Server database object
# extraction scripts. Contains connection helpers, SQL queries,
# dependency resolution, DDL generators, file writing, and
# single-database extraction core.
# ============================================================

#region ============ Console Output Helpers ============

function Write-Banner {
    [CmdletBinding()] param()
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    Write-Host ""
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host "  SQL Server Database Object Extraction" -ForegroundColor Cyan
    Write-Host "  Started: $timestamp" -ForegroundColor Cyan
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host ""
}

function Write-SectionHeader {
    [CmdletBinding()]
    param([string]$Title, [ConsoleColor]$Color = 'Yellow')
    Write-Host ""
    Write-Host "--- $Title ---" -ForegroundColor $Color
}

function Write-FinalSummary {
    [CmdletBinding()]
    param(
        [array]$Results,
        [datetime]$StartTime,
        [string]$OutputPath
    )
    $totalDuration = (Get-Date) - $StartTime
    $totalObjects = ($Results | Where-Object { $_.Success } | Measure-Object -Property ObjectCount -Sum).Sum
    $successCount = @($Results | Where-Object { $_.Success }).Count
    $failCount = @($Results | Where-Object { -not $_.Success }).Count

    Write-Host ""
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host "  EXTRACTION COMPLETE" -ForegroundColor Cyan
    Write-Host "  Total Objects: $totalObjects" -ForegroundColor Green
    Write-Host "  Databases OK: $successCount  Failed: $failCount" -ForegroundColor $(if ($failCount -gt 0) { 'Yellow' } else { 'Green' })
    Write-Host "  Duration: $([math]::Round($totalDuration.TotalMinutes, 2)) minutes" -ForegroundColor Green
    Write-Host "  Output: $OutputPath" -ForegroundColor Cyan
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host ""
}

#endregion

#region ============ SQL Connection Helpers ============

function Assert-SafeDatabaseName {
    [CmdletBinding()]
    param([string]$Name)

    if ([string]::IsNullOrWhiteSpace($Name)) {
        throw "Database name cannot be null or empty."
    }
    if ($Name.Length -gt 128) {
        throw "Database name exceeds 128 characters: '$Name'"
    }
    if ($Name -match '[;'']' -or $Name -match '\.\.' -or $Name -match '[/\\]') {
        throw "Database name contains invalid characters: '$Name'"
    }
    if ($Name -notmatch '^[\w\s\-\.]+$') {
        throw "Database name contains disallowed characters: '$Name'"
    }
}

function Assert-SafeInstanceName {
    [CmdletBinding()]
    param([string]$Name)

    if ([string]::IsNullOrWhiteSpace($Name)) {
        throw "Instance name cannot be null or empty."
    }
    if ($Name -notmatch '^[\w\.\\\-]+(,\d+)?$') {
        throw "Instance name contains invalid characters: '$Name'"
    }
}

function New-ConnectionString {
    [CmdletBinding()]
    param([hashtable]$Config)

    Assert-SafeInstanceName -Name $Config.OriginInstance
    $parts = @("Server=$($Config.OriginInstance)")
    if ($Config.AuthMethod -eq 'S') {
        $parts += "User Id=$($Config.Username)"
        $parts += "Password=$($Config.Password)"
    } else {
        $parts += "Integrated Security=True"
    }
    if ($Config.TrustServerCertificate) {
        $parts += "TrustServerCertificate=True"
    }
    $parts += "Connection Timeout=30"
    return ($parts -join ';') + ';'
}

function Invoke-FastQuery {
    [CmdletBinding()]
    param(
        [string]$ConnectionString,
        [string]$Database,
        [string]$Query
    )

    Assert-SafeDatabaseName -Name $Database
    $connStr = $ConnectionString + "Database=$Database;"
    $connection = New-Object System.Data.SqlClient.SqlConnection($connStr)
    $command = $connection.CreateCommand()
    $command.CommandText = $Query
    $command.CommandTimeout = 600

    $reader = $null
    try {
        $connection.Open()
        $reader = $command.ExecuteReader()
        $results = @()

        while ($reader.Read()) {
            $row = @{}
            for ($i = 0; $i -lt $reader.FieldCount; $i++) {
                $val = $reader.GetValue($i)
                $row[$reader.GetName($i)] = if ($val -is [System.DBNull]) { $null } else { $val }
            }
            $results += [PSCustomObject]$row
        }
        return $results
    }
    finally {
        if ($reader) { $reader.Close() }
        $connection.Close()
    }
}

function Test-ServerConnection {
    [CmdletBinding()]
    param([string]$ConnectionString)
    try {
        $null = Invoke-FastQuery -ConnectionString $ConnectionString -Database 'master' -Query 'SELECT 1 AS ok'
        return $true
    }
    catch {
        Write-Host "Connection FAILED: $($_.Exception.Message)" -ForegroundColor Red
        return $false
    }
}

#endregion

#region ============ SQL Query Definitions ============

function Get-DatabaseListQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT name FROM sys.databases
WHERE database_id > 4 AND state_desc = 'ONLINE'
ORDER BY name;
"@
}

function Get-SchemaQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT schema_id, name AS SchemaName
FROM sys.schemas
WHERE schema_id > 4
  AND principal_id IS NOT NULL
  AND name NOT IN ('db_owner','db_accessadmin','db_securityadmin','db_ddladmin',
                    'db_backupoperator','db_datareader','db_datawriter',
                    'db_denydatareader','db_denydatawriter')
ORDER BY name;
"@
}

function Get-UserDefinedTypeQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    t.user_type_id,
    SCHEMA_NAME(t.schema_id) AS SchemaName,
    t.name AS TypeName,
    t.is_table_type,
    TYPE_NAME(t.system_type_id) AS BaseTypeName,
    t.max_length,
    t.precision,
    t.scale,
    t.is_nullable
FROM sys.types t
WHERE t.is_user_defined = 1
ORDER BY t.is_table_type, SCHEMA_NAME(t.schema_id), t.name;
"@
}

function Get-TableTypeColumnsQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    tt.user_type_id,
    c.column_id,
    c.name AS ColumnName,
    TYPE_NAME(c.system_type_id) AS DataTypeName,
    c.max_length,
    c.precision,
    c.scale,
    c.is_nullable,
    c.is_identity,
    c.is_computed
FROM sys.table_types tt
INNER JOIN sys.columns c ON c.object_id = tt.type_table_object_id
WHERE tt.is_user_defined = 1
ORDER BY tt.user_type_id, c.column_id;
"@
}

function Get-TablesQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    t.object_id,
    SCHEMA_NAME(t.schema_id) AS SchemaName,
    t.name AS TableName
FROM sys.tables t
WHERE t.is_ms_shipped = 0
ORDER BY SCHEMA_NAME(t.schema_id), t.name;
"@
}

function Get-TableColumnsQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    c.object_id,
    c.column_id,
    c.name AS ColumnName,
    tp.name AS DataTypeName,
    CASE WHEN tp.name IN ('nvarchar','nchar') AND c.max_length > 0
         THEN c.max_length / 2
         ELSE c.max_length
    END AS max_length,
    c.precision,
    c.scale,
    c.is_nullable,
    ic.is_identity,
    CAST(ic.seed_value AS BIGINT) AS seed_value,
    CAST(ic.increment_value AS BIGINT) AS increment_value,
    cc.definition AS computed_definition,
    cc.is_persisted,
    dc.name AS default_name,
    dc.definition AS default_definition,
    ut.name AS user_type_name,
    SCHEMA_NAME(ut.schema_id) AS user_type_schema,
    CASE WHEN ut.is_user_defined = 1 THEN 1 ELSE 0 END AS is_user_defined_type
FROM sys.columns c
INNER JOIN sys.types tp ON tp.user_type_id = c.system_type_id
LEFT JOIN sys.identity_columns ic ON ic.object_id = c.object_id AND ic.column_id = c.column_id
LEFT JOIN sys.computed_columns cc ON cc.object_id = c.object_id AND cc.column_id = c.column_id
LEFT JOIN sys.default_constraints dc ON dc.parent_object_id = c.object_id AND dc.parent_column_id = c.column_id
LEFT JOIN sys.types ut ON ut.user_type_id = c.user_type_id AND ut.is_user_defined = 1
INNER JOIN sys.tables t ON t.object_id = c.object_id AND t.is_ms_shipped = 0
ORDER BY c.object_id, c.column_id;
"@
}

function Get-ViewColumnsQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    c.object_id,
    c.column_id,
    c.name AS ColumnName,
    tp.name AS DataTypeName,
    CASE WHEN tp.name IN ('nvarchar','nchar') AND c.max_length > 0
         THEN c.max_length / 2
         ELSE c.max_length
    END AS max_length,
    c.precision,
    c.scale,
    c.is_nullable,
    0 AS is_user_defined_type,
    NULL AS user_type_name,
    NULL AS user_type_schema
FROM sys.columns c
INNER JOIN sys.types tp ON tp.user_type_id = c.system_type_id
INNER JOIN sys.views v ON v.object_id = c.object_id AND v.is_ms_shipped = 0
ORDER BY c.object_id, c.column_id;
"@
}

function Get-TableConstraintsQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    kc.parent_object_id AS object_id,
    kc.name AS ConstraintName,
    kc.type AS ConstraintType,
    i.type_desc AS IndexType,
    STUFF((
        SELECT ', ' + QUOTENAME(col.name) +
            CASE WHEN ic.is_descending_key = 1 THEN ' DESC' ELSE '' END
        FROM sys.index_columns ic
        INNER JOIN sys.columns col ON col.object_id = ic.object_id AND col.column_id = ic.column_id
        WHERE ic.object_id = kc.parent_object_id AND ic.index_id = kc.unique_index_id
        ORDER BY ic.key_ordinal
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS KeyColumns
FROM sys.key_constraints kc
INNER JOIN sys.indexes i ON i.object_id = kc.parent_object_id AND i.index_id = kc.unique_index_id
WHERE kc.type IN ('PK', 'UQ')

UNION ALL

SELECT
    cc.parent_object_id AS object_id,
    cc.name AS ConstraintName,
    'CK' AS ConstraintType,
    NULL AS IndexType,
    cc.definition AS KeyColumns
FROM sys.check_constraints cc

ORDER BY object_id, ConstraintType, ConstraintName;
"@
}

function Get-ForeignKeysQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    fk.object_id AS fk_object_id,
    fk.name AS FKName,
    fk.parent_object_id AS child_object_id,
    SCHEMA_NAME(child_t.schema_id) AS ChildSchema,
    child_t.name AS ChildTable,
    fk.referenced_object_id AS parent_object_id,
    SCHEMA_NAME(parent_t.schema_id) AS ParentSchema,
    parent_t.name AS ParentTable,
    STUFF((
        SELECT ', ' + QUOTENAME(cc.name)
        FROM sys.foreign_key_columns fkc
        INNER JOIN sys.columns cc ON cc.object_id = fkc.parent_object_id AND cc.column_id = fkc.parent_column_id
        WHERE fkc.constraint_object_id = fk.object_id
        ORDER BY fkc.constraint_column_id
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS ChildColumns,
    STUFF((
        SELECT ', ' + QUOTENAME(pc.name)
        FROM sys.foreign_key_columns fkc
        INNER JOIN sys.columns pc ON pc.object_id = fkc.referenced_object_id AND pc.column_id = fkc.referenced_column_id
        WHERE fkc.constraint_object_id = fk.object_id
        ORDER BY fkc.constraint_column_id
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS ParentColumns,
    fk.delete_referential_action_desc AS DeleteAction,
    fk.update_referential_action_desc AS UpdateAction
FROM sys.foreign_keys fk
INNER JOIN sys.tables child_t ON child_t.object_id = fk.parent_object_id
INNER JOIN sys.tables parent_t ON parent_t.object_id = fk.referenced_object_id
ORDER BY ChildSchema, ChildTable, FKName;
"@
}

function Get-IndexesQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    i.object_id,
    i.name AS IndexName,
    i.type_desc AS IndexType,
    i.is_unique,
    STUFF((
        SELECT ', ' + QUOTENAME(c.name) +
            CASE WHEN ic.is_descending_key = 1 THEN ' DESC' ELSE '' END
        FROM sys.index_columns ic
        INNER JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
        WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 0
        ORDER BY ic.key_ordinal
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS KeyColumns,
    STUFF((
        SELECT ', ' + QUOTENAME(c.name)
        FROM sys.index_columns ic
        INNER JOIN sys.columns c ON c.object_id = ic.object_id AND c.column_id = ic.column_id
        WHERE ic.object_id = i.object_id AND ic.index_id = i.index_id AND ic.is_included_column = 1
        ORDER BY ic.key_ordinal
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS IncludedColumns,
    i.filter_definition AS FilterDefinition
FROM sys.indexes i
INNER JOIN sys.tables t ON t.object_id = i.object_id AND t.is_ms_shipped = 0
WHERE i.type > 0
  AND i.is_primary_key = 0
  AND i.is_unique_constraint = 0
  AND i.name IS NOT NULL
ORDER BY i.object_id, i.name;
"@
}

function Get-ProgrammableObjectsFullQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    o.object_id,
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS ObjectName,
    o.type AS ObjectType,
    OBJECT_DEFINITION(o.object_id) AS Definition,
    CASE WHEN o.type = 'TR'
         THEN SCHEMA_NAME(pt.schema_id) + '.' + pt.name
         ELSE NULL
    END AS ParentObject
FROM sys.objects o
LEFT JOIN sys.objects pt ON o.parent_object_id = pt.object_id AND o.type = 'TR'
WHERE o.type IN ('P', 'V', 'FN', 'IF', 'TF', 'TR')
  AND o.is_ms_shipped = 0
  AND OBJECT_DEFINITION(o.object_id) IS NOT NULL
ORDER BY o.type, SCHEMA_NAME(o.schema_id), o.name;
"@
}

function Get-ProgrammableObjectsSignatureQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;

-- Stored Procedures
SELECT
    o.object_id,
    'P' AS ObjectType,
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS ObjectName,
    STUFF((
        SELECT ', ' +
            CASE
                WHEN tp.is_table_type = 1 THEN p.name + ' ' + TYPE_NAME(p.user_type_id) + ' READONLY'
                WHEN p.is_output = 1 THEN p.name + ' ' + TYPE_NAME(p.user_type_id) +
                    CASE
                        WHEN TYPE_NAME(p.user_type_id) IN ('nvarchar','nchar')
                        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX' ELSE CAST(p.max_length / 2 AS VARCHAR) END + ')'
                        WHEN TYPE_NAME(p.user_type_id) IN ('varchar','char','varbinary')
                        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX' ELSE CAST(p.max_length AS VARCHAR) END + ')'
                        WHEN TYPE_NAME(p.user_type_id) IN ('decimal','numeric')
                        THEN '(' + CAST(p.precision AS VARCHAR) + ',' + CAST(p.scale AS VARCHAR) + ')'
                        ELSE ''
                    END + ' OUTPUT'
                ELSE p.name + ' ' + TYPE_NAME(p.user_type_id) +
                    CASE
                        WHEN TYPE_NAME(p.user_type_id) IN ('nvarchar','nchar')
                        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX' ELSE CAST(p.max_length / 2 AS VARCHAR) END + ')'
                        WHEN TYPE_NAME(p.user_type_id) IN ('varchar','char','varbinary')
                        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX' ELSE CAST(p.max_length AS VARCHAR) END + ')'
                        WHEN TYPE_NAME(p.user_type_id) IN ('decimal','numeric')
                        THEN '(' + CAST(p.precision AS VARCHAR) + ',' + CAST(p.scale AS VARCHAR) + ')'
                        ELSE ''
                    END
            END +
            CASE WHEN p.has_default_value = 1 THEN ' = NULL' ELSE '' END
        FROM sys.parameters p
        INNER JOIN sys.types tp ON tp.user_type_id = p.user_type_id
        WHERE p.object_id = o.object_id
        ORDER BY p.parameter_id
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS Parameters,
    NULL AS ReturnType,
    NULL AS ParentObject
FROM sys.objects o
WHERE o.type = 'P' AND o.is_ms_shipped = 0

UNION ALL

-- Scalar Functions
SELECT
    o.object_id,
    'FN' AS ObjectType,
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS ObjectName,
    STUFF((
        SELECT ', ' +
            CASE
                WHEN tp.is_table_type = 1 THEN p.name + ' ' + TYPE_NAME(p.user_type_id) + ' READONLY'
                ELSE p.name + ' ' + TYPE_NAME(p.user_type_id) +
                    CASE
                        WHEN TYPE_NAME(p.user_type_id) IN ('nvarchar','nchar')
                        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX' ELSE CAST(p.max_length / 2 AS VARCHAR) END + ')'
                        WHEN TYPE_NAME(p.user_type_id) IN ('varchar','char','varbinary')
                        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX' ELSE CAST(p.max_length AS VARCHAR) END + ')'
                        WHEN TYPE_NAME(p.user_type_id) IN ('decimal','numeric')
                        THEN '(' + CAST(p.precision AS VARCHAR) + ',' + CAST(p.scale AS VARCHAR) + ')'
                        ELSE ''
                    END
            END
        FROM sys.parameters p
        INNER JOIN sys.types tp ON tp.user_type_id = p.user_type_id
        WHERE p.object_id = o.object_id AND p.parameter_id > 0
        ORDER BY p.parameter_id
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS Parameters,
    TYPE_NAME(ret.user_type_id) +
        CASE
            WHEN TYPE_NAME(ret.user_type_id) IN ('nvarchar','nchar')
            THEN '(' + CASE WHEN ret.max_length = -1 THEN 'MAX' ELSE CAST(ret.max_length / 2 AS VARCHAR) END + ')'
            WHEN TYPE_NAME(ret.user_type_id) IN ('varchar','char','varbinary')
            THEN '(' + CASE WHEN ret.max_length = -1 THEN 'MAX' ELSE CAST(ret.max_length AS VARCHAR) END + ')'
            WHEN TYPE_NAME(ret.user_type_id) IN ('decimal','numeric')
            THEN '(' + CAST(ret.precision AS VARCHAR) + ',' + CAST(ret.scale AS VARCHAR) + ')'
            ELSE ''
        END AS ReturnType,
    NULL AS ParentObject
FROM sys.objects o
LEFT JOIN sys.parameters ret ON ret.object_id = o.object_id AND ret.parameter_id = 0
WHERE o.type = 'FN' AND o.is_ms_shipped = 0

UNION ALL

-- Table Functions (IF, TF)
SELECT
    o.object_id,
    o.type AS ObjectType,
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS ObjectName,
    STUFF((
        SELECT ', ' +
            CASE
                WHEN tp.is_table_type = 1 THEN p.name + ' ' + TYPE_NAME(p.user_type_id) + ' READONLY'
                ELSE p.name + ' ' + TYPE_NAME(p.user_type_id) +
                    CASE
                        WHEN TYPE_NAME(p.user_type_id) IN ('nvarchar','nchar')
                        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX' ELSE CAST(p.max_length / 2 AS VARCHAR) END + ')'
                        WHEN TYPE_NAME(p.user_type_id) IN ('varchar','char','varbinary')
                        THEN '(' + CASE WHEN p.max_length = -1 THEN 'MAX' ELSE CAST(p.max_length AS VARCHAR) END + ')'
                        WHEN TYPE_NAME(p.user_type_id) IN ('decimal','numeric')
                        THEN '(' + CAST(p.precision AS VARCHAR) + ',' + CAST(p.scale AS VARCHAR) + ')'
                        ELSE ''
                    END
            END
        FROM sys.parameters p
        INNER JOIN sys.types tp ON tp.user_type_id = p.user_type_id
        WHERE p.object_id = o.object_id AND p.parameter_id > 0
        ORDER BY p.parameter_id
        FOR XML PATH(''), TYPE
    ).value('.', 'NVARCHAR(MAX)'), 1, 2, '') AS Parameters,
    'TABLE' AS ReturnType,
    NULL AS ParentObject
FROM sys.objects o
WHERE o.type IN ('IF','TF') AND o.is_ms_shipped = 0

UNION ALL

-- Views
SELECT
    o.object_id,
    'V' AS ObjectType,
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS ObjectName,
    NULL AS Parameters,
    NULL AS ReturnType,
    NULL AS ParentObject
FROM sys.objects o
WHERE o.type = 'V' AND o.is_ms_shipped = 0

UNION ALL

-- Triggers
SELECT
    o.object_id,
    'TR' AS ObjectType,
    SCHEMA_NAME(o.schema_id) AS SchemaName,
    o.name AS ObjectName,
    NULL AS Parameters,
    NULL AS ReturnType,
    SCHEMA_NAME(parent.schema_id) + '.' + parent.name AS ParentObject
FROM sys.objects o
INNER JOIN sys.objects parent ON o.parent_object_id = parent.object_id
WHERE o.type = 'TR' AND o.is_ms_shipped = 0

ORDER BY ObjectType, SchemaName, ObjectName;
"@
}

function Get-ObjectDependenciesQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT
    o.object_id AS referencing_id,
    SCHEMA_NAME(o.schema_id) + '.' + o.name AS referencing_name,
    o.type AS referencing_type,
    dep.referenced_id,
    SCHEMA_NAME(ref_o.schema_id) + '.' + ref_o.name AS referenced_name,
    ref_o.type AS referenced_type
FROM sys.sql_expression_dependencies dep
INNER JOIN sys.objects o ON o.object_id = dep.referencing_id
INNER JOIN sys.objects ref_o ON ref_o.object_id = dep.referenced_id
WHERE o.type IN ('P','V','FN','IF','TF','TR')
  AND o.is_ms_shipped = 0
  AND ref_o.type IN ('P','V','FN','IF','TF','TR')
  AND ref_o.is_ms_shipped = 0;
"@
}

function Get-CrossDbDependenciesQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT DB_NAME() AS source_database,
    SCHEMA_NAME(o.schema_id) AS referencing_schema,
    o.name AS referencing_object, o.type AS referencing_type,
    dep.referenced_database_name AS target_database,
    ISNULL(dep.referenced_schema_name, 'dbo') AS target_schema,
    dep.referenced_entity_name AS target_object,
    'expression_dependency' AS dependency_source
FROM sys.sql_expression_dependencies dep
INNER JOIN sys.objects o ON o.object_id = dep.referencing_id
WHERE dep.referenced_database_name IS NOT NULL
  AND dep.referenced_database_name != DB_NAME()
  AND o.is_ms_shipped = 0;
"@
}

function Get-CrossDbSynonymQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT DB_NAME() AS source_database,
    SCHEMA_NAME(s.schema_id) AS referencing_schema,
    s.name AS referencing_object, 'SN' AS referencing_type,
    PARSENAME(s.base_object_name, 3) AS target_database,
    ISNULL(PARSENAME(s.base_object_name, 2), 'dbo') AS target_schema,
    PARSENAME(s.base_object_name, 1) AS target_object,
    'synonym' AS dependency_source
FROM sys.synonyms s
WHERE PARSENAME(s.base_object_name, 3) IS NOT NULL
  AND PARSENAME(s.base_object_name, 3) != DB_NAME();
"@
}

function Get-CrossDbLinkedServerScanQuery {
    [CmdletBinding()] param()
    # Returns module definition text for all user programmable objects.
    # Used to regex-scan for 4-part linked server references that sys.sql_expression_dependencies
    # does not capture (referenced_database_name = NULL for unresolvable linked server refs).
    return @"
SET NOCOUNT ON;
SELECT
    DB_NAME() AS source_database,
    SCHEMA_NAME(o.schema_id) AS referencing_schema,
    o.name AS referencing_object,
    o.type AS referencing_type,
    m.definition AS module_text
FROM sys.sql_modules m
INNER JOIN sys.objects o ON o.object_id = m.object_id
WHERE o.is_ms_shipped = 0
  AND o.type IN ('P', 'V', 'FN', 'IF', 'TF', 'TR');
"@
}

function Get-TableListQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT SCHEMA_NAME(t.schema_id) AS SchemaName, t.name AS TableName
FROM sys.tables t
WHERE t.is_ms_shipped = 0
ORDER BY SchemaName, TableName;
"@
}

function Get-ProgrammableObjectListQuery {
    [CmdletBinding()] param()
    return @"
SET NOCOUNT ON;
SELECT SCHEMA_NAME(o.schema_id) AS SchemaName, o.name AS ObjectName,
       o.type AS ObjectType
FROM sys.objects o
WHERE o.is_ms_shipped = 0
  AND o.type IN ('P', 'V', 'FN', 'IF', 'TF', 'TR')
ORDER BY o.type, SchemaName, ObjectName;
"@
}

function Get-MockObjectsQuery {
    [CmdletBinding()]
    param([string[]]$ObjectNames)
    $inList = ($ObjectNames | ForEach-Object {
        $escaped = $_ -replace "'", "''"
        "N'$escaped'"
    }) -join ', '
    return @"
SET NOCOUNT ON;
SELECT
    o.object_id,
    SCHEMA_NAME(o.schema_id) AS schema_name,
    o.name                   AS object_name,
    o.type                   AS object_type
FROM sys.objects o
WHERE o.is_ms_shipped = 0
  AND o.name IN ($inList)
  AND o.type IN ('U','V','P','FN','IF','TF')
ORDER BY o.type, schema_name, o.name;
"@
}

#endregion

#region ============ Dependency Resolution ============

function Invoke-TopologicalSort {
    [CmdletBinding()]
    param(
        [string[]]$ItemIds,
        [hashtable]$DependsOn
    )

    $inDegree = @{}
    $adjacency = @{}

    foreach ($item in $ItemIds) {
        if (-not $inDegree.ContainsKey($item)) { $inDegree[$item] = 0 }
        if (-not $adjacency.ContainsKey($item)) { $adjacency[$item] = @() }
    }

    foreach ($item in $ItemIds) {
        if ($DependsOn.ContainsKey($item)) {
            foreach ($dep in $DependsOn[$item]) {
                if ($dep -and ($ItemIds -contains $dep)) {
                    $inDegree[$item]++
                    $adjacency[$dep] += $item
                }
            }
        }
    }

    $queue = [System.Collections.Queue]::new()
    foreach ($item in $ItemIds) {
        if ($inDegree[$item] -eq 0) {
            $queue.Enqueue($item)
        }
    }

    $sorted = @()
    while ($queue.Count -gt 0) {
        $current = $queue.Dequeue()
        $sorted += $current
        foreach ($neighbor in $adjacency[$current]) {
            $inDegree[$neighbor]--
            if ($inDegree[$neighbor] -eq 0) {
                $queue.Enqueue($neighbor)
            }
        }
    }

    $remaining = $ItemIds | Where-Object { $sorted -notcontains $_ }
    if ($remaining) {
        Write-Host "    WARNING: Circular dependencies detected for $($remaining.Count) items, appending in original order" -ForegroundColor Yellow
        $sorted += $remaining
    }

    return $sorted
}

function Invoke-TopologicalSortWithLevels {
    [CmdletBinding()]
    param(
        [string[]]$ItemIds,
        [hashtable]$DependsOn
    )

    $inDegree = @{}
    $adjacency = @{}

    foreach ($item in $ItemIds) {
        if (-not $inDegree.ContainsKey($item)) { $inDegree[$item] = 0 }
        if (-not $adjacency.ContainsKey($item)) { $adjacency[$item] = @() }
    }

    foreach ($item in $ItemIds) {
        if ($DependsOn.ContainsKey($item)) {
            foreach ($dep in $DependsOn[$item]) {
                if ($dep -and ($ItemIds -contains $dep)) {
                    $inDegree[$item]++
                    $adjacency[$dep] += $item
                }
            }
        }
    }

    # Kahn's algorithm with level tracking
    $levels = @()
    $processed = @()

    # Seed: all items with inDegree 0
    $currentLevel = @()
    foreach ($item in $ItemIds) {
        if ($inDegree[$item] -eq 0) {
            $currentLevel += $item
        }
    }

    while ($currentLevel.Count -gt 0) {
        $levels += ,@($currentLevel | Sort-Object)
        $processed += $currentLevel

        $nextLevel = @()
        foreach ($item in $currentLevel) {
            foreach ($neighbor in $adjacency[$item]) {
                $inDegree[$neighbor]--
                if ($inDegree[$neighbor] -eq 0) {
                    $nextLevel += $neighbor
                }
            }
        }
        $currentLevel = @($nextLevel | Select-Object -Unique)
    }

    # Handle cycles: append remaining items to last level with warning
    $remaining = $ItemIds | Where-Object { $processed -notcontains $_ }
    if ($remaining) {
        Write-Host "    WARNING: Circular dependencies detected for $($remaining.Count) items, appending to last level" -ForegroundColor Yellow
        if ($levels.Count -eq 0) {
            $levels += ,@($remaining | Sort-Object)
        } else {
            $lastIdx = $levels.Count - 1
            $levels[$lastIdx] = @($levels[$lastIdx]) + @($remaining | Sort-Object)
        }
    }

    return $levels
}

function Resolve-TableOrder {
    [CmdletBinding()]
    param([array]$Tables, [array]$ForeignKeys)

    $tableMap = @{}
    foreach ($t in $Tables) {
        $key = "$($t.SchemaName).$($t.TableName)"
        $tableMap[$key] = $t
    }

    $dependsOn = @{}
    foreach ($fk in $ForeignKeys) {
        $child = "$($fk.ChildSchema).$($fk.ChildTable)"
        $parent = "$($fk.ParentSchema).$($fk.ParentTable)"
        if ($child -ne $parent) {
            if (-not $dependsOn.ContainsKey($child)) { $dependsOn[$child] = @() }
            $dependsOn[$child] += $parent
        }
    }

    $tableKeys = $Tables | ForEach-Object { "$($_.SchemaName).$($_.TableName)" }
    $sortedKeys = Invoke-TopologicalSort -ItemIds $tableKeys -DependsOn $dependsOn
    return $sortedKeys
}

function Resolve-ProgrammableObjectOrder {
    [CmdletBinding()]
    param([array]$Objects, [array]$Dependencies, [string[]]$TypeFilter)

    $filtered = @($Objects | Where-Object { $TypeFilter -contains $_.ObjectType.Trim() })
    if ($filtered.Count -eq 0) { return @() }

    # Deduplicate: multiple rows for the same schema.object_name (e.g. from replication catalog)
    # are normalised to a single entry to prevent writing duplicate files.
    $objKeys = $filtered | ForEach-Object { "$($_.SchemaName).$($_.ObjectName)" } | Select-Object -Unique

    $dependsOn = @{}
    foreach ($dep in $Dependencies) {
        $refing = $dep.referencing_name
        $refed  = $dep.referenced_name
        if ($objKeys -contains $refing -and $objKeys -contains $refed -and $refing -ne $refed) {
            if (-not $dependsOn.ContainsKey($refing)) { $dependsOn[$refing] = @() }
            $dependsOn[$refing] += $refed
        }
    }

    $sortedKeys = Invoke-TopologicalSort -ItemIds $objKeys -DependsOn $dependsOn
    return $sortedKeys
}

function Resolve-DatabaseOrder {
    [CmdletBinding()]
    param(
        [array]$CrossDbDeps,
        [string[]]$AllDatabases
    )

    $dependsOn = @{}
    foreach ($dep in $CrossDbDeps) {
        $src = $dep.source_database
        $tgt = $dep.target_database
        if ($src -ne $tgt -and ($AllDatabases -contains $tgt)) {
            if (-not $dependsOn.ContainsKey($src)) { $dependsOn[$src] = @() }
            if ($dependsOn[$src] -notcontains $tgt) {
                $dependsOn[$src] += $tgt
            }
        }
    }

    $levels = Invoke-TopologicalSortWithLevels -ItemIds $AllDatabases -DependsOn $dependsOn
    return $levels
}

#endregion

#region ============ DDL Generators - Relational ============

function Format-ColumnDataType {
    [CmdletBinding()]
    param($Col)

    if ($Col.is_user_defined_type -and $Col.is_user_defined_type -ne 0 -and $Col.user_type_name) {
        return "[$($Col.user_type_schema)].[$($Col.user_type_name)]"
    }

    $typeName = $Col.DataTypeName
    switch ($typeName) {
        { $_ -in 'varchar','char','nvarchar','nchar','varbinary' } {
            $len = $Col.max_length
            if ($len -eq -1) { return "$typeName(MAX)" }
            return "$typeName($len)"
        }
        { $_ -in 'decimal','numeric' } {
            return "$typeName($($Col.precision),$($Col.scale))"
        }
        'datetime2' {
            if ($Col.scale -and $Col.scale -ne 7) { return "datetime2($($Col.scale))" }
            return 'datetime2'
        }
        'datetimeoffset' {
            if ($Col.scale -and $Col.scale -ne 7) { return "datetimeoffset($($Col.scale))" }
            return 'datetimeoffset'
        }
        'time' {
            if ($Col.scale -and $Col.scale -ne 7) { return "time($($Col.scale))" }
            return 'time'
        }
        'float' {
            if ($Col.precision -and $Col.precision -ne 53) { return "float($($Col.precision))" }
            return 'float'
        }
        default { return $typeName }
    }
}

function New-SchemaDDL {
    [CmdletBinding()]
    param([string]$SchemaName)

    return @"
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'$SchemaName')
    EXEC('CREATE SCHEMA [$SchemaName]');
"@
}

function New-ScalarTypeDDL {
    [CmdletBinding()]
    param($TypeRow)

    $baseType = $TypeRow.BaseTypeName
    $dtSpec = switch ($baseType) {
        { $_ -in 'varchar','char','nvarchar','nchar','varbinary' } {
            $len = $TypeRow.max_length
            if ($baseType -in 'nvarchar','nchar') { if ($len -gt 0) { $len = $len / 2 } }
            if ($len -eq -1) { "$baseType(MAX)" } else { "$baseType($len)" }
        }
        { $_ -in 'decimal','numeric' } { "$baseType($($TypeRow.precision),$($TypeRow.scale))" }
        default { $baseType }
    }
    $nullable = if ($TypeRow.is_nullable) { 'NULL' } else { 'NOT NULL' }

    return "CREATE TYPE [$($TypeRow.SchemaName)].[$($TypeRow.TypeName)] FROM $dtSpec $nullable;"
}

function New-TableTypeDDL {
    [CmdletBinding()]
    param($TypeRow, [array]$Columns)

    $colDefs = @()
    foreach ($c in $Columns) {
        $dt = Format-ColumnDataType -Col $c
        $null_ = if ($c.is_nullable) { 'NULL' } else { 'NOT NULL' }
        $colDefs += "    [$($c.ColumnName)] $dt $null_"
    }

    $body = $colDefs -join ",`n"
    return @"
CREATE TYPE [$($TypeRow.SchemaName)].[$($TypeRow.TypeName)] AS TABLE
(
$body
);
"@
}

function New-TableDDL {
    [CmdletBinding()]
    param(
        [string]$SchemaName,
        [string]$TableName,
        [array]$Columns,
        [array]$Constraints,
        [array]$Indexes
    )

    $colDefs = @()
    foreach ($c in $Columns) {
        if ($c.computed_definition) {
            $persist = if ($c.is_persisted) { ' PERSISTED' } else { '' }
            $colDefs += "    [$($c.ColumnName)] AS $($c.computed_definition)$persist"
        } else {
            $dt = Format-ColumnDataType -Col $c
            $ident = ''
            if ($c.is_identity) {
                $seed = if ($c.seed_value) { $c.seed_value } else { 1 }
                $inc  = if ($c.increment_value) { $c.increment_value } else { 1 }
                $ident = " IDENTITY($seed,$inc)"
            }
            $null_ = if ($c.is_nullable) { ' NULL' } else { ' NOT NULL' }
            $def = ''
            if ($c.default_name -and $c.default_definition) {
                $def = " CONSTRAINT [$($c.default_name)] DEFAULT $($c.default_definition)"
            }
            $colDefs += "    [$($c.ColumnName)] $dt$ident$null_$def"
        }
    }

    # PK and UQ constraints
    $pkuq = $Constraints | Where-Object { $_.ConstraintType -in 'PK','UQ' }
    foreach ($con in $pkuq) {
        $type      = if ($con.ConstraintType -eq 'PK') { 'PRIMARY KEY' } else { 'UNIQUE' }
        $clustered = if ($con.IndexType -eq 'CLUSTERED') { ' CLUSTERED' } else { ' NONCLUSTERED' }
        $colDefs += "    CONSTRAINT [$($con.ConstraintName)] $type$clustered ($($con.KeyColumns))"
    }

    # CHECK constraints
    $checks = $Constraints | Where-Object { $_.ConstraintType -eq 'CK' }
    foreach ($con in $checks) {
        $colDefs += "    CONSTRAINT [$($con.ConstraintName)] CHECK $($con.KeyColumns)"
    }

    $body = $colDefs -join ",`n"

    $ddl = @"
CREATE TABLE [$SchemaName].[$TableName]
(
$body
);
"@

    # Indexes (non-PK, non-UQ)
    foreach ($idx in $Indexes) {
        if ($idx.IndexType -match 'COLUMNSTORE') {
            $ddl += "`n`nCREATE $($idx.IndexType) INDEX [$($idx.IndexName)]`n    ON [$SchemaName].[$TableName];"
        } else {
            $unique = if ($idx.is_unique) { 'UNIQUE ' } else { '' }
            $idxType = if ($idx.IndexType -eq 'CLUSTERED') { 'CLUSTERED ' } else { 'NONCLUSTERED ' }
            $ddl += "`n`nCREATE ${unique}${idxType}INDEX [$($idx.IndexName)]`n    ON [$SchemaName].[$TableName] ($($idx.KeyColumns))"
            if ($idx.IncludedColumns) {
                $ddl += "`n    INCLUDE ($($idx.IncludedColumns))"
            }
            if ($idx.FilterDefinition) {
                $ddl += "`n    WHERE $($idx.FilterDefinition)"
            }
            $ddl += ";"
        }
    }

    return $ddl
}

function New-ForeignKeyDDL {
    [CmdletBinding()]
    param($FK)

    $onDelete = if ($FK.DeleteAction -and $FK.DeleteAction -ne 'NO_ACTION') { "`n    ON DELETE $($FK.DeleteAction -replace '_',' ')" } else { '' }
    $onUpdate = if ($FK.UpdateAction -and $FK.UpdateAction -ne 'NO_ACTION') { "`n    ON UPDATE $($FK.UpdateAction -replace '_',' ')" } else { '' }

    return @"
ALTER TABLE [$($FK.ChildSchema)].[$($FK.ChildTable)]
    ADD CONSTRAINT [$($FK.FKName)]
    FOREIGN KEY ($($FK.ChildColumns))
    REFERENCES [$($FK.ParentSchema)].[$($FK.ParentTable)] ($($FK.ParentColumns))$onDelete$onUpdate;
"@
}

#endregion

#region ============ DDL Generators - Programmable Stubs ============

function New-EmptyStoredProcedure {
    [CmdletBinding()]
    param([string]$SchemaName, [string]$ObjectName, [string]$Parameters)

    $paramBlock = ''
    if ($Parameters) { $paramBlock = "`n    $Parameters" }

    return @"
CREATE PROCEDURE [$SchemaName].[$ObjectName]$paramBlock
AS
BEGIN
    SET NOCOUNT ON;
    RETURN 0;
END
"@
}

function New-EmptyScalarFunction {
    [CmdletBinding()]
    param([string]$SchemaName, [string]$ObjectName, [string]$Parameters, [string]$ReturnType)

    $paramBlock = ''
    if ($Parameters) { $paramBlock = "`n    $Parameters" }
    if (-not $ReturnType) { $ReturnType = 'INT' }

    return @"
CREATE FUNCTION [$SchemaName].[$ObjectName]($paramBlock)
RETURNS $ReturnType
AS
BEGIN
    DECLARE @Result $ReturnType;
    SET @Result = NULL;
    RETURN @Result;
END
"@
}

function New-EmptyTableFunction {
    [CmdletBinding()]
    param([string]$SchemaName, [string]$ObjectName, [string]$Parameters)

    $paramBlock = ''
    if ($Parameters) { $paramBlock = "`n    $Parameters" }

    return @"
CREATE FUNCTION [$SchemaName].[$ObjectName]($paramBlock)
RETURNS @ResultTable TABLE
(
    ID INT,
    Name NVARCHAR(100)
)
AS
BEGIN
    RETURN;
END
"@
}

function New-EmptyView {
    [CmdletBinding()]
    param([string]$SchemaName, [string]$ObjectName, [array]$Columns)

    if ($Columns -and $Columns.Count -gt 0) {
        $colExprs = @()
        foreach ($c in $Columns) {
            $dt = Format-ColumnDataType -Col $c
            $colExprs += "        CAST(NULL AS $dt) AS [$($c.ColumnName)]"
        }
        $selectList = $colExprs -join ",`n"
        return @"
CREATE VIEW [$SchemaName].[$ObjectName]
AS
    SELECT
$selectList
    WHERE 1 = 0;
"@
    }

    return @"
CREATE VIEW [$SchemaName].[$ObjectName]
AS
    SELECT 1 AS PlaceholderColumn
    WHERE 1 = 0;
"@
}

function New-EmptyTrigger {
    [CmdletBinding()]
    param([string]$SchemaName, [string]$ObjectName, [string]$ParentObject)

    if (-not $ParentObject) { $ParentObject = 'dbo.UnknownTable' }

    return @"
CREATE TRIGGER [$SchemaName].[$ObjectName]
ON [$($ParentObject.Split('.')[0])].[$($ParentObject.Split('.')[1])]
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
END
"@
}

#endregion

#region ============ File Writing Engine ============

function Repair-ObjectDefinitionName {
    # When an object was renamed via sp_rename, sys.sql_modules still stores the original
    # CREATE statement with the pre-rename name. This function replaces whatever name appears
    # after CREATE <keyword> with the current canonical [SchemaName].[ObjectName].
    [CmdletBinding()]
    param([string]$Definition, [string]$SchemaName, [string]$ObjectName)
    $canonical = "[$SchemaName].[$ObjectName]"
    # Matches: CREATE [OR ALTER] PROCEDURE|PROC|FUNCTION|VIEW|TRIGGER <name>
    # where <name> may be [schema].[obj], schema.obj, [obj], or obj
    $pattern = '(?i)(CREATE\s+(?:OR\s+ALTER\s+)?(?:PROCEDURE|PROC|FUNCTION|VIEW|TRIGGER)\s+)(\[[^\]]+\]\.|\w+\.)?(\[[^\]]+\]|\w+)'
    return [regex]::Replace($Definition, $pattern, ('${1}' + $canonical))
}

function Format-FileContent {
    [CmdletBinding()]
    param([string]$DbName, [string]$DDL)

    return @"
USE [$DbName]
GO

$DDL
GO
"@
}

function Write-ObjectFile {
    [CmdletBinding()]
    param(
        [string]$BasePath,
        [string]$DbName,
        [string]$Subfolder,
        [int]$Sequence,
        [string]$SchemaName,
        [string]$ObjectName,
        [string]$DDL,
        [hashtable]$FolderCache
    )

    $folderKey = "$DbName\$Subfolder"
    if (-not $FolderCache.ContainsKey($folderKey)) {
        $dir = Join-Path $BasePath (Join-Path $DbName $Subfolder)
        if (-not (Test-Path $dir)) {
            New-Item -Path $dir -ItemType Directory -Force | Out-Null
        }
        $FolderCache[$folderKey] = $dir
    }
    $dir = $FolderCache[$folderKey]

    $seqStr = $Sequence.ToString('D4')
    $safeName = "$($SchemaName).$($ObjectName)" -replace '[\\/:*?"<>|]', '_'
    $fileName = "${seqStr}_${safeName}.sql"
    $filePath = Join-Path $dir $fileName

    $content = Format-FileContent -DbName $DbName -DDL $DDL
    $utf8NoBOM = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($filePath, $content, $utf8NoBOM)
}

#endregion

#region ============ Single Database Extraction Core ============

function Invoke-DatabaseExtraction {
    [CmdletBinding()]
    param(
        [string]$DbName,
        [string]$ConnectionString,
        [string]$BasePath,
        [hashtable]$Config
    )

    $startTime = Get-Date
    $seq = 0
    $stats = @{}
    $folderCache = @{}

    try {
        # ---- Schemas ----
        if ($Config.ExtractSchemas) {
            $schemas = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-SchemaQuery))
            if ($schemas -and $schemas.Count -gt 0) {
                $stats['Schemas'] = $schemas.Count
                foreach ($s in ($schemas | Sort-Object -Property SchemaName)) {
                    $seq++
                    $ddl = New-SchemaDDL -SchemaName $s.SchemaName
                    Write-ObjectFile -BasePath $BasePath -DbName $DbName -Subfolder 'Schemas' -Sequence $seq -SchemaName $s.SchemaName -ObjectName '' -DDL $ddl -FolderCache $folderCache
                }
            }
        }

        # ---- User-Defined Types ----
        if ($Config.ExtractTypes) {
            $types = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-UserDefinedTypeQuery))
            if ($types -and $types.Count -gt 0) {
                $tableTypeCols = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-TableTypeColumnsQuery))
                $ttColMap = @{}
                if ($tableTypeCols) {
                    foreach ($c in $tableTypeCols) {
                        $key = [string]$c.user_type_id
                        if (-not $ttColMap.ContainsKey($key)) { $ttColMap[$key] = @() }
                        $ttColMap[$key] += $c
                    }
                }

                $stats['Types'] = $types.Count
                foreach ($t in ($types | Sort-Object -Property { "$($_.SchemaName).$($_.TypeName)" })) {
                    $seq++
                    if ($t.is_table_type) {
                        $cols = $ttColMap[[string]$t.user_type_id]
                        $ddl = New-TableTypeDDL -TypeRow $t -Columns $cols
                    } else {
                        $ddl = New-ScalarTypeDDL -TypeRow $t
                    }
                    Write-ObjectFile -BasePath $BasePath -DbName $DbName -Subfolder 'Types' -Sequence $seq -SchemaName $t.SchemaName -ObjectName $t.TypeName -DDL $ddl -FolderCache $folderCache
                }
            }
        }

        # ---- Tables (with dependency order) ----
        if ($Config.ExtractTables) {
            $tables = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-TablesQuery))
            $allColumns = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-TableColumnsQuery))
            $allConstraints = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-TableConstraintsQuery))
            $allFKs = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ForeignKeysQuery))
            $allIndexes = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-IndexesQuery))

            if ($tables -and $tables.Count -gt 0) {
                # Build lookup maps by object_id
                $colMap = @{}
                if ($allColumns) {
                    foreach ($c in $allColumns) {
                        $key = [string]$c.object_id
                        if (-not $colMap.ContainsKey($key)) { $colMap[$key] = @() }
                        $colMap[$key] += $c
                    }
                }
                $conMap = @{}
                if ($allConstraints) {
                    foreach ($c in $allConstraints) {
                        $key = [string]$c.object_id
                        if (-not $conMap.ContainsKey($key)) { $conMap[$key] = @() }
                        $conMap[$key] += $c
                    }
                }
                $idxMap = @{}
                if ($allIndexes) {
                    foreach ($i in $allIndexes) {
                        $key = [string]$i.object_id
                        if (-not $idxMap.ContainsKey($key)) { $idxMap[$key] = @() }
                        $idxMap[$key] += $i
                    }
                }

                # Build table name -> object_id map
                $tableNameToId = @{}
                foreach ($t in $tables) {
                    $tableNameToId["$($t.SchemaName).$($t.TableName)"] = [string]$t.object_id
                }

                # Topological sort of tables
                $sortedTableKeys = @(Resolve-TableOrder -Tables $tables -ForeignKeys $allFKs)

                $stats['Tables'] = $sortedTableKeys.Count
                $tableSequenceMap = @{}
                foreach ($tKey in $sortedTableKeys) {
                    $seq++
                    $tableSequenceMap[$tKey] = $seq
                    $oid = $tableNameToId[$tKey]
                    $parts = $tKey.Split('.')
                    $sName = $parts[0]
                    $tName = $parts[1]
                    $cols = $colMap[$oid]
                    $cons = $conMap[$oid]
                    $idxs = $idxMap[$oid]
                    if (-not $cols) { $cols = @() }
                    if (-not $cons) { $cons = @() }
                    if (-not $idxs) { $idxs = @() }

                    $ddl = New-TableDDL -SchemaName $sName -TableName $tName -Columns $cols -Constraints $cons -Indexes $idxs
                    Write-ObjectFile -BasePath $BasePath -DbName $DbName -Subfolder 'Tables' -Sequence $seq -SchemaName $sName -ObjectName $tName -DDL $ddl -FolderCache $folderCache
                }

                # ---- Foreign Keys (separate files, after all tables) ----
                if ($allFKs -and $allFKs.Count -gt 0) {
                    $sortedFKs = @($allFKs | Sort-Object -Property {
                        $key = "$($_.ChildSchema).$($_.ChildTable)"
                        if ($tableSequenceMap.ContainsKey($key)) { $tableSequenceMap[$key] } else { 99999 }
                    }, FKName)

                    $stats['ForeignKeys'] = $sortedFKs.Count
                    foreach ($fk in $sortedFKs) {
                        $seq++
                        $ddl = New-ForeignKeyDDL -FK $fk
                        Write-ObjectFile -BasePath $BasePath -DbName $DbName -Subfolder 'ForeignKeys' -Sequence $seq -SchemaName $fk.ChildSchema -ObjectName $fk.FKName -DDL $ddl -FolderCache $folderCache
                    }
                }
            }
        }

        # ---- Programmable Objects ----
        $needViews    = $Config.ExtractViews
        $needSPs      = $Config.ExtractSPs
        $needScalarFn = $Config.ExtractScalarFn
        $needTableFn  = $Config.ExtractTableFn
        $needTriggers = $Config.ExtractTriggers
        $hasProgrammable = $needViews -or $needSPs -or $needScalarFn -or $needTableFn -or $needTriggers

        if ($hasProgrammable) {
            $isFullBody = ($Config.ObjectBody -eq 'F')

            if ($isFullBody) {
                $progObjects = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ProgrammableObjectsFullQuery))
            } else {
                $progObjects = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ProgrammableObjectsSignatureQuery))
            }

            $deps = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ObjectDependenciesQuery))
            if (-not $deps) { $deps = @() }
            if (-not $progObjects) { $progObjects = @() }

            # Build object lookup by schema.name
            $progMap = @{}
            foreach ($o in $progObjects) {
                $progMap["$($o.SchemaName).$($o.ObjectName)"] = $o
            }

            # Query view columns for stub generation
            $viewColMap = @{}
            if ($needViews -and -not $isFullBody) {
                $viewColumns = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ViewColumnsQuery))
                if ($viewColumns) {
                    foreach ($vc in $viewColumns) {
                        $key = [string]$vc.object_id
                        if (-not $viewColMap.ContainsKey($key)) { $viewColMap[$key] = @() }
                        $viewColMap[$key] += $vc
                    }
                }
            }

            # Views
            if ($needViews) {
                $viewOrder = @(Resolve-ProgrammableObjectOrder -Objects $progObjects -Dependencies $deps -TypeFilter @('V'))
                if ($viewOrder -and $viewOrder.Count -gt 0) {
                    $stats['Views'] = $viewOrder.Count
                    foreach ($key in $viewOrder) {
                        $obj = $progMap[$key]
                        if (-not $obj) { continue }
                        $seq++
                        if ($isFullBody) {
                            $ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName
                        } else {
                            $cols = $viewColMap[[string]$obj.object_id]
                            $ddl = New-EmptyView -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -Columns $cols
                        }
                        Write-ObjectFile -BasePath $BasePath -DbName $DbName -Subfolder 'Views' -Sequence $seq -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -DDL $ddl -FolderCache $folderCache
                    }
                }
            }

            # Functions (scalar + table valued together, sorted by dependency)
            $fnTypes = @()
            if ($needScalarFn) { $fnTypes += 'FN' }
            if ($needTableFn)  { $fnTypes += 'IF'; $fnTypes += 'TF' }
            if ($fnTypes.Count -gt 0) {
                $fnOrder = @(Resolve-ProgrammableObjectOrder -Objects $progObjects -Dependencies $deps -TypeFilter $fnTypes)
                if ($fnOrder -and $fnOrder.Count -gt 0) {
                    $stats['Functions'] = $fnOrder.Count
                    foreach ($key in $fnOrder) {
                        $obj = $progMap[$key]
                        if (-not $obj) { continue }
                        $seq++
                        if ($isFullBody) {
                            $ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName
                        } else {
                            $ot = $obj.ObjectType.Trim()
                            $ddl = switch ($ot) {
                                'FN' { New-EmptyScalarFunction -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -Parameters $obj.Parameters -ReturnType $obj.ReturnType }
                                default { New-EmptyTableFunction -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -Parameters $obj.Parameters }
                            }
                        }
                        Write-ObjectFile -BasePath $BasePath -DbName $DbName -Subfolder 'Functions' -Sequence $seq -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -DDL $ddl -FolderCache $folderCache
                    }
                }
            }

            # Stored Procedures
            if ($needSPs) {
                $spOrder = @(Resolve-ProgrammableObjectOrder -Objects $progObjects -Dependencies $deps -TypeFilter @('P'))
                if ($spOrder -and $spOrder.Count -gt 0) {
                    $stats['StoredProcedures'] = $spOrder.Count
                    foreach ($key in $spOrder) {
                        $obj = $progMap[$key]
                        if (-not $obj) { continue }
                        $seq++
                        if ($isFullBody) {
                            $ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName
                        } else {
                            $ddl = New-EmptyStoredProcedure -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -Parameters $obj.Parameters
                        }
                        Write-ObjectFile -BasePath $BasePath -DbName $DbName -Subfolder 'StoredProcedures' -Sequence $seq -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -DDL $ddl -FolderCache $folderCache
                    }
                }
            }

            # Triggers
            if ($needTriggers) {
                $triggers = @($progObjects | Where-Object { $_.ObjectType.Trim() -eq 'TR' } | Sort-Object -Property { "$($_.SchemaName).$($_.ObjectName)" })
                if ($triggers -and $triggers.Count -gt 0) {
                    $stats['Triggers'] = $triggers.Count
                    foreach ($obj in $triggers) {
                        $seq++
                        if ($isFullBody) {
                            $ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName
                        } else {
                            $ddl = New-EmptyTrigger -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -ParentObject $obj.ParentObject
                        }
                        Write-ObjectFile -BasePath $BasePath -DbName $DbName -Subfolder 'Triggers' -Sequence $seq -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -DDL $ddl -FolderCache $folderCache
                    }
                }
            }
        }

        $duration = (Get-Date) - $startTime
        return [PSCustomObject]@{
            Database    = $DbName
            ObjectCount = $seq
            Duration    = [math]::Round($duration.TotalSeconds, 2)
            Success     = $true
            Stats       = $stats
            Message     = 'Success'
        }
    }
    catch {
        return [PSCustomObject]@{
            Database    = $DbName
            ObjectCount = $seq
            Duration    = [math]::Round(((Get-Date) - $startTime).TotalSeconds, 2)
            Success     = $false
            Stats       = $stats
            Message     = $_.Exception.Message
        }
    }
}

#endregion

Export-ModuleMember -Function *
