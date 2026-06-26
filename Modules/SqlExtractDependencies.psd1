@{
    ModuleVersion     = '1.0.0'
    Author            = 'Jonathan Garcia'
    Description       = 'Cross-database dependency analysis, deployment manifest generation, and mock environment script creation.'
    PowerShellVersion = '5.1'
    RootModule        = 'SqlExtractDependencies.psm1'
    # RequiredModules omitted — flat Modules\ folder prevents PSModulePath resolution.
    # SqlExtractCore is loaded by Import-Module in SqlExtractDependencies.psm1 body.
    FunctionsToExport = @(
        'Get-AllCrossDbDependencies', 'New-DatabaseDependencyGraph',
        'Export-DeploymentManifest', 'Export-DeploymentOrder',
        'Export-DependencyAnalysisReport', 'Export-MockEnvironmentScript',
        'Initialize-DependencyLog', 'Write-DependencyLogEntry',
        'Write-PhaseSummary', 'Write-DependencyReport',
        'Invoke-CrossDbAvailabilityCheck', 'Export-LostObjectsReport',
        'Get-StubColumnRefs', 'Export-StubRepairScript'
    )
    PrivateData = @{
        PSData = @{
            Tags = @('SQL', 'SQLServer', 'Dependencies', 'Manifest', 'Mock')
        }
    }
}
