#Requires -Version 5.1
# ============================================================
# InteractiveExtract.ps1
# Interactive SQL Server database object extraction with
# dependency-ordered, sequentially numbered output files.
# ============================================================

param(
    [string]$Instance            = '',
    [string]$AuthMethod          = '',   # W or S
    [string]$Username            = '',
    [string]$Password            = '',
    [string]$TrustCert           = '',   # Y or N
    [string]$ExtractionMethod    = '',   # S or A
    [string]$Database            = '',
    [string]$ObjectTypes         = '',   # A, R, P, or S
    [string]$ObjectTypeSelection = '',
    [string]$ObjectBody          = '',   # F or E
    [string]$OutputPath          = '',
    [switch]$Help
)

# Import shared module
$modulePath = Join-Path (Split-Path $PSScriptRoot -Parent) "Modules\SqlExtractCore.psd1"
Import-Module $modulePath -Force

# NonInteractive-safe wrapper for Read-Host (throws in -NonInteractive mode)
function Read-HostSafe {
    param([string]$Prompt = '')
    try { Microsoft.PowerShell.Utility\Read-Host $Prompt } catch { '' }
}

#region ============ Help ============

function Write-HelpContent {
    $sep = '=' * 65
    Write-Host $sep -ForegroundColor Cyan
    Write-Host "  InteractiveExtract.ps1  --  HELP" -ForegroundColor Cyan
    Write-Host "  SQL Server database object extraction with dependency-ordered," -ForegroundColor Cyan
    Write-Host "  sequentially numbered output files." -ForegroundColor Cyan
    Write-Host $sep -ForegroundColor Cyan
    Write-Host ""
    Write-Host "USAGE" -ForegroundColor Cyan
    Write-Host "  .\InteractiveExtract.ps1 [parameters]" -ForegroundColor Gray
    Write-Host "  .\InteractiveExtract.ps1   # no params = fully interactive" -ForegroundColor Gray
    Write-Host ""
    Write-Host "CONNECTION" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Instance" -ForegroundColor Yellow -NoNewline
    Write-Host "  server[\instance]          REQUIRED"
    Write-Host "      SQL Server to connect to."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-AuthMethod" -ForegroundColor Yellow -NoNewline
    Write-Host "  W/S                        default: W"
    Write-Host "      W = Windows Authentication   S = SQL Server Authentication"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Username" -ForegroundColor Yellow -NoNewline
    Write-Host "  string                     required when -AuthMethod S"
    Write-Host "  " -NoNewline; Write-Host "-Password" -ForegroundColor Yellow -NoNewline
    Write-Host "  string                     required when -AuthMethod S"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-TrustCert" -ForegroundColor Yellow -NoNewline
    Write-Host "  Y/N                        default: Y"
    Write-Host "      Y = Trust SSL cert (dev/internal)   N = Validate cert (production)"
    Write-Host ""
    Write-Host "EXTRACTION" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ExtractionMethod" -ForegroundColor Yellow -NoNewline
    Write-Host "  S/A                        default: A"
    Write-Host "      S = Single  extract one database only (requires -Database)"
    Write-Host "      A = All     discover and extract every database using 4 parallel jobs"
    Write-Host "      When to use: S for a quick targeted export; A for a full server snapshot."
    Write-Host "      Note: produces flat, numbered output files. For cross-DB dependency"
    Write-Host "            ordering and phased deployment use DBobjectExtract.ps1."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Database" -ForegroundColor Yellow -NoNewline
    Write-Host "  name                       required when -ExtractionMethod S"
    Write-Host ""
    Write-Host "OBJECT SELECTION" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ObjectTypes" -ForegroundColor Yellow -NoNewline
    Write-Host "  A/R/P/S                    default: R"
    Write-Host "      A = All          schemas, types, tables, views, SPs, functions, triggers"
    Write-Host "      R = Relational   schemas, types, tables, views only (no programmable)"
    Write-Host "      P = Programmable SPs, scalar functions, table functions, triggers only"
    Write-Host "      S = Specify      custom selection, requires -ObjectTypeSelection"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ObjectTypeSelection" -ForegroundColor Yellow -NoNewline
    Write-Host "  1,3,5,...                  required when -ObjectTypes S"
    Write-Host "      1=Schemas  2=User-Defined Types  3=Tables     4=Views"
    Write-Host "      5=Stored Procedures              6=Scalar Fns  7=Table Fns  8=Triggers"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ObjectBody" -ForegroundColor Yellow -NoNewline
    Write-Host "  F/E                        default: E"
    Write-Host "      F = Full   complete object definitions with all code -- use for deployment"
    Write-Host "      E = Empty  parameter/signature stubs with empty bodies -- schema reference"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-OutputPath" -ForegroundColor Yellow -NoNewline
    Write-Host "  path                       REQUIRED -- created if it does not exist"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Help" -ForegroundColor Yellow
    Write-Host "      Display this help message and exit."
    Write-Host ""
    Write-Host "EXAMPLES" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  # Show this help" -ForegroundColor DarkGray
    Write-Host "  .\InteractiveExtract.ps1 -Help" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Extract all databases, full objects (4 parallel jobs)" -ForegroundColor DarkGray
    Write-Host "  .\InteractiveExtract.ps1 -Instance ""SQLPROD01"" ``" -ForegroundColor Gray
    Write-Host "      -ExtractionMethod A -ObjectTypes A -ObjectBody F ``" -ForegroundColor Gray
    Write-Host "      -OutputPath ""C:\Extract\All""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Extract single database, relational only" -ForegroundColor DarkGray
    Write-Host "  .\InteractiveExtract.ps1 -Instance ""SQLDEV01"" ``" -ForegroundColor Gray
    Write-Host "      -ExtractionMethod S -Database ""AppDB"" ``" -ForegroundColor Gray
    Write-Host "      -ObjectTypes R -OutputPath ""C:\Extract\AppDB""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Custom object types (tables + views + stored procedures)" -ForegroundColor DarkGray
    Write-Host "  .\InteractiveExtract.ps1 -Instance ""SQLDEV01"" ``" -ForegroundColor Gray
    Write-Host "      -ExtractionMethod S -Database ""AppDB"" ``" -ForegroundColor Gray
    Write-Host "      -ObjectTypes S -ObjectTypeSelection ""3,4,5"" ``" -ForegroundColor Gray
    Write-Host "      -ObjectBody F -OutputPath ""C:\Extract\AppDB_Custom""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Interactive -- all prompts appear" -ForegroundColor DarkGray
    Write-Host "  .\InteractiveExtract.ps1" -ForegroundColor Gray
    Write-Host ""
    Write-Host $sep -ForegroundColor Cyan
}

