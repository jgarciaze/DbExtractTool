#Requires -Version 5.1
# ============================================================
# Deploy-SqlExtract.ps1
# Deployment orchestrator for SQL Server database object
# extraction output. Reads phased (D-mode) or flat (S/A-mode)
# extraction output and applies it to a target SQL Server.
# ============================================================

param(
    [string]$Instance    = '',
    [string]$AuthMethod  = '',   # W or S
    [string]$Username    = '',
    [string]$Password    = '',
    [string]$TrustCert   = '',   # Y or N
    [string]$SourcePath  = '',
    [string]$DeployScope = '',   # A, S, or L
    [string]$Database    = '',
    [string]$Databases   = '',   # comma-separated list
    [string]$UseManifest  = '',   # Y or N
    [string]$DropIfExists = '',   # Y or N — drop database before deploy if it already exists
    [switch]$DryRun,
    [switch]$Help
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Continue'

# Import shared module for connection helpers
Import-Module (Join-Path (Split-Path $PSScriptRoot -Parent) "Modules\SqlExtractCore.psd1") -Force

# NonInteractive-safe wrapper for Read-Host (throws in -NonInteractive mode)
function Read-HostSafe {
    param([string]$Prompt = '', [switch]$AsSecureString)
    try {
        if ($AsSecureString) { return Microsoft.PowerShell.Utility\Read-Host $Prompt -AsSecureString }
        return Microsoft.PowerShell.Utility\Read-Host $Prompt
    } catch {
        if ($AsSecureString) { return [System.Security.SecureString]::new() }
        return ''
    }
}

#region ============ Help ============

function Write-HelpContent {
    $sep = '=' * 65
    Write-Host $sep -ForegroundColor Cyan
    Write-Host "  Deploy-SqlExtract.ps1  --  HELP" -ForegroundColor Cyan
    Write-Host "  Deploy extracted SQL Server database objects to a target instance" -ForegroundColor Cyan
    Write-Host $sep -ForegroundColor Cyan
    Write-Host ""
    Write-Host "USAGE" -ForegroundColor Cyan
    Write-Host "  .\Deploy-SqlExtract.ps1 [parameters]" -ForegroundColor Gray
    Write-Host "  .\Deploy-SqlExtract.ps1   # no params = fully interactive" -ForegroundColor Gray
    Write-Host ""
    Write-Host "CONNECTION" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Instance" -ForegroundColor Yellow -NoNewline
    Write-Host "  server[\instance]          REQUIRED"
    Write-Host "      Target SQL Server instance to deploy to."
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
    Write-Host "SOURCE" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-SourcePath" -ForegroundColor Yellow -NoNewline
    Write-Host "  path                       REQUIRED"
    Write-Host "      Path to the folder produced by DBobjectExtract.ps1."
    Write-Host "      Must exist before running."
    Write-Host ""
    Write-Host "DEPLOYMENT SCOPE" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-DeployScope" -ForegroundColor Yellow -NoNewline
    Write-Host "  A/S/L                      default: A"
    Write-Host "      A = All     deploy every database folder found in -SourcePath"
    Write-Host "      S = Single  deploy one database only (requires -Database)"
    Write-Host "      L = List    deploy a named subset (requires -Databases)"
    Write-Host "      When to use: A for full deployments; S for targeted updates;"
    Write-Host "                   L for deploying a specific subset of a multi-DB extraction."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Database" -ForegroundColor Yellow -NoNewline
    Write-Host "  name                       required when -DeployScope S"
    Write-Host "  " -NoNewline; Write-Host "-Databases" -ForegroundColor Yellow -NoNewline
    Write-Host "  DB1,DB2,...                required when -DeployScope L"
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-UseManifest" -ForegroundColor Yellow -NoNewline
    Write-Host "  Y/N                        default: Y"
    Write-Host "      Y = manifest-driven -- reads _deployment_manifest.json to honour"
    Write-Host "          the correct cross-DB dependency order. Required for D-mode output."
    Write-Host "      N = flat folder scan -- no ordering guarantee (S/A-mode only)."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-DropIfExists" -ForegroundColor Yellow -NoNewline
    Write-Host "  Y/N                        default: N"
    Write-Host "      Y = Drop and recreate each database if it already exists on the target."
    Write-Host "          Uses ALTER DATABASE SET SINGLE_USER to force-disconnect active connections."
    Write-Host "          WARNING: All existing data in the database will be lost."
    Write-Host "      N = Skip databases that already exist (default safe behavior)."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-DryRun" -ForegroundColor Yellow -NoNewline
    Write-Host "  (switch, no value needed)"
    Write-Host "      Simulate every deployment action without executing any SQL."
    Write-Host "      All steps are logged exactly as they would run, nothing is modified."
    Write-Host "      When to use: Always run -DryRun first before deploying to a new environment."
    Write-Host ""
    Write-Host "  " -NoNewline; Write-Host "-Help" -ForegroundColor Yellow
    Write-Host "      Display this help message and exit."
    Write-Host ""
    Write-Host "EXAMPLES" -ForegroundColor Cyan
    Write-Host ""
    Write-Host "  # Show this help" -ForegroundColor DarkGray
    Write-Host "  .\Deploy-SqlExtract.ps1 -Help" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Dry run -- verify the plan before committing" -ForegroundColor DarkGray
    Write-Host "  .\Deploy-SqlExtract.ps1 -Instance ""SQLDEV01"" ``" -ForegroundColor Gray
    Write-Host "      -SourcePath ""C:\Extract\AllDbs"" -DryRun" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Full phased deployment (all databases, manifest-driven)" -ForegroundColor DarkGray
    Write-Host "  .\Deploy-SqlExtract.ps1 -Instance ""SQLDEV01"" ``" -ForegroundColor Gray
    Write-Host "      -SourcePath ""C:\Extract\AllDbs"" -DeployScope A -UseManifest Y" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Deploy single database (SQL auth)" -ForegroundColor DarkGray
    Write-Host "  .\Deploy-SqlExtract.ps1 -Instance ""SQLDEV01"" ``" -ForegroundColor Gray
    Write-Host "      -AuthMethod S -Username ""sa"" -Password ""MyP@ss"" ``" -ForegroundColor Gray
    Write-Host "      -SourcePath ""C:\Extract\AllDbs"" -DeployScope S -Database ""AppDB""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Deploy a specific set of databases" -ForegroundColor DarkGray
    Write-Host "  .\Deploy-SqlExtract.ps1 -Instance ""SQLDEV01"" ``" -ForegroundColor Gray
    Write-Host "      -SourcePath ""C:\Extract\AllDbs"" ``" -ForegroundColor Gray
    Write-Host "      -DeployScope L -Databases ""AppDB,ReportDB,SharedDB""" -ForegroundColor Gray
    Write-Host ""
    Write-Host "  # Interactive -- all prompts appear" -ForegroundColor DarkGray
    Write-Host "  .\Deploy-SqlExtract.ps1" -ForegroundColor Gray
    Write-Host ""
    Write-Host $sep -ForegroundColor Cyan
}

#endregion

#region ============ Interactive Parameters ============

function Get-DeployParameters {
    param([hashtable]$P = @{})
    Write-Host ""
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host "  SQL Server Deployment Script" -ForegroundColor Cyan
    Write-Host "  Deploy extracted database objects to a target instance" -ForegroundColor Cyan
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host ""

    # 1. Target SQL Server Instance
    if ($P.Instance) {
        $instance = $P.Instance
    } else {
        $instance = Read-HostSafe "Target SQL Server Instance (e.g. server\instance)"
        if (-not $instance) {
            Write-Host "ERROR: Instance is required." -ForegroundColor Red
            return $null
        }
    }

    # 2. Authentication
    if ($P.AuthMethod) {
        $authMethod = $P.AuthMethod.Trim().Substring(0,1).ToUpper()
    } else {
        $authChoice = Read-HostSafe "Authentication - [W]indows / S(QL)"
        if (-not $authChoice) { $authChoice = 'W' }
        $authMethod = $authChoice.Substring(0,1).ToUpper()
    }

    $username = ''
    $password = ''
    if ($authMethod -eq 'S') {
        if ($P.Username) {
            $username = $P.Username
        } else {
            $username = Read-HostSafe "SQL Username"
        }
        if ($P.Password) {
            $password = $P.Password
        } else {
            $secPass = Read-HostSafe "SQL Password" -AsSecureString
            $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass)
            try   { $password = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
        }
    }

    # 3. Trust Server Certificate
    if ($P.TrustCert) {
        $trustServerCertificate = ($P.TrustCert.Trim().Substring(0,1).ToUpper() -eq 'Y')
    } else {
        $trustCert = Read-HostSafe "Trust Server Certificate? [Y] / N"
        if (-not $trustCert) { $trustCert = 'Y' }
        $trustServerCertificate = ($trustCert.Substring(0,1).ToUpper() -eq 'Y')
    }

    # 4. Source path
    if ($P.SourcePath) {
        $sourcePath = $P.SourcePath
        if (-not (Test-Path $sourcePath)) {
            Write-Host "ERROR: Source path does not exist: $sourcePath" -ForegroundColor Red
            return $null
        }
    } else {
        $sourcePath = Read-HostSafe "Path to extracted output folder"
        if (-not $sourcePath -or -not (Test-Path $sourcePath)) {
            Write-Host "ERROR: Source path does not exist: $sourcePath" -ForegroundColor Red
            return $null
        }
    }

    # 5. Deploy scope + manifest
    $deployScope    = 'A'
    $databaseFilter = @()
    $useManifest    = $false

    # When scope/database supplied via params, skip interactive loop
    if ($P.DeployScope) {
        $deployScope = $P.DeployScope.Trim().ToUpper()[0]
        if ($deployScope -eq 'S') {
            if (-not $P.Database) {
                Write-Host "  ERROR: -Database is required when -DeployScope S." -ForegroundColor Red
                return $null
            }
            $databaseFilter = @($P.Database.Trim())
        } elseif ($deployScope -eq 'L') {
            if (-not $P.Databases) {
                Write-Host "  ERROR: -Databases is required when -DeployScope L." -ForegroundColor Red
                return $null
            }
            $databaseFilter = @($P.Databases -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
            if ($databaseFilter.Count -eq 0) {
                Write-Host "  ERROR: -Databases contained no valid names." -ForegroundColor Red
                return $null
            }
        }
        # Resolve manifest
        if ($P.UseManifest) {
            $wantsManifest = ($P.UseManifest.Trim().ToUpper()[0] -ne 'N')
        } else {
            $wantsManifest = $true
        }
        if ($wantsManifest) {
            $manifestPath = Join-Path $sourcePath '_deployment_manifest.json'
            $useManifest  = (Test-Path $manifestPath)
        }
    } else {
        # Interactive scope + manifest loop so user can restart on bad input
        $restart = $true
        while ($restart) {
            $restart = $false

            # 5a. Deploy scope
            Write-Host ""
            $scopeInput  = Read-HostSafe "Deploy scope - [A]ll databases / S(ingle database) / L(ist of databases)"
            $deployScope = if (-not $scopeInput) { 'A' } else { $scopeInput.Trim().ToUpper()[0] }

            $databaseFilter = @()
            if ($deployScope -eq 'S') {
                $dbName = (Read-HostSafe "  Database name").Trim()
                if (-not $dbName) {
                    Write-Host "  ERROR: Database name is required." -ForegroundColor Red
                    return $null
                }
                $databaseFilter = @($dbName)
            } elseif ($deployScope -eq 'L') {
                $dbNames = (Read-HostSafe "  Database names (comma-separated)").Trim()
                $databaseFilter = @($dbNames -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne '' })
                if ($databaseFilter.Count -eq 0) {
                    Write-Host "  ERROR: At least one database name is required." -ForegroundColor Red
                    return $null
                }
            }

            # 5b. Validate folders exist for S and L scopes
            if ($databaseFilter.Count -gt 0) {
                $isPhased = Test-Path (Join-Path $sourcePath 'Phase1_Structure')

                $missingFolders = @($databaseFilter | Where-Object {
                    $dbName = $_
                    if ($isPhased) {
                        -not (Get-ChildItem -Path $sourcePath -Directory -Filter 'Phase*' |
                              Where-Object { Test-Path (Join-Path $_.FullName $dbName) } |
                              Select-Object -First 1)
                    } else {
                        -not (Test-Path (Join-Path $sourcePath $dbName))
                    }
                })
                if ($missingFolders.Count -gt 0) {
                    Write-Host ""
                    Write-Host "  WARNING: The following database folder(s) were not found in the source path:" -ForegroundColor Yellow
                    foreach ($m in $missingFolders) {
                        Write-Host "    - $m" -ForegroundColor Yellow
                    }
                    Write-Host "  Source path: $sourcePath" -ForegroundColor Yellow
                    Write-Host ""
                    $actionInput = Read-HostSafe "  E(nd process) / [C]ontinue (select database again)"
                    $action = if (-not $actionInput) { 'C' } else { $actionInput.Trim().ToUpper()[0] }
                    if ($action -eq 'E') {
                        return $null
                    } else {
                        $restart = $true
                        continue
                    }
                }
            }

            # 5c. Use manifest?
            Write-Host ""
            $manifestInput = Read-HostSafe "Use deployment manifest? [Y]es / N(o)"
            $wantsManifest = (-not $manifestInput -or $manifestInput.Trim().ToUpper()[0] -ne 'N')

            $useManifest = $false
            if ($wantsManifest) {
                $manifestPath = Join-Path $sourcePath '_deployment_manifest.json'
                if (Test-Path $manifestPath) {
                    $useManifest = $true
                } else {
                    Write-Host ""
                    Write-Host "  WARNING: _deployment_manifest.json not found in:" -ForegroundColor Yellow
                    Write-Host "  $sourcePath" -ForegroundColor Yellow
                    Write-Host ""
                    $contInput = Read-HostSafe "  C(ontinue without manifest) / R(estart selection)"
                    $contChoice = if (-not $contInput) { 'C' } else { $contInput.Trim().ToUpper()[0] }
                    if ($contChoice -eq 'R') {
                        $restart = $true
                        continue
                    }
                    # else: $useManifest stays $false — proceed with flat mode
                }
            }
        }
    }

    # 6. Dry run
    if ($null -ne $P.DryRun) {
        # Explicitly set via -DryRun switch
        $dryRun = [bool]$P.DryRun
    } elseif ($P.Instance) {
        # CLI mode (Instance was provided) — -DryRun was not passed, default to false
        $dryRun = $false
    } else {
        Write-Host ""
        $dryChoice = Read-HostSafe "Dry run? Y / [N]"
        if (-not $dryChoice) { $dryChoice = 'N' }
        $dryRun = ($dryChoice.Substring(0,1).ToUpper() -eq 'Y')
    }

    # 7. Drop if exists
    if ($P.DropIfExists) {
        $dropIfExists = ($P.DropIfExists.Trim().Substring(0,1).ToUpper() -eq 'Y')
    } elseif ($P.Instance) {
        # CLI mode — not passed, default to false
        $dropIfExists = $false
    } else {
        Write-Host ""
        $dropChoice = Read-HostSafe "Drop and recreate databases if they already exist? Y / [N]"
        if (-not $dropChoice) { $dropChoice = 'N' }
        $dropIfExists = ($dropChoice.Substring(0,1).ToUpper() -eq 'Y')
    }

    return @{
        OriginInstance         = $instance
        AuthMethod             = $authMethod
        Username               = $username
        Password               = $password
        TrustServerCertificate = $trustServerCertificate
        SourcePath             = $sourcePath
        DryRun                 = $dryRun
        DropIfExists           = $dropIfExists
        DeployScope            = $deployScope
        DatabaseFilter         = $databaseFilter
        UseManifest            = $useManifest
    }
}

#endregion

#region ============ Deploy Log ============

function Write-DeployLog {
    param(
        [string]$LogPath,
        [string]$Message,
        [switch]$NoTimestamp
    )

    if (-not $LogPath) { return }
    if ($NoTimestamp) {
        $Message | Add-Content -Path $LogPath -Encoding UTF8
    } else {
        $timestamp = Get-Date -Format 'HH:mm:ss'
        "[$timestamp] $Message" | Add-Content -Path $LogPath -Encoding UTF8
    }
}

function Initialize-DeployLog {
    param(
        [string]$SourcePath,
        [string]$Instance,
        [string]$Mode
    )

    $logPath = Join-Path $SourcePath '_deploy_log.txt'
    $header = @(
        "=== Deployment Log ==="
        "Target: $Instance"
        "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        "Mode: $Mode"
        "=========================================="
        ""
    )
    $header | Set-Content -Path $logPath -Encoding UTF8
    return $logPath
}

#endregion

#region ============ SQL DDL Execution ============

function Invoke-SqlDDL {
    param(
        [string]$ConnectionString,
        [string]$Database,
        [string]$FilePath,
        [string]$Sql
    )

    # Read file content if FilePath is provided, otherwise use Sql parameter
    if ($FilePath) {
        if (-not (Test-Path -LiteralPath $FilePath)) {
            return [PSCustomObject]@{
                Success = $false
                Error   = "File not found: $FilePath"
            }
        }
        $content = [System.IO.File]::ReadAllText($FilePath)
    } else {
        $content = $Sql
    }

    if (-not $content -or $content.Trim().Length -eq 0) {
        return [PSCustomObject]@{
            Success = $false
            Error   = "Empty SQL content"
        }
    }

    # Strip USE [...] lines
    $content = $content -replace '(?mi)^\s*USE\s+\[.*?\]\s*;?\s*$', ''

    # Split on GO statements (standalone on a line, case-insensitive)
    $batches = @([regex]::Split($content, '(?mi)^\s*GO\s*$') |
        Where-Object { $_.Trim().Length -gt 0 })

    if ($batches.Count -eq 0) {
        return [PSCustomObject]@{
            Success = $true
            Error   = $null
        }
    }

    Assert-SafeDatabaseName -Name $Database
    $connStr = $ConnectionString + "Database=$Database;"
    $connection = New-Object System.Data.SqlClient.SqlConnection($connStr)

    try {
        $connection.Open()

        foreach ($batch in $batches) {
            $command = $connection.CreateCommand()
            $command.CommandText = $batch.Trim()
            $command.CommandTimeout = 600
            try {
                $command.ExecuteNonQuery() | Out-Null
            }
            catch {
                $connection.Close()
                return [PSCustomObject]@{
                    Success = $false
                    Error   = $_.Exception.InnerException.Message
                }
            }
            finally {
                $command.Dispose()
            }
        }

        $connection.Close()
        return [PSCustomObject]@{
            Success = $true
            Error   = $null
        }
    }
    catch {
        return [PSCustomObject]@{
            Success = $false
            Error   = $_.Exception.Message
        }
    }
    finally {
        if ($connection.State -ne 'Closed') { $connection.Close() }
        $connection.Dispose()
    }
}

#endregion

#region ============ Database Auto-Creation ============

function Initialize-TargetDatabase {
    param(
        [string]$ConnectionString,
        [string]$DbName,
        [string]$LogPath,
        [bool]$DryRun,
        [bool]$DropIfExists = $false
    )

    if ($DryRun) {
        $dropMsg = if ($DropIfExists) { ' (drop first if exists)' } else { '' }
        Write-Host "  [DRY RUN] Would create database [$DbName] if it does not exist$dropMsg" -ForegroundColor DarkYellow
        Write-DeployLog -LogPath $LogPath -Message "[DRY RUN] Would create database [$DbName] if needed$dropMsg"
        return $true
    }

    try {
        $safeDbName = $DbName -replace "'", "''"
        $exists = Invoke-FastQuery -ConnectionString $ConnectionString -Database 'master' `
            -Query "SELECT 1 AS ok FROM sys.databases WHERE name = N'$safeDbName'"

        if ($exists -and $DropIfExists) {
            Write-Host "  Dropping existing database [$DbName]..." -ForegroundColor Yellow
            Write-DeployLog -LogPath $LogPath -Message "Dropping existing database [$DbName]"
            $dropResult = Invoke-SqlDDL -ConnectionString $ConnectionString -Database 'master' -Sql @"
ALTER DATABASE [$DbName] SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
DROP DATABASE [$DbName];
"@
            if (-not $dropResult.Success) {
                Write-Host "  FAILED to drop database [$DbName]: $($dropResult.Error)" -ForegroundColor Red
                Write-DeployLog -LogPath $LogPath -Message "FAILED to drop [$DbName]: $($dropResult.Error)"
                return $false
            }
            Write-Host "  Dropped database [$DbName]" -ForegroundColor Yellow
            Write-DeployLog -LogPath $LogPath -Message "Dropped database [$DbName]"
            $exists = $false
        }

        if (-not $exists) {
            $result = Invoke-SqlDDL -ConnectionString $ConnectionString -Database 'master' `
                -Sql "CREATE DATABASE [$DbName];"

            if ($result.Success) {
                Write-Host "  Created database [$DbName]" -ForegroundColor Green
                Write-DeployLog -LogPath $LogPath -Message "Created database [$DbName]"
            } else {
                Write-Host "  FAILED to create database [$DbName]: $($result.Error)" -ForegroundColor Red
                Write-DeployLog -LogPath $LogPath -Message "FAILED to create database [$DbName]: $($result.Error)"
                return $false
            }
        }
        return $true
    }
    catch {
        Write-Host "  FAILED to check/create database [$DbName]: $($_.Exception.Message)" -ForegroundColor Red
        Write-DeployLog -LogPath $LogPath -Message "FAILED to check/create database [$DbName]: $($_.Exception.Message)"
        return $false
    }
}

