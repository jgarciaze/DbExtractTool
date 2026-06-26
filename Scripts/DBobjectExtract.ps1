#Requires -Version 5.1
# ============================================================
# DBobjectExtract.ps1
# Dependency-aware SQL Server database object extraction with
# cross-database dependency detection, 3-phase deployment
# output, and deployment manifest generation.
# ============================================================

param(
    [string]$Instance             = '',
    [string]$AuthMethod           = '',   # W or S
    [string]$Username             = '',
    [string]$Password             = '',
    [string]$TrustCert            = '',   # Y or N
    [string]$Mode                 = '',   # E or D
    [string]$AnalysisDatabases    = '',
    [string]$ExtractionMethod     = '',   # D, S, or M
    [string]$Database             = '',
    [string]$ExcludeDatabases     = '',
    [string]$ObjectTypes          = '',   # A, R, P, or S
    [string]$ObjectTypeSelection  = '',
    [string]$ObjectBody           = '',   # F or E
    [string]$OutputPath           = '',
    [string]$ExportManifest       = '',   # Y or N
    [string]$LinkedServer         = '',   # Y or N — include linked server loopback in mock output
    [string]$DependencyCheck      = '',   # Y or N — reserved, no action (future feature)
    [string]$RefineStubs          = '',   # Y or N — scan SP bodies to enrich blind stub table columns
    [switch]$Help
)

# Import all three modules
$moduleBase = Join-Path (Split-Path $PSScriptRoot -Parent) "Modules"
Import-Module (Join-Path $moduleBase "SqlExtractPhased.psd1")       -Force
Import-Module (Join-Path $moduleBase "SqlExtractDependencies.psd1") -Force
Import-Module (Join-Path $moduleBase "SqlExtractCore.psd1")         -Force

# NonInteractive-safe wrapper for Read-Host (throws in -NonInteractive mode)
function Read-HostSafe {
    param([string]$Prompt = '')
    try { Microsoft.PowerShell.Utility\Read-Host $Prompt } catch { '' }
}

#region ============ Help ============