#endregion

#region ============ Interactive Parameter Collection ============

function Get-ExtractionParameters {
    param([hashtable]$P = @{})
    $config = @{}

    # 1. OriginInstance (required)
    if ($P.Instance) {
        $config.OriginInstance = $P.Instance
    } else {
        do {
            $val = Read-HostSafe "1. SQL Server Instance (e.g. server\instance)"
            $val = $val.Trim()
        } while (-not $val)
        $config.OriginInstance = $val
    }

    # 2. AuthenticationMethod
    if ($P.AuthMethod) {
        $config.AuthMethod = $P.AuthMethod.Trim().ToUpper()
    } else {
        $authChoice = Read-HostSafe "2. Authentication - [W]indows / S(QL) (default: W)"
        $config.AuthMethod = if ($authChoice.Trim()) { $authChoice.Trim().ToUpper() } else { 'W' }
    }

    if ($config.AuthMethod -eq 'S') {
        if ($P.Username) {
            $config.Username = $P.Username
        } else {
            do { $config.Username = (Read-HostSafe "   SQL Username").Trim() } while (-not $config.Username)
        }
        if ($P.Password) {
            $config.Password = $P.Password
        } else {
            do { $config.Password = (Read-HostSafe "   SQL Password").Trim() } while (-not $config.Password)
        }
    }

    # 3. TrustServerCertificate
    if ($P.TrustCert) {
        $config.TrustServerCertificate = ($P.TrustCert.Trim().ToUpper() -eq 'Y')
    } else {
        $trustChoice = Read-HostSafe "3. Trust Server Certificate? [Y] / N (default: Y)"
        $trustChoice = if ($trustChoice.Trim()) { $trustChoice.Trim().ToUpper() } else { 'Y' }
        $config.TrustServerCertificate = ($trustChoice -eq 'Y')
    }

    # 4. DBExtractionMethod
    if ($P.ExtractionMethod) {
        $dbChoice = $P.ExtractionMethod.Trim().ToUpper()
    } else {
        $dbChoice = Read-HostSafe "4. Database extraction - S(ingle) / [A]ll (default: A)"
        $dbChoice = if ($dbChoice.Trim()) { $dbChoice.Trim().ToUpper() } else { 'A' }
    }
    $config.DBExtractionMethod = $dbChoice

    if ($dbChoice -eq 'S') {
        if ($P.Database) {
            $config.DbNameToExtract = $P.Database
        } else {
            do { $config.DbNameToExtract = (Read-HostSafe "   Database name").Trim() } while (-not $config.DbNameToExtract)
        }
    }

    # 5. ObjectTypes
    Write-Host ""
    Write-Host "   Object Types:" -ForegroundColor Gray
    Write-Host "     A = All (schemas, types, tables, views, SPs, functions, triggers)" -ForegroundColor Gray
    Write-Host "     R = Relational only (schemas, types, tables, views)" -ForegroundColor Gray
    Write-Host "     P = Programmable only (SPs, scalar fn, table fn, triggers)" -ForegroundColor Gray
    Write-Host "     S = Specify (pick from numbered list)" -ForegroundColor Gray
    if ($P.ObjectTypes) {
        $objChoice = $P.ObjectTypes.Trim().ToUpper()
    } else {
        $objChoice = Read-HostSafe "5. Object types - A / [R] / P / S (default: R)"
        $objChoice = if ($objChoice.Trim()) { $objChoice.Trim().ToUpper() } else { 'R' }
    }

    # Initialize all flags to false
    $config.ExtractSchemas      = $false
    $config.ExtractTypes        = $false
    $config.ExtractTables       = $false
    $config.ExtractViews        = $false
    $config.ExtractSPs          = $false
    $config.ExtractScalarFn     = $false
    $config.ExtractTableFn      = $false
    $config.ExtractTriggers     = $false

    switch ($objChoice) {
        'A' {
            $config.ExtractSchemas = $true; $config.ExtractTypes = $true
            $config.ExtractTables = $true; $config.ExtractViews = $true
            $config.ExtractSPs = $true; $config.ExtractScalarFn = $true
            $config.ExtractTableFn = $true; $config.ExtractTriggers = $true
        }
        'R' {
            $config.ExtractSchemas = $true; $config.ExtractTypes = $true
            $config.ExtractTables = $true; $config.ExtractViews = $true
        }
        'P' {
            $config.ExtractSPs = $true; $config.ExtractScalarFn = $true
            $config.ExtractTableFn = $true; $config.ExtractTriggers = $true
        }
        'S' {
            Write-Host "   Select object types (comma-separated, e.g. 1,3,5):" -ForegroundColor Gray
            Write-Host "     1. Schemas" -ForegroundColor Gray
            Write-Host "     2. User-Defined Types" -ForegroundColor Gray
            Write-Host "     3. Tables" -ForegroundColor Gray
            Write-Host "     4. Views" -ForegroundColor Gray
            Write-Host "     5. Stored Procedures" -ForegroundColor Gray
            Write-Host "     6. Scalar Functions" -ForegroundColor Gray
            Write-Host "     7. Table Functions" -ForegroundColor Gray
            Write-Host "     8. Triggers" -ForegroundColor Gray
            if ($P.ObjectTypeSelection) {
                $picks = $P.ObjectTypeSelection -split ',' | ForEach-Object { $_.Trim() }
            } else {
                $picks = (Read-HostSafe "   Selection").Trim() -split ',' | ForEach-Object { $_.Trim() }
            }
            if ($picks -contains '1') { $config.ExtractSchemas = $true }
            if ($picks -contains '2') { $config.ExtractTypes = $true }
            if ($picks -contains '3') { $config.ExtractTables = $true }
            if ($picks -contains '4') { $config.ExtractViews = $true }
            if ($picks -contains '5') { $config.ExtractSPs = $true }
            if ($picks -contains '6') { $config.ExtractScalarFn = $true }
            if ($picks -contains '7') { $config.ExtractTableFn = $true }
            if ($picks -contains '8') { $config.ExtractTriggers = $true }
        }
    }

    # Determine if any programmable types are selected
    $hasProgrammable = $config.ExtractViews -or $config.ExtractSPs -or $config.ExtractScalarFn -or $config.ExtractTableFn -or $config.ExtractTriggers

    # 6. ObjectBody (skip when only relational)
    if ($hasProgrammable) {
        Write-Host ""
        Write-Host "   Object Body:" -ForegroundColor Gray
        Write-Host "     F = Full (actual object definitions)" -ForegroundColor Gray
        Write-Host "     E = Empty (stub with parameter signatures)" -ForegroundColor Gray
        if ($P.ObjectBody) {
            $bodyChoice = $P.ObjectBody.Trim().ToUpper()
        } else {
            $bodyChoice = Read-HostSafe "6. Object body - F / [E] (default: E)"
            $bodyChoice = if ($bodyChoice.Trim()) { $bodyChoice.Trim().ToUpper() } else { 'E' }
        }
        $config.ObjectBody = $bodyChoice
    } else {
        $config.ObjectBody = 'N/A'
        Write-Host "6. Object body - SKIPPED (no programmable types selected)" -ForegroundColor DarkGray
    }

    # 7. ExtractedLocalPath (required)
    if ($P.OutputPath) {
        $config.ExtractedLocalPath = $P.OutputPath
    } else {
        do {
            $val = Read-HostSafe "7. Output folder path"
            $val = $val.Trim()
        } while (-not $val)
        $config.ExtractedLocalPath = $val
    }

    return $config
}