#endregion

#region ============ Manifest Mode Deployment ============

function Invoke-ManifestDeployment {
    param(
        [string]$ConnectionString,
        [string]$SourcePath,
        [string]$ManifestPath,
        [string]$LogPath,
        [bool]$DryRun,
        [bool]$DropIfExists = $false,
        [string[]]$DatabaseFilter = @()
    )

    $manifest = Get-Content -Path $ManifestPath -Raw | ConvertFrom-Json

    $totalScripts = 0
    $succeeded = 0
    $failed = 0
    $dbsCreated = 0
    $createdDbs = @{}
    $errorList = @()

    $deploymentOrder = $manifest.deployment_order

    foreach ($step in $deploymentOrder) {
        $phase = $step.phase
        $stepNum = $step.step
        $desc = $step.description

        Write-SectionHeader -Title "Step $stepNum : $phase" -Color Yellow
        Write-Host "  $desc" -ForegroundColor Gray
        Write-DeployLog -LogPath $LogPath -Message ""
        Write-DeployLog -LogPath $LogPath -Message "=== Step $stepNum : $phase ==="
        Write-DeployLog -LogPath $LogPath -Message "  $desc"

        if (-not $step.databases -or $step.databases.Count -eq 0) {
            Write-Host "  (no scripts in this phase)" -ForegroundColor Gray
            continue
        }

        foreach ($dbEntry in $step.databases) {
            $dbName = $dbEntry.database
            $level = $dbEntry.level

            # Skip databases not in filter (when scope = S or L)
            if ($DatabaseFilter.Count -gt 0 -and $DatabaseFilter -notcontains $dbName) {
                continue
            }

            # Ensure database exists (only once per database)
            if (-not $createdDbs.ContainsKey($dbName)) {
                $createResult = Initialize-TargetDatabase -ConnectionString $ConnectionString `
                    -DbName $dbName -LogPath $LogPath -DryRun $DryRun -DropIfExists $DropIfExists
                $createdDbs[$dbName] = $createResult
                if ($createResult -and -not $DryRun) {
                    # Check if it was actually created (not pre-existing)
                    # We count it either way for tracking
                    $dbsCreated++
                }
            }

            if (-not $dbEntry.scripts -or $dbEntry.scripts.Count -eq 0) { continue }

            foreach ($script in $dbEntry.scripts) {
                $totalScripts++
                $relPath = $script.file
                $fullPath = Join-Path $SourcePath $relPath

                # Normalize path separators
                $fullPath = $fullPath -replace '/', '\'

                if ($DryRun) {
                    Write-Host "  [DRY RUN] Would execute: $relPath" -ForegroundColor DarkYellow
                    Write-DeployLog -LogPath $LogPath -Message "[DRY RUN] Would execute: $relPath"
                    $succeeded++
                    continue
                }

                $result = Invoke-SqlDDL -ConnectionString $ConnectionString `
                    -Database $dbName -FilePath $fullPath

                if ($result.Success) {
                    $succeeded++
                    Write-Host "  $relPath - " -NoNewline
                    Write-Host "OK" -ForegroundColor Green
                    Write-DeployLog -LogPath $LogPath -Message "$relPath - OK"
                } else {
                    $failed++
                    $errorList += [PSCustomObject]@{ Script = $relPath; Error = $result.Error; Time = (Get-Date -Format 'HH:mm:ss') }
                    Write-Host "  $relPath - " -NoNewline
                    Write-Host "FAILED" -ForegroundColor Red
                    Write-Host "           Error: $($result.Error)" -ForegroundColor Red
                    Write-DeployLog -LogPath $LogPath -Message "$relPath - FAILED"
                    Write-DeployLog -LogPath $LogPath -Message "           Error: $($result.Error)"
                }
            }
        }

        Write-Host ""
    }

    return [PSCustomObject]@{
        TotalScripts = $totalScripts
        Succeeded    = $succeeded
        Failed       = $failed
        DbsCreated   = $dbsCreated
        Errors       = $errorList
    }
}