function Write-HelpContent {
    $sep = '=' * 65
    Write-Host $sep -ForegroundColor Cyan
    Write-Host "  DBobjectExtract.ps1  --  HELP" -ForegroundColor Cyan
    Write-Host "  Dependency-aware SQL Server database object extraction" -ForegroundColor Cyan
    Write-Host $sep -ForegroundColor Cyan
    Write-Host ""
    Write-Host "USAGE" -ForegroundColor Cyan
    Write-Host "  .\DBobjectExtract.ps1 [parameters]" -ForegroundColor Gray
    Write-Host "  .\DBobjectExtract.ps1   # no params = fully interactive" -ForegroundColor Gray
    Write-Host ""
    Write-Host "CONNECTION" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Instance" -ForegroundColor Yellow -NoNewline
    Write-Host "  server[\instance]          REQUIRED"
    Write-Host "      SQL Server to connect to."
    Write-Host "      Examples:  SQLPROD01  or  SQLPROD01\DEV2022"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-AuthMethod" -ForegroundColor Yellow -NoNewline
    Write-Host "  W/S                        default: W"
    Write-Host "      W = Windows Authentication (current user, no credentials needed)"
    Write-Host "      S = SQL Server Authentication (requires -Username and -Password)"
    Write-Host "      When to use S: SQL auth environments, CI/CD pipelines, cross-domain."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Username" -ForegroundColor Yellow -NoNewline
    Write-Host "  string                     required when -AuthMethod S"
    Write-Host "  " -NoNewline; Write-Host "-Password" -ForegroundColor Yellow -NoNewline
    Write-Host "  string                     required when -AuthMethod S"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-TrustCert" -ForegroundColor Yellow -NoNewline
    Write-Host "  Y/N                        default: Y"
    Write-Host "      Y = Trust the server SSL certificate (dev/internal servers)"
    Write-Host "      N = Validate the certificate (recommended for production)"
    Write-Host ""
    Write-Host "SCRIPT MODE" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Mode" -ForegroundColor Yellow -NoNewline
    Write-Host "  E/D                        default: E"
    Write-Host "      E = Extraction        extract database objects to files for deployment"
    Write-Host "      D = Dependency Anal.  generate cross-DB dependency reports, no extraction"
    Write-Host "      Use D first to understand dependencies before deciding what to extract."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-AnalysisDatabases" -ForegroundColor Yellow -NoNewline
    Write-Host "  DB1,DB2,...                D-mode only -- default: all databases"
    Write-Host "      Databases to include in dependency analysis. Leave blank to analyze all."
    Write-Host ""
    Write-Host "EXTRACTION METHOD" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ExtractionMethod" -ForegroundColor Yellow -NoNewline
    Write-Host "  D/S/M                      default: D"
    Write-Host "      D = Dependency-aware  extract ALL databases, cross-DB analysis,"
    Write-Host "                            3-phase output + manifest. Best for full migrations."
    Write-Host "      S = Single database   one database only, flat output, no manifest."
    Write-Host "                            Best for quick isolated single-database exports."
    Write-Host "      M = Mock              one DB full + compilable stubs for all cross-DB deps."
    Write-Host "                            Produces a single runnable SQL script."
    Write-Host "                            Best for dev/test without access to all production DBs."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Database" -ForegroundColor Yellow -NoNewline
    Write-Host "  name                       required when -ExtractionMethod S or M"
    Write-Host "  " -NoNewline; Write-Host "-ExcludeDatabases" -ForegroundColor Yellow -NoNewline
    Write-Host "  DB1,DB2,...                D dep-aware mode only -- default: none"
    Write-Host "      Typical use: master,model,msdb,tempdb"
    Write-Host ""
    Write-Host "OBJECT SELECTION" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ObjectTypes" -ForegroundColor Yellow -NoNewline
    Write-Host "  A/R/P/S                    default: R  (forced All in D and M modes)"
    Write-Host "      A = All          schemas, types, tables, views, SPs, functions, triggers"
    Write-Host "      R = Relational   schemas, types, tables, views only (no programmable)"
    Write-Host "      P = Programmable SPs, scalar functions, table functions, triggers only"
    Write-Host "      S = Specify      custom selection, requires -ObjectTypeSelection"
    Write-Host "      When to use: R for schema migrations; P to update code only; A for full."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ObjectTypeSelection" -ForegroundColor Yellow -NoNewline
    Write-Host "  1,3,5,...                  required when -ObjectTypes S"
    Write-Host "      1=Schemas  2=User-Defined Types  3=Tables     4=Views"
    Write-Host "      5=Stored Procedures              6=Scalar Fns  7=Table Fns  8=Triggers"
    Write-Host "      Example: 3,4,5 extracts Tables, Views, and Stored Procedures."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ObjectBody" -ForegroundColor Yellow -NoNewline
    Write-Host "  F/E                        default: E  (ignored in D and M modes)"
    Write-Host "      F = Full   complete object definitions with all code -- use for deployment"
    Write-Host "      E = Empty  parameter/signature stubs with empty bodies -- schema reference"
    Write-Host "      When to use: Always F when deploying to a target environment."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-OutputPath" -ForegroundColor Yellow -NoNewline
    Write-Host "  path                       REQUIRED -- created if it does not exist"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-ExportManifest" -ForegroundColor Yellow -NoNewline
    Write-Host "  Y/N                        D dep-aware mode only -- default: Y"
    Write-Host "      Y = generate _deployment_manifest.json (required by Deploy-SqlExtract.ps1)"
    Write-Host "      N = skip manifest. Always Y if you plan to deploy with Deploy-SqlExtract.ps1."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-LinkedServer" -ForegroundColor Yellow -NoNewline
    Write-Host "  Y/N                        M mock mode only -- default: N"
    Write-Host "      Y = include loopback linked server creation in mock environment script."
    Write-Host "          Detected server names (e.g. SQLMAIN) are configured to point to"
    Write-Host "          @@SERVERNAME, enabling 4-part object references to resolve locally."
    Write-Host "      N = skip linked server setup."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-DependencyCheck" -ForegroundColor Yellow -NoNewline
    Write-Host "  Y/N                        only when -LinkedServer Y -- default: N"
    Write-Host "      Reserved for future use. Captured but no action taken."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-RefineStubs" -ForegroundColor Yellow -NoNewline
    Write-Host "    Y/N                        M mock mode only -- default: N"
    Write-Host "      Y = Scan extracted SP/view/function bodies for column references against"
    Write-Host "          blind-stub tables (databases inaccessible during extraction)."
    Write-Host "          Generates CREATE TABLE stubs with real column names (NVARCHAR(255))."
    Write-Host "          Also generates _stub_repair.sql for patching existing deployments."
    Write-Host "      N = Generate minimal blind stubs ([_stub_col] BIT)."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Help" -ForegroundColor Yellow
    Write-Host "      Display this help message and exit."
    Write-Host ""
    Write-Host "EXAMPLES" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  # Show this help" -ForegroundColor DarkGray
    Write-Host "  .\DBobjectExtract.ps1 -Help" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Dependency analysis only" -ForegroundColor DarkGray
    Write-Host "  .\DBobjectExtract.ps1 -Instance ""SQLPROD01"" -Mode D ``" -ForegroundColor Gray
    Write-Host "      -AnalysisDatabases ""AppDB,ReportDB"" -OutputPath ""C:\Analysis""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Full dependency-aware extraction, skip system DBs" -ForegroundColor DarkGray
    Write-Host "  .\DBobjectExtract.ps1 -Instance ""SQLPROD01"" ``" -ForegroundColor Gray
    Write-Host "      -ExtractionMethod D -ExcludeDatabases ""master,model,msdb,tempdb"" ``" -ForegroundColor Gray
    Write-Host "      -OutputPath ""C:\Extract\AllDbs""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Single database, all objects, full bodies (SQL auth)" -ForegroundColor DarkGray
    Write-Host "  .\DBobjectExtract.ps1 -Instance ""SQLPROD01"" ``" -ForegroundColor Gray
    Write-Host "      -AuthMethod S -Username ""sa"" -Password ""MyP@ss"" ``" -ForegroundColor Gray
    Write-Host "      -ExtractionMethod S -Database ""AppDB"" ``" -ForegroundColor Gray
    Write-Host "      -ObjectTypes A -ObjectBody F -OutputPath ""C:\Extract\AppDB""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Mock environment for dev/test" -ForegroundColor DarkGray
    Write-Host "  .\DBobjectExtract.ps1 -Instance ""SQLPROD01"" ``" -ForegroundColor Gray
    Write-Host "      -ExtractionMethod M -Database ""AppDB"" -OutputPath ""C:\Extract\AppDB_Mock""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Relational schema only (tables + views), no code" -ForegroundColor DarkGray
    Write-Host "  .\DBobjectExtract.ps1 -Instance ""SQLDEV01"" ``" -ForegroundColor Gray
    Write-Host "      -ExtractionMethod S -Database ""AppDB"" ``" -ForegroundColor Gray
    Write-Host "      -ObjectTypes R -OutputPath ""C:\Extract\AppDB_Schema""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Interactive -- all prompts appear" -ForegroundColor DarkGray
    Write-Host "  .\DBobjectExtract.ps1" -ForegroundColor Gray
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
            $val = if ($val) { $val.Trim() } else { '' }
        } while (-not $val)
        $config.OriginInstance = $val
    }

    # 2. AuthenticationMethod
    if ($P.AuthMethod) {
        $config.AuthMethod = $P.AuthMethod.Trim().ToUpper()
    } else {
        $authChoice = Read-HostSafe "2. Authentication - [W]indows / S(QL) (default: W)"
        $config.AuthMethod = if ($authChoice -and $authChoice.Trim()) { $authChoice.Trim().ToUpper() } else { 'W' }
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
        $trustChoice = if ($trustChoice -and $trustChoice.Trim()) { $trustChoice.Trim().ToUpper() } else { 'Y' }
        $config.TrustServerCertificate = ($trustChoice -eq 'Y')
    }

    # 4. Mode - Extraction or Dependency Analysis
    if ($P.Mode) {
        $modeChoice = $P.Mode.Trim().ToUpper()
    } else {
        $modeChoice = Read-HostSafe "4. Mode - [E]xtraction / D(ependency Analysis) (default: E)"
        $modeChoice = if ($modeChoice -and $modeChoice.Trim()) { $modeChoice.Trim().ToUpper() } else { 'E' }
    }
    $config.Mode = $modeChoice

    if ($modeChoice -eq 'D') {
        if ($P.ContainsKey('AnalysisDatabases')) {
            if ($P.AnalysisDatabases.Trim()) {
                $config.AnalysisDatabases = @($P.AnalysisDatabases -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            } else {
                $config.AnalysisDatabases = @()
            }
        } else {
            $dbInput = Read-HostSafe "   Database(s) to analyze - name, comma-separated list, or Enter for all"
            if ($dbInput -and $dbInput.Trim()) {
                $config.AnalysisDatabases = @($dbInput -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            } else {
                $config.AnalysisDatabases = @()
            }
        }
        if ($P.OutputPath) {
            $config.ExtractedLocalPath = $P.OutputPath
        } else {
            do {
                $val = Read-HostSafe "   Output folder path"
                $val = if ($val) { $val.Trim() } else { '' }
            } while (-not $val)
            $config.ExtractedLocalPath = $val
        }
        return $config
    }

    # 5. DBExtractionMethod - D(ependency-aware) is new default
    if ($P.ExtractionMethod) {
        $dbChoice = $P.ExtractionMethod.Trim().ToUpper()
    } else {
        Write-Host ""
        Write-Host "   Database Extraction Mode:" -ForegroundColor Gray
        Write-Host "     D = Dependency-aware (all DBs, cross-DB analysis, 3-phase output)" -ForegroundColor Gray
        Write-Host "     S = Single database (original behavior, no phasing)" -ForegroundColor Gray
        Write-Host "     M = Single database + mock cross-DB stubs + single runnable script" -ForegroundColor Gray
        $dbChoice = Read-HostSafe "5. Database extraction - [D]ependency-aware / S(ingle) / M(ock) (default: D)"
        $dbChoice = if ($dbChoice -and $dbChoice.Trim()) { $dbChoice.Trim().ToUpper() } else { 'D' }
    }
    $config.DBExtractionMethod = $dbChoice

    if ($dbChoice -eq 'S') {
        if ($P.Database) {
            $config.DbNameToExtract = $P.Database
        } else {
            do { $_rh = Read-HostSafe "   Database name"; $config.DbNameToExtract = if ($_rh) { $_rh.Trim() } else { '' } } while (-not $config.DbNameToExtract)
        }
    } elseif ($dbChoice -eq 'D') {
        if ($P.ContainsKey('ExcludeDatabases')) {
            if ($P.ExcludeDatabases.Trim()) {
                $config.ExcludeDatabases = ($P.ExcludeDatabases -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            } else {
                $config.ExcludeDatabases = @()
            }
        } else {
            $excludeInput = Read-HostSafe "   Exclude databases? (comma-separated, blank=none)"
            if ($excludeInput -and $excludeInput.Trim()) {
                $config.ExcludeDatabases = ($excludeInput -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
            } else {
                $config.ExcludeDatabases = @()
            }
        }
    } elseif ($dbChoice -eq 'M') {
        if ($P.Database) {
            $config.DbNameToExtract = $P.Database
        } else {
            do { $_rh = Read-HostSafe "   Database name"; $config.DbNameToExtract = if ($_rh) { $_rh.Trim() } else { '' } } while (-not $config.DbNameToExtract)
        }
    }

    # 6. ObjectTypes - forced to All when D or M mode
    if ($dbChoice -in @('D', 'M')) {
        Write-Host "6. Object types - FORCED to All (required for 3-phase deployment)" -ForegroundColor DarkYellow
        $config.ExtractSchemas  = $true; $config.ExtractTypes    = $true
        $config.ExtractTables   = $true; $config.ExtractViews    = $true
        $config.ExtractSPs      = $true; $config.ExtractScalarFn = $true
        $config.ExtractTableFn  = $true; $config.ExtractTriggers = $true
    } else {
        if ($P.ObjectTypes) {
            $objChoice = $P.ObjectTypes.Trim().ToUpper()
        } else {
            Write-Host ""
            Write-Host "   Object Types:" -ForegroundColor Gray
            Write-Host "     A = All (schemas, types, tables, views, SPs, functions, triggers)" -ForegroundColor Gray
            Write-Host "     R = Relational only (schemas, types, tables, views)" -ForegroundColor Gray
            Write-Host "     P = Programmable only (SPs, scalar fn, table fn, triggers)" -ForegroundColor Gray
            Write-Host "     S = Specify (pick from numbered list)" -ForegroundColor Gray
            $objChoice = Read-HostSafe "6. Object types - A / [R] / P / S (default: R)"
            $objChoice = if ($objChoice -and $objChoice.Trim()) { $objChoice.Trim().ToUpper() } else { 'R' }
        }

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
                    $_rh = Read-HostSafe "   Selection"
                    $picks = (if ($_rh) { $_rh.Trim() } else { '' }) -split ',' | ForEach-Object { $_.Trim() }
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
    }

    # Determine if any programmable types are selected
    $hasProgrammable = $config.ExtractViews -or $config.ExtractSPs -or $config.ExtractScalarFn -or $config.ExtractTableFn -or $config.ExtractTriggers

    # 7. ObjectBody (M mode: auto-F; skip when only relational)
    if ($hasProgrammable -and $dbChoice -ne 'M') {
        if ($P.ObjectBody) {
            $bodyChoice = $P.ObjectBody.Trim().ToUpper()
        } else {
            Write-Host ""
            Write-Host "   Object Body:" -ForegroundColor Gray
            Write-Host "     F = Full (actual object definitions)" -ForegroundColor Gray
            Write-Host "     E = Empty (stub with parameter signatures)" -ForegroundColor Gray
            $bodyChoice = Read-HostSafe "7. Object body - F / [E] (default: E)"
            $bodyChoice = if ($bodyChoice -and $bodyChoice.Trim()) { $bodyChoice.Trim().ToUpper() } else { 'E' }
        }
        $config.ObjectBody = $bodyChoice
    } else {
        $config.ObjectBody = if ($dbChoice -eq 'M') { 'F' } else { 'N/A' }
        if ($dbChoice -ne 'M') {
            Write-Host "7. Object body - SKIPPED (no programmable types selected)" -ForegroundColor DarkGray
        }
    }

    # 8. ExtractedLocalPath (required)
    if ($P.OutputPath) {
        $config.ExtractedLocalPath = $P.OutputPath
    } else {
        do {
            $val = Read-HostSafe "8. Output folder path"
            $val = if ($val) { $val.Trim() } else { '' }
        } while (-not $val)
        $config.ExtractedLocalPath = $val
    }

    # 9. Export deployment manifest (D mode: prompt; M mode: auto-yes; S mode: no)
    if ($dbChoice -in @('D', 'M')) {
        if ($dbChoice -eq 'M') {
            $config.ExportManifest = $true
        } else {
            if ($P.ExportManifest) {
                $config.ExportManifest = ($P.ExportManifest.Trim().ToUpper() -eq 'Y')
            } else {
                $manifestChoice = Read-HostSafe "9. Export deployment manifest? [Y] / N (default: Y)"
                $manifestChoice = if ($manifestChoice -and $manifestChoice.Trim()) { $manifestChoice.Trim().ToUpper() } else { 'Y' }
                $config.ExportManifest = ($manifestChoice -eq 'Y')
            }
        }
    } else {
        $config.ExportManifest = $false
    }

    # 10. Linked server (M mode only)
    $config.LinkedServer    = $false
    $config.DependencyCheck = $false
    if ($config.DBExtractionMethod -eq 'M') {
        if ($P.LinkedServer) {
            $config.LinkedServer = ($P.LinkedServer.Trim().ToUpper() -eq 'Y')
        } else {
            $lsChoice = Read-HostSafe "10. Include linked server loopback in mock output? Y / [N]"
            if (-not $lsChoice) { $lsChoice = 'N' }
            $config.LinkedServer = ($lsChoice.Substring(0,1).ToUpper() -eq 'Y')
        }

        if ($config.LinkedServer) {
            if ($P.DependencyCheck) {
                $config.DependencyCheck = ($P.DependencyCheck.Trim().ToUpper() -eq 'Y')
            } else {
                $dcChoice = Read-HostSafe "    Run dependency check extraction? Y / [N]"
                if (-not $dcChoice) { $dcChoice = 'N' }
                $config.DependencyCheck = ($dcChoice.Substring(0,1).ToUpper() -eq 'Y')
            }
            # DependencyCheck is accepted but takes NO action — reserved for future development
            Write-Host "    Dependency Check: $(if ($config.DependencyCheck) { 'Yes (noted - feature pending)' } else { 'No' })" -ForegroundColor Gray
        }

        # RefineStubs — scan SP bodies to enrich blind stub table columns
        $config.RefineStubs = $false
        if ($P.RefineStubs) {
            $config.RefineStubs = ($P.RefineStubs.Trim().Substring(0,1).ToUpper() -eq 'Y')
        } else {
            $rsChoice = Read-HostSafe "    Refine blind stub columns from SP body analysis? Y / [N]"
            if (-not $rsChoice) { $rsChoice = 'N' }
            $config.RefineStubs = ($rsChoice.Substring(0,1).ToUpper() -eq 'Y')
        }
    }

    return $config
}

#endregion

#region ============ Level-Based Parallel Orchestration ============

function Start-LevelParallelExtraction {
    param(
        [array]$DbLevels,
        [string]$ConnectionString,
        [string]$BasePath,
        [hashtable]$Config,
        [string]$LogPath,
        [int]$MaxParallelJobs = 4
    )

    $configJson = $Config | ConvertTo-Json -Depth 10
    $moduleBasePath = Join-Path (Split-Path $PSScriptRoot -Parent) "Modules"

    $processDbScript = {
        param($ModuleBase, $DbName, $ConnString, $BasePath, $ConfigJson)

        Import-Module (Join-Path $ModuleBase "SqlExtractPhased.psd1") -Force
        Import-Module (Join-Path $ModuleBase "SqlExtractCore.psd1")   -Force

        $cfg = $ConfigJson | ConvertFrom-Json
        $cfgHash = @{}
        $cfg.PSObject.Properties | ForEach-Object { $cfgHash[$_.Name] = $_.Value }

        Invoke-PhasedDatabaseExtraction -DbName $DbName -ConnectionString $ConnString `
            -BasePath $BasePath -Config $cfgHash
    }

    # Level-by-level execution
    $allResults = @()
    $totalDbCount = 0
    foreach ($level in $DbLevels) { $totalDbCount += @($level).Count }
    $completed = 0

    for ($lvl = 0; $lvl -lt $DbLevels.Count; $lvl++) {
        $levelDbs = $DbLevels[$lvl]
        Write-Host ""
        Write-Host "  === Level $lvl : $($levelDbs -join ', ') ===" -ForegroundColor Cyan
        Write-DependencyLogEntry -LogPath $LogPath -Message "Starting Level $lvl extraction: $($levelDbs -join ', ')"

        $jobs = @()

        foreach ($dbName in $levelDbs) {
            # Throttle within level
            while ((Get-Job -State Running).Count -ge $MaxParallelJobs) {
                Start-Sleep -Milliseconds 500

                $finishedJobs = Get-Job -State Completed
                foreach ($job in $finishedJobs) {
                    $result = Receive-Job -Job $job
                    Remove-Job -Job $job
                    $completed++
                    $allResults += $result

                    if ($result.Success) {
                        Write-Host "  [$completed/$totalDbCount] $($result.Database) - $($result.ObjectCount) objects in $($result.Duration)s" -ForegroundColor Green
                    } else {
                        Write-Host "  [$completed/$totalDbCount] $($result.Database) - ERROR: $($result.Message)" -ForegroundColor Red
                    }
                }
            }

            $job = Start-Job -ScriptBlock $processDbScript -ArgumentList $moduleBasePath, $dbName, $ConnectionString, $BasePath, $configJson
            $jobs += $job
            Write-Host "  Started: $dbName" -ForegroundColor Cyan
        }

        # Wait for all jobs in this level to complete before moving to next level
        Write-Host "  Waiting for Level $lvl to complete..." -ForegroundColor Yellow
        while ((Get-Job -State Running).Count -gt 0) {
            Start-Sleep -Seconds 1
            $finishedJobs = Get-Job -State Completed
            foreach ($job in $finishedJobs) {
                $result = Receive-Job -Job $job
                Remove-Job -Job $job
                $completed++
                $allResults += $result

                if ($result.Success) {
                    Write-Host "  [$completed/$totalDbCount] $($result.Database) - $($result.ObjectCount) objects in $($result.Duration)s" -ForegroundColor Green
                } else {
                    Write-Host "  [$completed/$totalDbCount] $($result.Database) - ERROR: $($result.Message)" -ForegroundColor Red
                }
            }
        }

        # Cleanup any remaining jobs from this level
        Get-Job | Remove-Job -Force
        Write-DependencyLogEntry -LogPath $LogPath -Message "Level $lvl complete."
    }

    return $allResults
}

#endregion

#region ============ Dependency Analysis Mode ============

function Resolve-AnalysisDatabaseList {
    param(
        [string]$ConnectionString,
        [array]$Selected
    )
    if ($Selected -and $Selected.Count -gt 0) {
        return $Selected
    }
    $rows = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database 'master' -Query (Get-DatabaseListQuery))
    return @($rows | ForEach-Object { $_.name })
}

function Invoke-DependencyAnalysisMode {
    param($Config)

    $connStr   = New-ConnectionString -Config $Config
    $databases = @(Resolve-AnalysisDatabaseList -ConnectionString $connStr -Selected $Config.AnalysisDatabases)

    if ($databases.Count -eq 0) {
        Write-Host "  No databases found to analyze." -ForegroundColor Yellow
        return
    }

    Write-SectionHeader "Dependency Analysis"
    Write-Host "  Analyzing $($databases.Count) database(s): $($databases -join ', ')" -ForegroundColor Cyan

    foreach ($db in $databases) {
        Write-Host ""
        Write-Host "  Analyzing [$db]..." -ForegroundColor Cyan
        $reportPath = Export-DependencyAnalysisReport `
            -ConnectionString $connStr `
            -Database         $db `
            -AllDatabases     $databases `
            -OutputPath       $Config.ExtractedLocalPath
        Write-Host "  Report: $reportPath" -ForegroundColor Green
    }

    Write-Host ""
    Write-Host "  Dependency analysis complete. Reports in: $($Config.ExtractedLocalPath)" -ForegroundColor Green
}

function Invoke-MockSingleDbExtraction {
    param($Config)

    $connStr  = New-ConnectionString -Config $Config
    $dbName   = $Config.DbNameToExtract
    $basePath = $Config.ExtractedLocalPath
    $logPath  = Initialize-DependencyLog -OutputPath $basePath

    # 1. Extract primary database (E-style stubs, phased)
    Write-SectionHeader "Extracting: $dbName (Full)"
    $result = Invoke-PhasedDatabaseExtraction -DbName $dbName `
        -ConnectionString $connStr -BasePath $basePath -Config $Config
    if (-not $result.Success) {
        Write-Host "  ERROR: $($result.Message)" -ForegroundColor Red
        return
    }
    Write-Host "  $($result.ObjectCount) objects in $($result.Duration)s" -ForegroundColor Green

    # Early allScripts init (needed by availability check below)
    $allScripts  = if ($result.Scripts)      { @($result.Scripts) }      else { @() }
    $dbObjCounts = if ($result.ObjectCounts) { @{ $dbName = $result.ObjectCounts } } else { @{} }

    # 2. Scan cross-DB dependencies of the primary DB only
    Write-SectionHeader "Analyzing Cross-Database Dependencies"
    $crossDbDeps = Get-AllCrossDbDependencies -ConnectionString $connStr `
        -Databases @($dbName) -LogPath $logPath
    $outgoingDeps = @($crossDbDeps | Where-Object { $_.source_database -eq $dbName })
    $crossDbNames = @($outgoingDeps |
        Select-Object -ExpandProperty target_database |
        ForEach-Object { if ($_) { $_.ToUpper() } } |
        Select-Object -Unique |
        Where-Object { $_ -and $_ -ne $dbName.ToUpper() })
    Write-Host "  Found $($outgoingDeps.Count) cross-DB refs to $($crossDbNames.Count) database(s)" -ForegroundColor Yellow

    # 2a. Cross-DB availability check (CHG034)
    $blindStubMap = @{}
    if ($crossDbNames.Count -gt 0) {
        Write-SectionHeader "Cross-DB Availability Check"
        $availResult  = Invoke-CrossDbAvailabilityCheck `
            -ConnectionString $connStr -CrossDbNames $crossDbNames `
            -CrossDbDeps $outgoingDeps -AllScripts $allScripts `
            -BasePath $basePath -LogPath $logPath -Mode 'M'
        $blindStubMap = $availResult.BlindStubMap
        if ($availResult.Accessible.Count -gt 0) {
            Write-Host "  Accessible : $($availResult.Accessible -join ', ')" -ForegroundColor Green
        }
        if ($availResult.Blind.Count -gt 0 -or $availResult.Skipped.Count -gt 0) {
            $blindList = @($availResult.Blind) + @($availResult.Skipped) | Sort-Object
            Write-Host "  Blind/Skip : $($blindList -join ', ')" -ForegroundColor Yellow
        }
    }

    # 3. Dependency analysis report
    Write-SectionHeader "Generating Dependency Analysis Report"
    $analysisDbs = @($dbName)
    $reportPath = Export-DependencyAnalysisReport -ConnectionString $connStr `
        -Database $dbName -AllDatabases $analysisDbs -OutputPath $basePath
    Write-Host "  Report: $reportPath" -ForegroundColor Green

    # 4. Build manifest structures
    #    Level 0 = cross-DB prerequisites, Level 1 = primary DB
    $dbLevels = if ($crossDbNames.Count -gt 0) {
        @(@($crossDbNames), @($dbName))
    } else {
        @(@($dbName))
    }

    $dbDependsOn    = @{ $dbName = $crossDbNames }
    $dbDependedOnBy = @{}
    foreach ($cdb in $crossDbNames) { $dbDependedOnBy[$cdb] = @($dbName) }

    Write-SectionHeader "Exporting Deployment Manifest"
    $manifestPath = Export-DeploymentManifest -OutputPath $basePath `
        -Instance $Config.OriginInstance -DbLevels $dbLevels `
        -CrossDbDeps $outgoingDeps -DbDependsOn $dbDependsOn `
        -DbDependedOnBy $dbDependedOnBy -AllScripts $allScripts `
        -Warnings @() -CircularDeps @() -DbObjectCounts $dbObjCounts
    Write-Host "  Manifest: $manifestPath" -ForegroundColor Green

    $orderPath = Export-DeploymentOrder -OutputPath $basePath `
        -Instance $Config.OriginInstance -DbLevels $dbLevels `
        -CrossDbDeps $outgoingDeps -DbDependsOn $dbDependsOn -Warnings @()
    Write-Host "  Order: $orderPath" -ForegroundColor Green

    # 4a. Lost objects pre-deployment risk report (CHG034)
    if ($blindStubMap.Count -gt 0) {
        Write-SectionHeader "Generating Lost Objects Risk Report"
        $lostPath = Export-LostObjectsReport `
            -BlindStubMap    $blindStubMap `
            -AllScripts      $allScripts `
            -BasePath        $basePath `
            -PrimaryDatabase $dbName `
            -OutputPath      $basePath `
            -Instance        $Config.OriginInstance
        Write-Host "  Risk report: $lostPath" -ForegroundColor Yellow
    }

    # 5. Generate mock runnable script
    Write-SectionHeader "Generating Mock Environment Script"
    $mockPath = Export-MockEnvironmentScript `
        -ConnectionString     $connStr `
        -PrimaryDatabase      $dbName `
        -CrossDbDeps          $outgoingDeps `
        -AllScripts           $allScripts `
        -BasePath             $basePath `
        -OutputPath           $basePath `
        -Instance             $Config.OriginInstance `
        -IncludeLinkedServers $Config.LinkedServer `
        -LinkedServerPassword $Config.Password `
        -BlindStubMap         $blindStubMap `
        -RefineStubs          $Config.RefineStubs `
        -GenerateRepairScript $Config.RefineStubs
    Write-Host "  Mock script: $mockPath" -ForegroundColor Green

    Write-DependencyLogEntry -LogPath $logPath -Message "Mock single-DB extraction complete for $dbName."
    Write-Host ""
    Write-Host "  Done. All outputs in: $basePath" -ForegroundColor Green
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
    Mode                = $Mode
    AnalysisDatabases   = $AnalysisDatabases
    ExtractionMethod    = $ExtractionMethod
    Database            = $Database
    ExcludeDatabases    = $ExcludeDatabases
    ObjectTypes         = $ObjectTypes
    ObjectTypeSelection = $ObjectTypeSelection
    ObjectBody          = $ObjectBody
    OutputPath          = $OutputPath
    ExportManifest      = $ExportManifest
    LinkedServer        = $LinkedServer
    DependencyCheck     = $DependencyCheck
    RefineStubs         = $RefineStubs
}

# Build connection string
$connectionString = New-ConnectionString -Config $config

# Config summary
Write-SectionHeader "Configuration Summary"
Write-Host "  Instance:       $($config.OriginInstance)" -ForegroundColor White
Write-Host "  Authentication: $(if ($config.AuthMethod -eq 'S') { "SQL ($($config.Username))" } else { 'Windows' })" -ForegroundColor White
Write-Host "  Trust Cert:     $($config.TrustServerCertificate)" -ForegroundColor White
Write-Host "  Mode:           $(if ($config.Mode -eq 'D') { 'Dependency Analysis' } else { 'Extraction' })" -ForegroundColor White
Write-Host "  Output Path:    $($config.ExtractedLocalPath)" -ForegroundColor White
if ($config.Mode -eq 'D') {
    $analysisDbs = if ($config.AnalysisDatabases -and $config.AnalysisDatabases.Count -gt 0) { $config.AnalysisDatabases -join ', ' } else { '(all databases)' }
    Write-Host "  Databases:      $analysisDbs" -ForegroundColor White
} else {
    Write-Host "  DB Mode:        $(if ($config.DBExtractionMethod -eq 'S') { "Single ($($config.DbNameToExtract))" } elseif ($config.DBExtractionMethod -eq 'M') { "Mock single-DB ($($config.DbNameToExtract))" } else { 'Dependency-aware (all DBs, 3-phase)' })" -ForegroundColor White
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
    if ($config.DBExtractionMethod -in @('D', 'M')) {
        Write-Host "  Manifest:       $(if ($config.ExportManifest) { 'Yes' } else { 'No' })" -ForegroundColor White
        if ($config.DBExtractionMethod -eq 'D' -and $config.ExcludeDatabases -and $config.ExcludeDatabases.Count -gt 0) {
            Write-Host "  Excluded DBs:   $($config.ExcludeDatabases -join ', ')" -ForegroundColor White
        }
    }
    if ($config.DBExtractionMethod -eq 'M') {
        Write-Host "  Linked Server:  $(if ($config.LinkedServer) { 'Yes' } else { 'No' })" -ForegroundColor White
        Write-Host "  Refine Stubs:   $(if ($config.RefineStubs) { 'Yes' } else { 'No' })" -ForegroundColor White
    }
}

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

# ===== DEPENDENCY ANALYSIS MODE =====
if ($config.Mode -eq 'D') {
    Invoke-DependencyAnalysisMode -Config $config
    return
}

# ===== MOCK SINGLE-DB MODE =====
if ($config.DBExtractionMethod -eq 'M') {
    Invoke-MockSingleDbExtraction -Config $config
    $totalDuration = [math]::Round(((Get-Date) - $totalStartTime).TotalMinutes, 2)
    Write-Host "  Total time: $totalDuration minutes" -ForegroundColor Cyan
    return
}

# ===== SINGLE DATABASE MODE (fallback) =====
if ($config.DBExtractionMethod -eq 'S') {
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

# ===== DEPENDENCY-AWARE MODE =====
} else {
    # Initialize dependency log
    $logPath = Initialize-DependencyLog -OutputPath $config.ExtractedLocalPath

    # Discover databases
    Write-SectionHeader "Discovering Databases"
    $databases = Invoke-FastQuery -ConnectionString $connectionString -Database 'master' -Query (Get-DatabaseListQuery)

    # Apply exclusions
    if ($config.ExcludeDatabases -and $config.ExcludeDatabases.Count -gt 0) {
        $databases = $databases | Where-Object { $config.ExcludeDatabases -notcontains $_.name }
    }

    $dbNames = @($databases | ForEach-Object { $_.name })
    Write-Host "  Found $($dbNames.Count) databases" -ForegroundColor Green
    Write-DependencyLogEntry -LogPath $logPath -Message "Discovered $($dbNames.Count) databases: $($dbNames -join ', ')"

    # Analyze cross-database dependencies
    Write-SectionHeader "Analyzing Cross-Database Dependencies"
    $crossDbDeps = Get-AllCrossDbDependencies -ConnectionString $connectionString -Databases $dbNames -LogPath $logPath

    if ($crossDbDeps -and $crossDbDeps.Count -gt 0) {
        Write-Host "  Found $($crossDbDeps.Count) cross-database references" -ForegroundColor Yellow
    } else {
        Write-Host "  No cross-database dependencies found" -ForegroundColor Green
        $crossDbDeps = @()
    }

    # Build dependency graph
    $graph = New-DatabaseDependencyGraph -CrossDbDeps $crossDbDeps -AllDatabases $dbNames

    if ($graph.warnings -and $graph.warnings.Count -gt 0) {
        foreach ($w in $graph.warnings) {
            Write-Host "  WARNING: $w" -ForegroundColor Yellow
            Write-DependencyLogEntry -LogPath $logPath -Message "WARNING: $w"
        }
    }

    # Compute database deployment order (levels)
    Write-SectionHeader "Computing Database Deployment Order"
    $dbLevels = Resolve-DatabaseOrder -CrossDbDeps $crossDbDeps -AllDatabases $dbNames

    # Build depends-on / depended-on-by maps for manifest
    $dbDependsOn = @{}
    $dbDependedOnBy = @{}
    foreach ($dep in $crossDbDeps) {
        $src = $dep.source_database
        $tgt = $dep.target_database
        if ($src -ne $tgt -and ($dbNames -contains $tgt)) {
            if (-not $dbDependsOn.ContainsKey($src)) { $dbDependsOn[$src] = @() }
            if ($dbDependsOn[$src] -notcontains $tgt) { $dbDependsOn[$src] += $tgt }
            if (-not $dbDependedOnBy.ContainsKey($tgt)) { $dbDependedOnBy[$tgt] = @() }
            if ($dbDependedOnBy[$tgt] -notcontains $src) { $dbDependedOnBy[$tgt] += $src }
        }
    }

    for ($i = 0; $i -lt $dbLevels.Count; $i++) {
        $levelDbs = $dbLevels[$i] -join ', '
        Write-Host "  Level $i : $levelDbs" -ForegroundColor Green
        Write-DependencyLogEntry -LogPath $logPath -Message "Level $i : $levelDbs"
    }

    # Display dependency report
    Write-DependencyReport -CrossDbDeps $crossDbDeps -DbLevels $dbLevels

    # Level-by-level parallel extraction
    Write-SectionHeader "Phased Extraction (4 parallel jobs per level)"
    $allResults = Start-LevelParallelExtraction -DbLevels $dbLevels -ConnectionString $connectionString -BasePath $config.ExtractedLocalPath -Config $config -LogPath $logPath -MaxParallelJobs 4

    # Collect all scripts and object counts from results
    $allScripts = @()
    $dbObjectCounts = @{}
    foreach ($r in ($allResults | Where-Object { $_.Success })) {
        if ($r.Scripts) { $allScripts += $r.Scripts }
        if ($r.ObjectCounts) { $dbObjectCounts[$r.Database] = $r.ObjectCounts }
    }

    # Export manifest and deployment order
    if ($config.ExportManifest) {
        Write-SectionHeader "Exporting Deployment Manifest"

        # Detect circular dependencies
        $circularDeps = @()
        foreach ($db1 in $dbNames) {
            if ($dbDependsOn.ContainsKey($db1)) {
                foreach ($db2 in $dbDependsOn[$db1]) {
                    if ($dbDependsOn.ContainsKey($db2) -and ($dbDependsOn[$db2] -contains $db1)) {
                        $pair = @($db1, $db2) | Sort-Object
                        $pairStr = "$($pair[0]) <-> $($pair[1])"
                        if ($circularDeps -notcontains $pairStr) {
                            $circularDeps += $pairStr
                        }
                    }
                }
            }
        }

        $manifestPath = Export-DeploymentManifest `
            -OutputPath $config.ExtractedLocalPath `
            -Instance $config.OriginInstance `
            -DbLevels $dbLevels `
            -CrossDbDeps $crossDbDeps `
            -DbDependsOn $dbDependsOn `
            -DbDependedOnBy $dbDependedOnBy `
            -AllScripts $allScripts `
            -Warnings $graph.warnings `
            -CircularDeps $circularDeps `
            -DbObjectCounts $dbObjectCounts

        Write-Host "  Manifest: $manifestPath" -ForegroundColor Green

        $orderPath = Export-DeploymentOrder `
            -OutputPath $config.ExtractedLocalPath `
            -Instance $config.OriginInstance `
            -DbLevels $dbLevels `
            -CrossDbDeps $crossDbDeps `
            -DbDependsOn $dbDependsOn `
            -Warnings $graph.warnings

        Write-Host "  Order:    $orderPath" -ForegroundColor Green

        Write-DependencyLogEntry -LogPath $logPath -Message "Manifest exported to: $manifestPath"
        Write-DependencyLogEntry -LogPath $logPath -Message "Deployment order exported to: $orderPath"
    }

    # Log completion
    Write-DependencyLogEntry -LogPath $logPath -Message "Extraction complete."

    # Show phase summaries
    foreach ($r in ($allResults | Where-Object { $_.Success })) {
        if ($r.Stats -and $r.Stats.Phase1) {
            foreach ($phase in @('Phase1', 'Phase2', 'Phase3')) {
                $pStats = $r.Stats[$phase]
                if ($pStats -and $pStats.Count -gt 0) {
                    $total = ($pStats.Values | Measure-Object -Sum).Sum
                    Write-Host "  $($r.Database) $phase : $total objects" -ForegroundColor Gray
                }
            }
        }
    }
}

# Final summary
Write-FinalSummary -Results $allResults -StartTime $totalStartTime -OutputPath $config.ExtractedLocalPath

#endregion