#endregion

#region ============ Parallel Orchestration ============

function Start-ParallelExtraction {
    param(
        [array]$Databases,
        [string]$ConnectionString,
        [string]$BasePath,
        [hashtable]$Config,
        [int]$MaxParallelJobs = 4
    )

    $configJson = $Config | ConvertTo-Json -Depth 10
    $coreModulePath = Join-Path (Split-Path $PSScriptRoot -Parent) "Modules\SqlExtractCore.psd1"

    $processDbScript = {
        param($ModulePath, $DbName, $ConnString, $BasePath, $ConfigJson)

        Import-Module $ModulePath -Force

        $cfg = $ConfigJson | ConvertFrom-Json
        $cfgHash = @{}
        $cfg.PSObject.Properties | ForEach-Object { $cfgHash[$_.Name] = $_.Value }

        Invoke-DatabaseExtraction -DbName $DbName -ConnectionString $ConnString `
            -BasePath $BasePath -Config $cfgHash
    }

    $results = @()
    $completed = 0
    $jobs = @()

    foreach ($db in $Databases) {
        $dbName = $db.name

        # Throttle: wait if too many running
        while ((Get-Job -State Running).Count -ge $MaxParallelJobs) {
            Start-Sleep -Milliseconds 500

            $finishedJobs = Get-Job -State Completed
            foreach ($job in $finishedJobs) {
                $result = Receive-Job -Job $job
                Remove-Job -Job $job
                $completed++
                $results += $result

                if ($result.Success) {
                    Write-Host "  [$completed/$($Databases.Count)] $($result.Database) - $($result.ObjectCount) objects in $($result.Duration)s" -ForegroundColor Green
                    if ($result.Stats) {
                        foreach ($type in ($result.Stats.Keys | Sort-Object)) {
                            Write-Host "    $type : $($result.Stats[$type])" -ForegroundColor Gray
                        }
                    }
                } else {
                    Write-Host "  [$completed/$($Databases.Count)] $($result.Database) - ERROR: $($result.Message)" -ForegroundColor Red
                }
            }
        }

        $job = Start-Job -ScriptBlock $processDbScript -ArgumentList $coreModulePath, $dbName, $ConnectionString, $BasePath, $configJson
        $jobs += $job
        Write-Host "  Started: $dbName" -ForegroundColor Cyan
    }

    # Wait for remaining
    Write-Host ""
    Write-Host "  Waiting for remaining jobs..." -ForegroundColor Yellow
    while ((Get-Job -State Running).Count -gt 0) {
        Start-Sleep -Seconds 1
        $finishedJobs = Get-Job -State Completed
        foreach ($job in $finishedJobs) {
            $result = Receive-Job -Job $job
            Remove-Job -Job $job
            $completed++
            $results += $result

            if ($result.Success) {
                Write-Host "  [$completed/$($Databases.Count)] $($result.Database) - $($result.ObjectCount) objects in $($result.Duration)s" -ForegroundColor Green
                if ($result.Stats) {
                    foreach ($type in ($result.Stats.Keys | Sort-Object)) {
                        Write-Host "    $type : $($result.Stats[$type])" -ForegroundColor Gray
                    }
                }
            } else {
                Write-Host "  [$completed/$($Databases.Count)] $($result.Database) - ERROR: $($result.Message)" -ForegroundColor Red
            }
        }
    }

    # Cleanup
    Get-Job | Remove-Job -Force

    return $results
}

#endregion

#region ============ Main Orchestration ============

# Show help and exit if requested
if ($Help) { Write-HelpContent; return }

# Banner
Write-Banner

# Collect parameters
$config = Get-ExtractionParameters -P @{
    Instance            = $Instance
    AuthMethod          = $AuthMethod
    Username            = $Username
    Password            = $Password
    TrustCert           = $TrustCert
    ExtractionMethod    = $ExtractionMethod
    Database            = $Database
    ObjectTypes         = $ObjectTypes
    ObjectTypeSelection = $ObjectTypeSelection
    ObjectBody          = $ObjectBody
    OutputPath          = $OutputPath
}

# Build connection string
$connectionString = New-ConnectionString -Config $config

# Config summary
Write-SectionHeader "Configuration Summary"
Write-Host "  Instance:       $($config.OriginInstance)" -ForegroundColor White
Write-Host "  Authentication: $(if ($config.AuthMethod -eq 'S') { "SQL ($($config.Username))" } else { 'Windows' })" -ForegroundColor White
Write-Host "  Trust Cert:     $($config.TrustServerCertificate)" -ForegroundColor White
Write-Host "  DB Mode:        $(if ($config.DBExtractionMethod -eq 'S') { "Single ($($config.DbNameToExtract))" } else { 'All' })" -ForegroundColor White
$selectedTypes = @()
if ($config.ExtractSchemas)  { $selectedTypes += 'Schemas' }
if ($config.ExtractTypes)    { $selectedTypes += 'Types' }
if ($config.ExtractTables)   { $selectedTypes += 'Tables' }
if ($config.ExtractViews)    { $selectedTypes += 'Views' }
if ($config.ExtractSPs)      { $selectedTypes += 'SPs' }
if ($config.ExtractScalarFn) { $selectedTypes += 'ScalarFn' }
if ($config.ExtractTableFn)  { $selectedTypes += 'TableFn' }
if ($config.ExtractTriggers) { $selectedTypes += 'Triggers' }
Write-Host "  Object Types:   $($selectedTypes -join ', ')" -ForegroundColor White
Write-Host "  Object Body:    $($config.ObjectBody)" -ForegroundColor White
Write-Host "  Output Path:    $($config.ExtractedLocalPath)" -ForegroundColor White

# Test connection
Write-SectionHeader "Testing Connection"
if (-not (Test-ServerConnection -ConnectionString $connectionString)) {
    Write-Host "Cannot connect to server. Exiting." -ForegroundColor Red
    return
}
Write-Host "  Connection OK" -ForegroundColor Green

# Create output directory
if (-not (Test-Path $config.ExtractedLocalPath)) {
    New-Item -Path $config.ExtractedLocalPath -ItemType Directory -Force | Out-Null
}

$totalStartTime = Get-Date

# Extract
if ($config.DBExtractionMethod -eq 'S') {
    # Single database
    Write-SectionHeader "Extracting: $($config.DbNameToExtract)"
    $result = Invoke-DatabaseExtraction -DbName $config.DbNameToExtract -ConnectionString $connectionString -BasePath $config.ExtractedLocalPath -Config $config

    if ($result.Success) {
        Write-Host "  $($result.ObjectCount) objects in $($result.Duration)s" -ForegroundColor Green
        if ($result.Stats) {
            foreach ($type in ($result.Stats.Keys | Sort-Object)) {
                Write-Host "    $type : $($result.Stats[$type])" -ForegroundColor Gray
            }
        }
    } else {
        Write-Host "  ERROR: $($result.Message)" -ForegroundColor Red
    }
    $allResults = @($result)
} else {
    # All databases
    Write-SectionHeader "Discovering Databases"
    $databases = Invoke-FastQuery -ConnectionString $connectionString -Database 'master' -Query (Get-DatabaseListQuery)
    Write-Host "  Found $($databases.Count) databases" -ForegroundColor Green

    Write-SectionHeader "Extracting (4 parallel jobs)"
    $allResults = Start-ParallelExtraction -Databases $databases -ConnectionString $connectionString -BasePath $config.ExtractedLocalPath -Config $config -MaxParallelJobs 4
}

# Final summary
Write-FinalSummary -Results $allResults -StartTime $totalStartTime -OutputPath $config.ExtractedLocalPath

#endregion
