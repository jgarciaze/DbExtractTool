@{
    ModuleVersion     = '1.0.0'
    Author            = 'Jonathan Garcia'
    Description       = 'Phased DDL extraction: constraint-ordered output in Phase1_Structure / Phase2_Constraints / Phase3_Programmable structure.'
    PowerShellVersion = '5.1'
    RootModule        = 'SqlExtractPhased.psm1'
    # RequiredModules omitted — flat Modules\ folder prevents PSModulePath resolution.
    # SqlExtractCore is loaded by Import-Module in SqlExtractPhased.psm1 body.
    FunctionsToExport = @(
        'New-TableDDLNoConstraints', 'New-PrimaryKeyDDL', 'New-UniqueConstraintDDL',
        'New-CheckConstraintDDL', 'New-DefaultConstraintDDL', 'New-IndexDDL',
        'Write-PhasedObjectFile', 'Invoke-PhasedDatabaseExtraction'
    )
    PrivateData = @{
        PSData = @{
            Tags = @('SQL', 'SQLServer', 'DDL', 'Phased', 'Extract')
        }
    }
}
