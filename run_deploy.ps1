param(
    [string]$SourcePath,
    [string]$DeployScope = 'A',
    [string]$Database    = '',
    [string]$Databases   = '',
    [switch]$DryRun
)
Set-Location "C:\DbExtractTool\Scripts"
$splat = @{
    Instance    = 'DESKTOP-PLRC51U'
    AuthMethod  = 'S'
    Username    = 'sa'
    Password    = 'GOsql.9520'
    TrustCert   = 'Y'
    SourcePath  = $SourcePath
    DeployScope = $DeployScope
    DryRun      = $DryRun
}
if ($Database)  { $splat['Database']  = $Database }
if ($Databases) { $splat['Databases'] = $Databases }
.\Deploy-SqlExtract.ps1 @splat *>&1 | Tee-Object -FilePath "C:\DbExtractTool\deploy_run.log"