#endregion

#region ============ Flat Mode Deployment ============

function Invoke-FlatOutputDeployment {
    param(
        [string]$ConnectionString,
        [string]$SourcePath,
        [string]$LogPath,
        [bool]$DryRun,
        [bool]$DropIfExists = $false,
        [string[]]$DatabaseFilter = @()
    )

    # Fixed subfolder execution order
    $subfolderOrder = @(
        'Schemas',
        'Types',
        'Tables',
        'PrimaryKeys',
        'UniqueConstraints',
        'DefaultConstraints',
        'CheckConstraints',
        'Indexes',
        'ForeignKeys',
        'Views',
        'Functions',
        'StoredProcedures',
        'Triggers'
    )

    # Discover database folders (exclude Phase* and _* prefixed directories)
    $allDirs = @(Get-ChildItem -Path $SourcePath -Directory |
        Where-Object { $_.Name -notlike 'Phase*' -and $_.Name -notlike '_*' } |
        Sort-Object Name)

    # Apply scope filter (already validated in Get-DeployParameters)
    if ($DatabaseFilter.Count -gt 0) {
        $allDirs = @($allDirs | Where-Object { $DatabaseFilter -contains $_.Name })
    }

    if ($allDirs.Count -eq 0) {
        Write-Host "  No database folders found in source path." -ForegroundColor Yellow
        return [PSCustomObject]@{
            TotalScripts = 0
            Succeeded    = 0
            Failed       = 0
            DbsCreated   = 0
            Errors       = @()
        }
    }

    $totalScripts = 0
    $succeeded = 0
    $failed = 0
    $dbsCreated = 0
    $errorList = @()

    foreach ($dbDir in $allDirs) {
        $dbName = $dbDir.Name

        Write-SectionHeader -Title "Database: $dbName" -Color Yellow
        Write-DeployLog -LogPath $LogPath -Message ""
        Write-DeployLog -LogPath $LogPath -Message "=== Database: $dbName ==="

        # Ensure database exists
        $createResult = Initialize-TargetDatabase -ConnectionString $ConnectionString `
            -DbName $dbName -LogPath $LogPath -DryRun $DryRun -DropIfExists $DropIfExists
        if ($createResult -and -not $DryRun) {
            $dbsCreated++
        }

        foreach ($subfolder in $subfolderOrder) {
            $subPath = Join-Path $dbDir.FullName $subfolder
            if (-not (Test-Path $subPath)) { continue }

            $sqlFiles = @(Get-ChildItem -Path $subPath -Filter '*.sql' | Sort-Object Name)
            if ($sqlFiles.Count -eq 0) { continue }

            Write-Host "  $subfolder ($($sqlFiles.Count) scripts)" -ForegroundColor Cyan
            Write-DeployLog -LogPath $LogPath -Message "--- $subfolder ---"

            foreach ($sqlFile in $sqlFiles) {
                $totalScripts++
                $relPath = "$dbName/$subfolder/$($sqlFile.Name)"

                if ($DryRun) {
                    Write-Host "    [DRY RUN] Would execute: $($sqlFile.Name)" -ForegroundColor DarkYellow
                    Write-DeployLog -LogPath $LogPath -Message "[DRY RUN] Would execute: $relPath"
                    $succeeded++
                    continue
                }

                $result = Invoke-SqlDDL -ConnectionString $ConnectionString `
                    -Database $dbName -FilePath $sqlFile.FullName

                if ($result.Success) {
                    $succeeded++
                    Write-Host "    $($sqlFile.Name) - " -NoNewline
                    Write-Host "OK" -ForegroundColor Green
                    Write-DeployLog -LogPath $LogPath -Message "$relPath - OK"
                } else {
                    $failed++
                    $errorList += [PSCustomObject]@{ Script = $relPath; Error = $result.Error; Time = (Get-Date -Format 'HH:mm:ss') }
                    Write-Host "    $($sqlFile.Name) - " -NoNewline
                    Write-Host "FAILED" -ForegroundColor Red
                    Write-Host "             Error: $($result.Error)" -ForegroundColor Red
                    Write-DeployLog -LogPath $LogPath -Message "$relPath - FAILED"
                    Write-DeployLog -LogPath $LogPath -Message "           Error: $($result.Error)"
                }
            }
        }
    }

    return [PSCustomObject]@{
        TotalScripts = $totalScripts
        Succeeded    = $succeeded
        Failed       = $failed
        DbsCreated   = $dbsCreated
        Errors       = $errorList
    }
}

