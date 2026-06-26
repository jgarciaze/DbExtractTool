<#
.SYNOPSIS
    Regenerates mock_environment.sql and stub_repair.sql from existing Phase files
    without needing a live server connection. Reads all data from the deployment
    manifest and re-runs Export-MockEnvironmentScript / Export-StubRepairScript
    so that code changes (e.g. CHG038 column-type improvements) are reflected
    without a full re-extraction.

.PARAMETER MockRoot
    Root folder containing Phase1/Phase2/Phase3 sub-folders and _deployment_manifest.json.
    Default: C:\DbExtractTool\DDLWC\WireCompliance_Mock

.PARAMETER PrimaryDatabase
    Name of the primary database (used in output file names).
    Default: WireCompliance

.PARAMETER LocalInstance
    Local SQL Server instance used as dummy connection target (connections will fail
    for cross-DB deps that don't exist locally → catch block uses BlindStubMap).
    Default: localhost
#>
param(
    [string]$MockRoot        = 'C:\DbExtractTool\DDLWC\WireCompliance_Mock',
    [string]$PrimaryDatabase = 'WireCompliance',
    [string]$LocalInstance   = 'localhost'
)

$ErrorActionPreference = 'Stop'

# ── Load modules ────────────────────────────────────────────────────────────
$moduleBase = Join-Path (Split-Path $PSScriptRoot -Parent) 'Modules'
Import-Module (Join-Path $moduleBase 'SqlExtractDependencies.psd1') -Force
Import-Module (Join-Path $moduleBase 'SqlExtractCore.psd1')         -Force

# ── Read manifest ────────────────────────────────────────────────────────────
$manifestPath = Join-Path $MockRoot '_deployment_manifest.json'
if (-not (Test-Path $manifestPath)) { throw "Manifest not found: $manifestPath" }

$manifest = Get-Content $manifestPath -Raw | ConvertFrom-Json
Write-Host "Manifest loaded: $($manifest.total_scripts) scripts, $($manifest.total_cross_db_dependencies) cross-DB deps" -ForegroundColor Cyan

# ── Build AllScripts from Phase folder structure ─────────────────────────────
Write-Host 'Scanning Phase files...' -ForegroundColor Cyan
$allScripts = [System.Collections.Generic.List[object]]::new()

$typeMap = @{
    'StoredProcedures' = 'STORED_PROCEDURE'
    'Views'            = 'VIEW'
    'Functions'        = 'FUNCTION'
    'Triggers'         = 'TRIGGER'
    'Tables'           = 'TABLE'
    'Schemas'          = 'SCHEMA'
    'Types'            = 'TYPE'
    'PrimaryKeys'      = 'PRIMARY_KEY'
    'ForeignKeys'      = 'FOREIGN_KEY'
    'Indexes'          = 'INDEX'
    'UniqueConstraints'= 'UNIQUE_CONSTRAINT'
    'CheckConstraints' = 'CHECK_CONSTRAINT'
    'DefaultConstraints'='DEFAULT_CONSTRAINT'
}

foreach ($phase in @('Phase1_Structure','Phase2_Constraints','Phase3_Programmable')) {
    $phaseDir = Join-Path $MockRoot $phase
    if (-not (Test-Path $phaseDir)) { continue }
    Get-ChildItem $phaseDir -Recurse -Filter '*.sql' | ForEach-Object {
        $rel      = $_.FullName.Substring($MockRoot.Length).TrimStart('\','/')
        $parts    = $rel -split '[/\\]'
        # parts: [phase, dbName, subfolder, file]
        $dbName   = if ($parts.Count -ge 2) { $parts[1] } else { $PrimaryDatabase }
        $subFolder= if ($parts.Count -ge 3) { $parts[2] } else { '' }
        $objType  = if ($typeMap.ContainsKey($subFolder)) { $typeMap[$subFolder] } else { $subFolder.ToUpper() }
        $baseName = $_.BaseName -replace '^\d+_', ''   # strip sequence prefix
        $allScripts.Add([PSCustomObject]@{
            phase       = $phase
            database    = $dbName
            file        = $rel
            object_type = $objType
            object_name = $baseName
        })
    }
}
Write-Host "  $($allScripts.Count) script files indexed" -ForegroundColor Gray

# ── Auto-detect linked_server_name from Phase3 file bodies ──────────────────
Write-Host 'Detecting linked server names from Phase3 scripts...' -ForegroundColor Cyan
$lsDbMap = @{}   # DB_UPPER -> LINKEDSERVERNAME
$phase3Scripts = @($allScripts | Where-Object { $_.phase -eq 'Phase3_Programmable' })
foreach ($s in $phase3Scripts) {
    $fp = Join-Path $MockRoot $s.file
    if (-not (Test-Path $fp)) { continue }
    $body = [System.IO.File]::ReadAllText($fp)
    $hits = [regex]::Matches($body, '(?i)(SQLMAIN|SQLDATAENTRY)\]?\.\[?([A-Za-z_][A-Za-z0-9_]*)\]?\.')
    foreach ($h in $hits) {
        $lsName = $h.Groups[1].Value.ToUpper()
        $dbName = $h.Groups[2].Value.ToUpper()
        if (-not $lsDbMap.ContainsKey($dbName)) { $lsDbMap[$dbName] = $lsName }
    }
}
$lsDbMap.GetEnumerator() | Sort-Object Key | ForEach-Object {
    Write-Host "  DB: $($_.Key)  ->  LinkedServer: $($_.Value)" -ForegroundColor Gray
}

# ── Build CrossDbDeps from manifest ──────────────────────────────────────────
# Manifest uses source_object / target_object with schema prefixes;
# code expects referencing_object and bare target_object names.
Write-Host 'Building cross-DB dependency list...' -ForegroundColor Cyan
$crossDbDeps = @($manifest.cross_database_dependencies | ForEach-Object {
    $tObj = ($_.target_object -replace '^[a-zA-Z_][a-zA-Z0-9_]*\.', '')   # strip schema prefix
    $tDbUp = $_.target_database.ToUpper()
    $lsName = if ($lsDbMap.ContainsKey($tDbUp)) { $lsDbMap[$tDbUp] } else { '' }
    [PSCustomObject]@{
        source_database    = $_.source_database
        referencing_object = $_.source_object       # already schema-prefixed (dbo.SpName)
        target_database    = $_.target_database
        target_object      = $tObj                  # bare name or (linked_server_ref)
        dependency_source  = $_.dependency_source
        linked_server_name = $lsName
    }
})
Write-Host "  $($crossDbDeps.Count) deps loaded" -ForegroundColor Gray

# ── Build BlindStubMap via Get-StubColumnRefs ────────────────────────────────
# For every unique target database, scan SP bodies for column references.
# No server connection needed — purely file-based.
Write-Host 'Building BlindStubMap from Phase3 files...' -ForegroundColor Cyan
$blindStubMap = @{}

$targetDbs = @($crossDbDeps |
    Where-Object { $_.target_object -ne '(linked_server_ref)' } |
    Select-Object -ExpandProperty target_database -Unique |
    Sort-Object)

foreach ($tdb in $targetDbs) {
    $tables = @($crossDbDeps |
        Where-Object { $_.target_database.ToUpper() -eq $tdb.ToUpper() -and $_.target_object -ne '(linked_server_ref)' } |
        Select-Object -ExpandProperty target_object -Unique |
        Where-Object { $_ })

    if ($tables.Count -eq 0) { continue }

    Write-Host "  Scanning for [$tdb] ($($tables.Count) tables)..." -ForegroundColor Gray
    $colMap = Get-StubColumnRefs -AllScripts $allScripts -BasePath $MockRoot `
                                  -TargetDb $tdb -TargetTables $tables
    $populated = ($colMap.Values | Where-Object { $_.Count -gt 0 }).Count
    if ($populated -gt 0) {
        $blindStubMap[$tdb.ToUpper()] = $colMap
        Write-Host "    $populated table(s) with inferred columns" -ForegroundColor Gray
    }
}
Write-Host "  BlindStubMap built for $($blindStubMap.Count) database(s)" -ForegroundColor Cyan

# ── Dummy connection string (connections will fail → catch uses BlindStubMap) ─
$connStr = "Server=$LocalInstance;Database=master;Integrated Security=SSPI;TrustServerCertificate=True;Connection Timeout=3;"

# ── Init dependency log ───────────────────────────────────────────────────────
$logPath = Initialize-DependencyLog -OutputPath $MockRoot

# ── Export mock_environment.sql ───────────────────────────────────────────────
Write-Host ''
Write-Host 'Generating mock_environment.sql...' -ForegroundColor Cyan
$mockPath = Export-MockEnvironmentScript `
    -ConnectionString  $connStr `
    -PrimaryDatabase   $PrimaryDatabase `
    -CrossDbDeps       $crossDbDeps `
    -AllScripts        $allScripts `
    -BasePath          $MockRoot `
    -OutputPath        $MockRoot `
    -Instance          $manifest.instance `
    -IncludeLinkedServers $true `
    -BlindStubMap      $blindStubMap `
    -RefineStubs       $true `
    -GenerateRepairScript $false

Write-Host "  mock_environment.sql -> $mockPath" -ForegroundColor Green

# ── Export stub_repair.sql ───────────────────────────────────────────────────
Write-Host 'Generating stub_repair.sql...' -ForegroundColor Cyan
$repairPath = Export-StubRepairScript `
    -CrossDbDeps  $crossDbDeps `
    -AllScripts   $allScripts `
    -BasePath     $MockRoot `
    -OutputPath   $MockRoot `
    -PrimaryDatabase $PrimaryDatabase `
    -BlindStubMap $blindStubMap

Write-Host "  stub_repair.sql -> $repairPath" -ForegroundColor Green

# ── Export lost objects report ────────────────────────────────────────────────
Write-Host 'Generating lost_objects_report.txt...' -ForegroundColor Cyan
$lostPath = Export-LostObjectsReport `
    -BlindStubMap    $blindStubMap `
    -AllScripts      $allScripts `
    -BasePath        $MockRoot `
    -PrimaryDatabase $PrimaryDatabase `
    -OutputPath      $MockRoot `
    -Instance        $manifest.instance

Write-Host "  lost_objects_report.txt -> $lostPath" -ForegroundColor Green
Write-Host ''
Write-Host 'Mock regen complete.' -ForegroundColor Cyan
