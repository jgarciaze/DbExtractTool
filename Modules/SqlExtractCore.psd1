@{
    ModuleVersion     = '1.0.0'
    Author            = 'Jonathan Garcia'
    Description       = 'Core SQL Server object extraction: connection management, DDL generators, topological sort, dependency resolution.'
    PowerShellVersion = '5.1'
    RootModule        = 'SqlExtractCore.psm1'
    FunctionsToExport = @(
        'Assert-SafeDatabaseName', 'Assert-SafeInstanceName',
        'New-ConnectionString', 'Test-ServerConnection', 'Invoke-FastQuery',
        'Invoke-DatabaseExtraction', 'Invoke-TopologicalSort', 'Invoke-TopologicalSortWithLevels',
        'Resolve-TableOrder', 'Resolve-ProgrammableObjectOrder', 'Resolve-DatabaseOrder',
        'New-SchemaDDL', 'New-ScalarTypeDDL', 'New-TableTypeDDL', 'New-TableDDL',
        'New-ForeignKeyDDL', 'New-EmptyStoredProcedure', 'New-EmptyScalarFunction',
        'New-EmptyTableFunction', 'New-EmptyView', 'New-EmptyTrigger',
        'Format-ColumnDataType', 'Format-FileContent', 'Write-ObjectFile',
        'Write-Banner', 'Write-SectionHeader', 'Write-FinalSummary',
        'Get-DatabaseListQuery', 'Get-SchemaQuery', 'Get-UserDefinedTypeQuery',
        'Get-TableTypeColumnsQuery', 'Get-TablesQuery', 'Get-TableColumnsQuery',
        'Get-ViewColumnsQuery', 'Get-TableConstraintsQuery', 'Get-ForeignKeysQuery',
        'Get-IndexesQuery', 'Get-ProgrammableObjectsFullQuery', 'Get-ProgrammableObjectsSignatureQuery',
        'Get-ObjectDependenciesQuery', 'Get-CrossDbDependenciesQuery', 'Get-CrossDbSynonymQuery',
        'Get-CrossDbLinkedServerScanQuery', 'Get-TableListQuery',
        'Get-ProgrammableObjectListQuery', 'Get-MockObjectsQuery',
        'Repair-ObjectDefinitionName'
    )
    PrivateData = @{
        PSData = @{
            Tags = @('SQL', 'SQLServer', 'DDL', 'Extract', 'Database')
        }
    }
}