#endregion

#region ============ Summary Report ============

function Write-DeploySummary {
    param(
        [string]$SourcePath,
        $Result,
        [double]$DurationMinutes,
        [string]$TargetInstance,
        [string]$Mode = ''
    )

    $summaryPath = Join-Path $SourcePath '_deploy_summary.txt'
    $sep1 = '=' * 100   # major separator
    $sep2 = '-' * 100   # minor separator
    $sep3 = '-' * 96    # inner entry separator

    $hasErrors = $Result.Errors -and $Result.Errors.Count -gt 0
    $titleLine = if ($hasErrors) { 'DEPLOYMENT ERROR REPORT - CATEGORIZED' } else { 'DEPLOYMENT SUMMARY - ALL SCRIPTS SUCCEEDED' }
    $dateStr   = Get-Date -Format 'yyyy-MM-dd'
    $modeStr   = if ($Mode) { $Mode } else { 'N/A' }

    $lines = @()

    # ── Header ──────────────────────────────────────────────────────────────
    $lines += $sep1
    $lines += $titleLine
    $lines += "Target: $TargetInstance  |  Date: $dateStr  |  Mode: $modeStr"
    $lines += $sep1
    $lines += ''

    # ── Executive Summary ───────────────────────────────────────────────────
    $lines += 'EXECUTIVE SUMMARY'
    $lines += $sep2
    $lines += "  Total scripts processed  : {0,7}" -f ('{0:N0}' -f $Result.TotalScripts)
    $lines += "  Succeeded                : {0,7}" -f ('{0:N0}' -f $Result.Succeeded)
    $lines += "  Failed                   : {0,7}" -f ('{0:N0}' -f $Result.Failed)
    $lines += "  Duration                 : $DurationMinutes minutes"
    $lines += ''

    if (-not $hasErrors) {
        $lines | Set-Content -Path $summaryPath -Encoding UTF8
        return $summaryPath
    }

    # ── Category definitions (label, regex) ─────────────────────────────────
    $categories = @(
        @{ Id = 'CAT1';  Label = 'Object Already Exists in DB (Duplicate _OLD Scripts)';      Pattern = 'There is already an object named' }
        @{ Id = 'CAT2';  Label = 'Table Not Found on Linked Server (OLE DB)';                 Pattern = 'OLE DB provider.*linked server' }
        @{ Id = 'CAT3';  Label = 'Linked Server Not Registered in sys.servers';               Pattern = 'Could not find server.*in sys\.servers' }
        @{ Id = 'CAT4';  Label = 'Invalid or Ambiguous Column Name (Schema Mismatch)';        Pattern = 'Invalid column name|Ambiguous column name' }
        @{ Id = 'CAT5';  Label = 'Invalid Object Name (Table/View Does Not Exist Locally)';   Pattern = 'Invalid object name' }
        @{ Id = 'CAT6';  Label = 'UDF or Column Not Found';                                   Pattern = 'Cannot find either column.*user-defined function|is not a recognized built-in function' }
        @{ Id = 'CAT7';  Label = 'Statement Could Not Be Prepared';                           Pattern = 'could not be prepared|Statement.*could not' }
        @{ Id = 'CAT8';  Label = 'Table Definition Mismatch (Column Count/Names)';            Pattern = 'Column name or number of supplied values does not match' }
        @{ Id = 'CAT9';  Label = 'Duplicate Clustered Index';                                 Pattern = 'more than one clustered index' }
        @{ Id = 'CAT10'; Label = 'Missing User-Defined Type';                                 Pattern = 'Cannot find data type' }
        @{ Id = 'CAT11'; Label = 'Foreign Key Constraint Conflict';                           Pattern = 'ALTER TABLE.*conflicted with the FOREIGN KEY' }
        @{ Id = 'CAT12'; Label = 'Permission Denied on Object';                               Pattern = 'permission was denied' }
        @{ Id = 'CAT13'; Label = 'SQL Syntax Error (Incorrect Syntax)';                       Pattern = 'Incorrect syntax near' }
        @{ Id = 'CAT14'; Label = 'Other Errors';                                              Pattern = $null }   # catch-all
    )

    # Assign each error to first matching category
    $remaining = [System.Collections.Generic.List[object]]($Result.Errors)
    $buckets   = @{}
    foreach ($cat in $categories) { $buckets[$cat.Id] = @() }

    foreach ($err in $Result.Errors) {
        $assigned = $false
        foreach ($cat in $categories) {
            if ($cat.Pattern -and $err.Error -match $cat.Pattern) {
                $buckets[$cat.Id] += $err
                $assigned = $true
                break
            }
        }
        if (-not $assigned) { $buckets['CAT14'] += $err }
    }

    $totalErrors = $Result.Errors.Count

    # ── Error Distribution ───────────────────────────────────────────────────
    $lines += 'ERROR DISTRIBUTION BY CATEGORY'
    $lines += $sep2
    foreach ($cat in $categories) {
        $cnt = $buckets[$cat.Id].Count
        if ($cnt -eq 0) { continue }
        $pct  = [math]::Round(($cnt / $totalErrors) * 100, 1)
        $tag  = "[$($cat.Id)] $($cat.Label)"
        $lines += "  {0,-65}{1,4} errors  ({2}%)" -f $tag, $cnt, $pct
    }
    $lines += ''
    $lines += ''

    # ── Per-category detail sections ─────────────────────────────────────────
    foreach ($cat in $categories) {
        $group = $buckets[$cat.Id]
        if ($group.Count -eq 0) { continue }

        $lines += $sep1
        $lines += "[$($cat.Id)] $($cat.Label)"
        $lines += "Total: $($group.Count) errors"
        $lines += $sep2
        $lines += ''
        $lines += "  {0,-80}{1}" -f 'SCRIPT', 'TIME'
        $lines += '  ERROR'
        $lines += "  $sep3"

        foreach ($item in ($group | Sort-Object Script)) {
            $timeTag = if ($item.Time) { "[$($item.Time)]" } else { '' }
            $lines += "  {0,-80}{1}" -f $item.Script, $timeTag
            $lines += "  >> $($item.Error)"
            $lines += ''
        }
        $lines += ''
    }

    $lines | Set-Content -Path $summaryPath -Encoding UTF8
    return $summaryPath
}

#endregion

#region ============ Main Entry Point ============

function Invoke-DeploymentMain {
    # Get deployment parameters
    $config = Get-DeployParameters -P @{
        Instance      = $Instance
        AuthMethod    = $AuthMethod
        Username      = $Username
        Password      = $Password
        TrustCert     = $TrustCert
        SourcePath    = $SourcePath
        DeployScope   = $DeployScope
        Database      = $Database
        Databases     = $Databases
        UseManifest   = $UseManifest
        DropIfExists  = $DropIfExists
        DryRun        = if ($DryRun.IsPresent) { $true } else { $null }
    }
    if (-not $config) {
        Write-Host "Deployment cancelled." -ForegroundColor Yellow
        return
    }

    $sourcePath = $config.SourcePath
    $dryRun = $config.DryRun

    # Build connection string using shared module
    $connStr = New-ConnectionString -Config $config

    # Test connection (skip in dry run)
    if (-not $dryRun) {
        Write-Host ""
        Write-Host "Testing connection to $($config.OriginInstance)..." -ForegroundColor Cyan
        if (-not (Test-ServerConnection -ConnectionString $connStr)) {
            Write-Host "Cannot connect to target instance. Deployment aborted." -ForegroundColor Red
            return
        }
        Write-Host "Connection OK." -ForegroundColor Green
    } else {
        Write-Host ""
        Write-Host "[DRY RUN] Skipping connection test." -ForegroundColor DarkYellow
    }

    # Detect extraction output structure type
    $manifestPath = Join-Path $sourcePath '_deployment_manifest.json'
    $isPhased     = Test-Path (Join-Path $sourcePath 'Phase1_Structure')

    # Determine deployment mode
    if ($isPhased) {
        # Phased (D-mode) output REQUIRES the manifest — all file paths are relative
        # to phase folders (e.g. Phase1_Structure/DbName/Schemas/0001_dbo.sql).
        # Invoke-FlatOutputDeployment explicitly excludes Phase* folders and cannot work here.
        if (-not (Test-Path $manifestPath)) {
            Write-Host ""
            Write-Host "ERROR: Phased extraction output detected (Phase1_Structure/ exists)" -ForegroundColor Red
            Write-Host "       but _deployment_manifest.json is missing from:" -ForegroundColor Red
            Write-Host "       $sourcePath" -ForegroundColor Red
            Write-Host "       Phased output cannot be deployed without the manifest." -ForegroundColor Red
            return
        }
        $isManifestMode = $true
    } else {
        # Flat output: respect user's manifest preference
        $isManifestMode = $config.UseManifest -and (Test-Path $manifestPath)
    }

    # Build human-readable mode name
    $scopeLabel = switch ($config.DeployScope) {
        'S' { "Single DB: $($config.DatabaseFilter[0])" }
        'L' { "DB List: $($config.DatabaseFilter -join ', ')" }
        default { if ($isManifestMode) { 'Manifest (phased)' } else { 'Flat (folder-based)' } }
    }
    $structureLabel = if ($isPhased) { 'Phased (D-mode)' } else { 'Flat' }
    $modeName = "$structureLabel | $scopeLabel"

    Write-Host ""
    Write-Host "Structure: $structureLabel" -ForegroundColor Cyan
    Write-Host "Mode:      $(if ($isManifestMode) { 'Manifest' } else { 'Flat folder scan' })" -ForegroundColor Cyan
    if ($config.DeployScope -ne 'A') {
        Write-Host "Scope:     $scopeLabel" -ForegroundColor Cyan
    }

    if ($dryRun) {
        $modeName += " [DRY RUN]"
        Write-Host "[DRY RUN] No changes will be made to the target server." -ForegroundColor DarkYellow
    }

    # Initialize deploy log
    $logPath = Initialize-DeployLog -SourcePath $sourcePath -Instance $config.OriginInstance -Mode $modeName
    $startTime = Get-Date

    Write-Host ""
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host "  Starting Deployment" -ForegroundColor Cyan
    Write-Host "  Target: $($config.OriginInstance)" -ForegroundColor Cyan
    Write-Host "  Source: $sourcePath" -ForegroundColor Cyan
    Write-Host "  Mode:   $modeName" -ForegroundColor Cyan
    Write-Host "========================================================" -ForegroundColor Cyan

    # Execute deployment
    if ($isManifestMode) {
        $result = Invoke-ManifestDeployment -ConnectionString $connStr -SourcePath $sourcePath `
            -ManifestPath $manifestPath -LogPath $logPath -DryRun $dryRun `
            -DropIfExists $config.DropIfExists -DatabaseFilter $config.DatabaseFilter
    } else {
        $result = Invoke-FlatOutputDeployment -ConnectionString $connStr -SourcePath $sourcePath `
            -LogPath $logPath -DryRun $dryRun -DropIfExists $config.DropIfExists `
            -DatabaseFilter $config.DatabaseFilter
    }

    # Print summary
    $duration = (Get-Date) - $startTime
    $durationMinutes = [math]::Round($duration.TotalMinutes, 2)

    Write-Host ""
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host "  DEPLOYMENT COMPLETE" -ForegroundColor Cyan
    Write-Host "  Total scripts: $($result.TotalScripts)" -ForegroundColor $(if ($result.Failed -gt 0) { 'Yellow' } else { 'Green' })
    Write-Host "  Succeeded: $($result.Succeeded)" -ForegroundColor Green
    Write-Host "  Failed: $($result.Failed)" -ForegroundColor $(if ($result.Failed -gt 0) { 'Red' } else { 'Green' })
    Write-Host "  Databases processed: $($result.DbsCreated)" -ForegroundColor Green
    Write-Host "  Duration: $durationMinutes minutes" -ForegroundColor Green
    Write-Host "  Log: $logPath" -ForegroundColor Cyan
    Write-Host "========================================================" -ForegroundColor Cyan
    Write-Host ""

    # Write summary to log
    Write-DeployLog -LogPath $logPath -Message ""
    Write-DeployLog -LogPath $logPath -Message "=== Summary ===" -NoTimestamp
    Write-DeployLog -LogPath $logPath -Message "Total scripts: $($result.TotalScripts)" -NoTimestamp
    Write-DeployLog -LogPath $logPath -Message "Succeeded: $($result.Succeeded)" -NoTimestamp
    Write-DeployLog -LogPath $logPath -Message "Failed: $($result.Failed)" -NoTimestamp
    Write-DeployLog -LogPath $logPath -Message "Databases processed: $($result.DbsCreated)" -NoTimestamp
    Write-DeployLog -LogPath $logPath -Message "Duration: $durationMinutes minutes" -NoTimestamp

    # Write grouped summary report
    $summaryPath = Write-DeploySummary -SourcePath $sourcePath -Result $result `
        -DurationMinutes $durationMinutes -TargetInstance $config.OriginInstance -Mode $modeName
    Write-Host "  Summary: $summaryPath" -ForegroundColor Cyan
    Write-Host ""
}

# Show help and exit if requested
if ($Help) { Write-HelpContent; return }

# Run
Invoke-DeploymentMain

#endregion
