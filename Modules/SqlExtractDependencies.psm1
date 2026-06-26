#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# ============================================================
# SqlExtractDependencies.psm1
# Cross-database dependency detection, analysis, and
# deployment manifest/order export. Used by
# DBobjectExtract.ps1.
# ============================================================

Import-Module "$PSScriptRoot\SqlExtractCore.psm1" -Force

#region ============ Console Output Helpers (Dependency-specific) ============

function Write-PhaseSummary {
    [CmdletBinding()]
    param(
        [string]$Phase,
        [hashtable]$DbCounts
    )
    Write-Host ""
    Write-Host "  Phase: $Phase" -ForegroundColor Cyan
    foreach ($db in ($DbCounts.Keys | Sort-Object)) {
        $counts = $DbCounts[$db]
        $total = ($counts.Values | Measure-Object -Sum).Sum
        Write-Host "    $db : $total objects" -ForegroundColor Green
        foreach ($type in ($counts.Keys | Sort-Object)) {
            Write-Host "      $type : $($counts[$type])" -ForegroundColor Gray
        }
    }
}

function Write-DependencyReport {
    [CmdletBinding()]
    param(
        [array]$CrossDbDeps,
        [array]$DbLevels
    )
    Write-Host ""
    Write-Host "--- Cross-Database Dependency Report ---" -ForegroundColor Yellow

    if (-not $CrossDbDeps -or $CrossDbDeps.Count -eq 0) {
        Write-Host "  No cross-database dependencies detected." -ForegroundColor Gray
        return
    }

    Write-Host "  Total cross-DB references: $($CrossDbDeps.Count)" -ForegroundColor White

    # Group by source -> target
    $grouped = @{}
    foreach ($dep in $CrossDbDeps) {
        $key = "$($dep.source_database) -> $($dep.target_database)"
        if (-not $grouped.ContainsKey($key)) { $grouped[$key] = @() }
        $grouped[$key] += $dep
    }
    foreach ($key in ($grouped.Keys | Sort-Object)) {
        $refs = $grouped[$key]
        $objectNames = ($refs | ForEach-Object { "$($_.target_schema).$($_.target_object)" } | Select-Object -Unique | Select-Object -First 5) -join ', '
        $more = if ($refs.Count -gt 5) { ", ... (+$($refs.Count - 5) more)" } else { '' }
        Write-Host "    $key : $($refs.Count) references ($objectNames$more)" -ForegroundColor Gray
    }

    if ($DbLevels -and $DbLevels.Count -gt 0) {
        Write-Host ""
        Write-Host "  Database Deployment Levels:" -ForegroundColor White
        for ($i = 0; $i -lt $DbLevels.Count; $i++) {
            $levelDbs = $DbLevels[$i] -join ', '
            $desc = if ($i -eq 0) { '(no cross-DB dependencies)' } else { "(depends on Level $($i - 1) or lower)" }
            Write-Host "    Level $i : $levelDbs $desc" -ForegroundColor Gray
        }
    }
}

#endregion

#region ============ Dependency Logging ============

function Initialize-DependencyLog {
    [CmdletBinding()]
    param([string]$OutputPath)

    $logPath = Join-Path $OutputPath '_dependency_log.txt'
    $header = @(
        "=== Cross-Database Dependency Analysis Log ==="
        "Started: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
        "=============================================="
        ""
    )
    $header | Set-Content -Path $logPath -Encoding UTF8
    return $logPath
}

function Write-DependencyLogEntry {
    [CmdletBinding()]
    param(
        [string]$LogPath,
        [string]$Message
    )

    if (-not $LogPath) { return }
    $timestamp = Get-Date -Format 'HH:mm:ss.fff'
    "[$timestamp] $Message" | Add-Content -Path $LogPath -Encoding UTF8
}

#endregion

#region ============ Cross-Database Dependency Analysis ============

function Get-AllCrossDbDependencies {
    [CmdletBinding()]
    param(
        [string]$ConnectionString,
        [string[]]$Databases,
        [string]$LogPath
    )

    $allDeps = @()
    $exprQuery = Get-CrossDbDependenciesQuery
    $synQuery = Get-CrossDbSynonymQuery

    foreach ($db in $Databases) {
        Write-DependencyLogEntry -LogPath $LogPath -Message "Scanning cross-DB dependencies in [$db]..."

        try {
            $exprDeps = Invoke-FastQuery -ConnectionString $ConnectionString -Database $db -Query $exprQuery
            if ($exprDeps) {
                $allDeps += $exprDeps
                Write-DependencyLogEntry -LogPath $LogPath -Message "  [$db] expression dependencies: $($exprDeps.Count) cross-DB references"
            }
        }
        catch {
            Write-DependencyLogEntry -LogPath $LogPath -Message "  [$db] expression dependency scan failed: $($_.Exception.Message)"
        }

        try {
            $synDeps = Invoke-FastQuery -ConnectionString $ConnectionString -Database $db -Query $synQuery
            if ($synDeps) {
                $allDeps += $synDeps
                Write-DependencyLogEntry -LogPath $LogPath -Message "  [$db] synonym dependencies: $($synDeps.Count) cross-DB references"
            }
        }
        catch {
            Write-DependencyLogEntry -LogPath $LogPath -Message "  [$db] synonym dependency scan failed: $($_.Exception.Message)"
        }

        try {
            # 3rd scan: regex-search module text for 4-part bracketed linked server references
            # Pattern: [server].[database].[schema].[object]  - captures group 1 = database name
            # sys.sql_expression_dependencies leaves referenced_database_name = NULL for these,
            # so they are invisible to the topological sort without this scan.
            $modQuery  = Get-CrossDbLinkedServerScanQuery
            $modRows   = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $db -Query $modQuery)
            # Matches 4-part references: [SERVER].[DB].[schema].[object] or bare SERVER.DB.schema.object or mixed
            $seg       = '(?:\[([^\]]+)\]|([A-Za-z_][A-Za-z0-9_]*))'
            $segIgnore = '(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)'
            $lsPattern = "$seg\.$seg\.$segIgnore\.$segIgnore"
            $lsFound   = 0
            $seenPairs = @{}
            foreach ($row in $modRows) {
                if (-not $row.module_text) { continue }
                $hits = [regex]::Matches($row.module_text, $lsPattern,
                            [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
                foreach ($hit in $hits) {
                    # Group 1 = bracketed server, Group 2 = bare server; Group 3 = bracketed db, Group 4 = bare db
                    $serverName = if ($hit.Groups[1].Value) { $hit.Groups[1].Value.ToUpper() } else { $hit.Groups[2].Value.ToUpper() }
                    $targetDb   = if ($hit.Groups[3].Value) { $hit.Groups[3].Value.ToUpper() } else { $hit.Groups[4].Value.ToUpper() }
                    if ($targetDb -ieq $db) { continue }   # same DB - skip
                    $key = "$($row.referencing_object)|$serverName|$targetDb"
                    if ($seenPairs.ContainsKey($key)) { continue }       # dedup per object+server+targetDb
                    $seenPairs[$key] = $true
                    $allDeps += [PSCustomObject]@{
                        source_database    = $db
                        referencing_schema = $row.referencing_schema
                        referencing_object = $row.referencing_object
                        referencing_type   = $row.referencing_type
                        target_database    = $targetDb
                        target_schema      = 'dbo'
                        target_object      = '(linked_server_ref)'
                        linked_server_name = $serverName
                        dependency_source  = 'linked_server_scan'
                    }
                    $lsFound++
                }
            }
            if ($lsFound -gt 0) {
                Write-DependencyLogEntry -LogPath $LogPath -Message "  [$db] linked server text scan: $lsFound cross-DB references"
            }
        }
        catch {
            Write-DependencyLogEntry -LogPath $LogPath -Message "  [$db] linked server text scan failed: $($_.Exception.Message)"
        }
    }

    return $allDeps
}

function Invoke-CrossDbAvailabilityCheck {
    [CmdletBinding()]
    param(
        [string]$ConnectionString,
        [string[]]$CrossDbNames,
        [array]$CrossDbDeps,
        [array]$AllScripts,
        [string]$BasePath,
        [string]$LogPath,
        [string]$Mode
    )

    $accessible   = [System.Collections.Generic.List[string]]::new()
    $blind        = [System.Collections.Generic.List[string]]::new()
    $skipped      = [System.Collections.Generic.List[string]]::new()
    $blindStubMap = @{}

    if (-not $CrossDbNames -or $CrossDbNames.Count -eq 0) {
        return [PSCustomObject]@{
            Accessible   = @()
            Blind        = @()
            BlindStubMap = @{}
            Skipped      = @()
        }
    }

    $serverMatch  = [regex]::Match($ConnectionString, 'Server=([^;]+)')
    $instanceName = if ($serverMatch.Success) { $serverMatch.Groups[1].Value } else { '(unknown)' }
    $currentUser  = if ($ConnectionString -match 'User Id=([^;]+)') { $Matches[1] } else { $env:USERNAME }
    $segAny       = '(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)'

    foreach ($targetDb in $CrossDbNames) {
        Write-Host "  -- [$targetDb] --" -ForegroundColor Cyan
        Write-Host "  Checking availability on $instanceName as $currentUser..." -ForegroundColor Gray
        Write-DependencyLogEntry -LogPath $LogPath -Message "Availability check: [$targetDb] on $instanceName"

        $resolved = $false

        try {
            $null = Invoke-FastQuery -ConnectionString $ConnectionString -Database $targetDb -Query 'SELECT 1 AS ok'
            Write-Host "  -> [$targetDb] ACCESSIBLE" -ForegroundColor Green
            $accessible.Add($targetDb)
            Write-DependencyLogEntry -LogPath $LogPath -Message "  [$targetDb] accessible with current credentials."
            $resolved = $true
        } catch {
            $errMsg         = $_.Exception.Message
            $isAccessDenied = $errMsg -match 'Login failed|Cannot open database|Access is denied|permission'

            if ($isAccessDenied) {
                Write-Host "  -> Access denied to [$targetDb] on $instanceName -- enter alternate credentials (blank to skip):" -ForegroundColor Yellow
                $_rh = try { Read-Host "     Username" } catch { '' }
                $altUser = if ($_rh) { $_rh.Trim() } else { '' }

                if (-not $altUser) {
                    Write-Host "  -> [$targetDb] SKIPPED -- no credentials provided. Will use blind stubs." -ForegroundColor Yellow
                    Write-DependencyLogEntry -LogPath $LogPath -Message "  [$targetDb] skipped -- no alternate credentials provided."
                    $skipped.Add($targetDb)
                } else {
                    $altPassSec = Read-Host "     Password" -AsSecureString
                    $bstr       = [System.Runtime.InteropServices.Marshal]::SecureStringToBSTR($altPassSec)
                    try { $altPassPlain = [System.Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
                    finally { [System.Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }

                    $altConnStr = "Server=$instanceName;User Id=$altUser;Password=$altPassPlain;TrustServerCertificate=True;Connection Timeout=30;"
                    try {
                        $null = Invoke-FastQuery -ConnectionString $altConnStr -Database $targetDb -Query 'SELECT 1 AS ok'
                        Write-Host "  -> [$targetDb] ACCESSIBLE (via alternate credentials)" -ForegroundColor Green
                        $accessible.Add($targetDb)
                        Write-DependencyLogEntry -LogPath $LogPath -Message "  [$targetDb] accessible via alternate credentials ($altUser)."
                        $resolved = $true
                    } catch {
                        Write-Host "  -> [$targetDb] BLIND -- alternate credentials also failed." -ForegroundColor Red
                        Write-DependencyLogEntry -LogPath $LogPath -Message "  [$targetDb] blind -- alternate credentials failed: $($_.Exception.Message.Split([char]10)[0])"
                        $blind.Add($targetDb)
                    }
                }
            } else {
                Write-Host "  -> [$targetDb] NOT FOUND or unreachable." -ForegroundColor Red
                Write-DependencyLogEntry -LogPath $LogPath -Message "  [$targetDb] blind -- $($errMsg.Split([char]10)[0].TrimEnd([char]13))"
                $blind.Add($targetDb)
            }
        }

        if (-not $resolved) {
            $refObjNames = @($CrossDbDeps |
                Where-Object { $_.target_database.ToUpper() -ieq $targetDb.ToUpper() -and $_.target_object -ne '(linked_server_ref)' } |
                Select-Object -ExpandProperty target_object |
                Select-Object -Unique |
                Where-Object { $_ })

            if ($refObjNames.Count -gt 0 -and $AllScripts.Count -gt 0) {
                Write-Host "  -> Scanning SP bodies for column references to $($refObjNames.Count) table(s)..." -ForegroundColor Gray
                $colMap = Get-StubColumnRefs -AllScripts $AllScripts -BasePath $BasePath `
                                              -TargetDb $targetDb -TargetTables $refObjNames
                foreach ($tbl in $colMap.Keys) {
                    if ($colMap[$tbl].Count -gt 0) {
                        Write-Host "    $tbl -> $($colMap[$tbl].Count) column(s) inferred" -ForegroundColor Gray
                    }
                }
                if ($colMap.Count -gt 0) {
                    $blindStubMap[$targetDb.ToUpper()] = $colMap
                }
            }
        }
    }

    Write-Host ''
    Write-Host "  -- Availability Summary --" -ForegroundColor Cyan
    Write-Host "  Accessible : $($accessible.Count) database(s)$(if ($accessible.Count -gt 0) { " ($($accessible -join ', '))" })" -ForegroundColor Green
    $blindCount = $blind.Count + $skipped.Count
    $blindColor = if ($blindCount -gt 0) { 'Yellow' } else { 'Green' }
    Write-Host "  Blind/Skip : $blindCount database(s)$(if ($blindCount -gt 0) { " ($( (@($blind) + @($skipped)) -join ', '))" })" -ForegroundColor $blindColor

    return [PSCustomObject]@{
        Accessible   = @($accessible)
        Blind        = @($blind)
        BlindStubMap = $blindStubMap
        Skipped      = @($skipped)
    }
}

function New-DatabaseDependencyGraph {
    [CmdletBinding()]
    param(
        [array]$CrossDbDeps,
        [string[]]$AllDatabases
    )

    $graph = @{
        adjacency = @{}
        edges = @()
        warnings = @()
    }

    foreach ($db in $AllDatabases) {
        $graph.adjacency[$db] = @()
    }

    foreach ($dep in $CrossDbDeps) {
        $src = $dep.source_database
        $tgt = $dep.target_database

        if ($AllDatabases -notcontains $tgt) {
            $warnMsg = "Database '$tgt' referenced by $src.$($dep.referencing_schema).$($dep.referencing_object) but not in extraction set"
            if ($graph.warnings -notcontains $warnMsg) {
                $graph.warnings += $warnMsg
            }
            continue
        }

        if ($src -ne $tgt -and ($graph.adjacency[$src] -notcontains $tgt)) {
            $graph.adjacency[$src] += $tgt
        }

        $graph.edges += [PSCustomObject]@{
            source_database   = $src
            source_object     = "$($dep.referencing_schema).$($dep.referencing_object)"
            source_type       = $dep.referencing_type
            target_database   = $tgt
            target_object     = "$($dep.target_schema).$($dep.target_object)"
            dependency_source = $dep.dependency_source
        }
    }

    return $graph
}

#endregion

#region ============ Deployment Export ============

function Export-DeploymentManifest {
    [CmdletBinding()]
    param(
        [string]$OutputPath,
        [string]$Instance,
        [array]$DbLevels,
        [array]$CrossDbDeps,
        [hashtable]$DbDependsOn,
        [hashtable]$DbDependedOnBy,
        [array]$AllScripts,
        [array]$Warnings,
        [array]$CircularDeps,
        [hashtable]$DbObjectCounts
    )

    $totalScripts = ($AllScripts | Measure-Object).Count
    $totalCrossDbDeps = ($CrossDbDeps | Measure-Object).Count

    # Build database level map
    $dbLevelMap = @{}
    for ($lvl = 0; $lvl -lt $DbLevels.Count; $lvl++) {
        foreach ($db in $DbLevels[$lvl]) {
            $dbLevelMap[$db] = $lvl
        }
    }

    # Count total databases
    $totalDbs = 0
    foreach ($level in $DbLevels) { $totalDbs += @($level).Count }

    # Build deployment_order steps
    $deploymentOrder = @()
    $phaseConfigs = @(
        @{ phase = 'Phase1_Structure'; description = 'Create tables without constraints (Level 0 databases first)' },
        @{ phase = 'Phase2_Constraints'; description = 'Add PK, UQ, defaults, checks, indexes, then FK constraints' },
        @{ phase = 'Phase3_Programmable'; description = 'Create views, functions, stored procedures, triggers' }
    )

    $step = 0
    foreach ($pc in $phaseConfigs) {
        $step++
        $phaseDbs = @()
        for ($lvl = 0; $lvl -lt $DbLevels.Count; $lvl++) {
            foreach ($db in ($DbLevels[$lvl] | Sort-Object)) {
                $phaseScripts = $AllScripts | Where-Object { $_.phase -eq $pc.phase -and $_.database -eq $db }
                if (-not $phaseScripts -or @($phaseScripts).Count -eq 0) { continue }

                $dbEntry = [ordered]@{
                    database = $db
                    level    = $lvl
                }

                if ($DbDependsOn.ContainsKey($db) -and @($DbDependsOn[$db]).Count -gt 0) {
                    $dbEntry.depends_on = @($DbDependsOn[$db] | Sort-Object)
                }

                $scriptEntries = @()
                $seq = 0
                foreach ($s in $phaseScripts) {
                    $seq++
                    $scriptEntries += [ordered]@{
                        sequence    = $seq
                        file        = $s.file
                        object_type = $s.object_type
                        object_name = $s.object_name
                    }
                }
                $dbEntry.scripts = $scriptEntries
                $phaseDbs += [PSCustomObject]$dbEntry
            }
        }

        $deploymentOrder += [ordered]@{
            step        = $step
            phase       = $pc.phase
            description = $pc.description
            databases   = @($phaseDbs)
        }
    }

    # Build cross_database_dependencies for manifest
    $crossDbEntries = @()
    foreach ($dep in $CrossDbDeps) {
        $crossDbEntries += [ordered]@{
            source_database   = $dep.source_database
            source_object     = "$($dep.referencing_schema).$($dep.referencing_object)"
            source_type       = $dep.referencing_type
            target_database   = $dep.target_database
            target_object     = "$($dep.target_schema).$($dep.target_object)"
            dependency_source = $dep.dependency_source
        }
    }

    # Build database_summary
    $dbSummary = [ordered]@{}
    for ($lvl = 0; $lvl -lt $DbLevels.Count; $lvl++) {
        foreach ($db in ($DbLevels[$lvl] | Sort-Object)) {
            $entry = [ordered]@{
                level          = $lvl
                depends_on     = @(if ($DbDependsOn.ContainsKey($db)) { $DbDependsOn[$db] | Sort-Object } else { @() })
                depended_on_by = @(if ($DbDependedOnBy.ContainsKey($db)) { $DbDependedOnBy[$db] | Sort-Object } else { @() })
            }
            if ($DbObjectCounts.ContainsKey($db)) {
                $entry.object_counts = $DbObjectCounts[$db]
            }
            $dbSummary[$db] = $entry
        }
    }

    $manifest = [ordered]@{
        generated_at                = (Get-Date -Format 'yyyy-MM-ddTHH:mm:ss')
        instance                    = $Instance
        output_root                 = $OutputPath
        total_databases             = $totalDbs
        total_scripts               = $totalScripts
        total_cross_db_dependencies = $totalCrossDbDeps
        deployment_order            = @($deploymentOrder)
        cross_database_dependencies = @($crossDbEntries)
        database_summary            = $dbSummary
        warnings                    = @($Warnings)
        circular_dependencies       = @($CircularDeps)
    }

    $manifestPath = Join-Path $OutputPath '_deployment_manifest.json'
    $manifest | ConvertTo-Json -Depth 10 | Set-Content -Path $manifestPath -Encoding UTF8
    return $manifestPath
}

function Export-DeploymentOrder {
    [CmdletBinding()]
    param(
        [string]$OutputPath,
        [string]$Instance,
        [array]$DbLevels,
        [array]$CrossDbDeps,
        [hashtable]$DbDependsOn,
        [array]$Warnings
    )

    $lines = @()
    $lines += "=== Deployment Order ==="
    $lines += "Instance: $Instance"
    $lines += "Generated: $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"
    $lines += ""

    $phaseDescs = @(
        @{ name = 'Phase 1: Structure'; desc = '(schemas, types, tables without constraints)' },
        @{ name = 'Phase 2: Constraints'; desc = '(PK, UQ, defaults, checks, indexes, FK)' },
        @{ name = 'Phase 3: Programmable'; desc = '(views, functions, stored procedures, triggers)' }
    )

    foreach ($pd in $phaseDescs) {
        $lines += "$($pd.name) $($pd.desc)"
        for ($lvl = 0; $lvl -lt $DbLevels.Count; $lvl++) {
            $dbs = $DbLevels[$lvl] -join ', '
            if ($lvl -eq 0) {
                $lines += "  Level 0: $dbs       (no cross-DB dependencies)"
            } else {
                $depList = @()
                foreach ($db in $DbLevels[$lvl]) {
                    if ($DbDependsOn.ContainsKey($db)) {
                        $depList += $DbDependsOn[$db]
                    }
                }
                $depList = $depList | Select-Object -Unique | Sort-Object
                $depStr = if (@($depList).Count -gt 0) { "depends on: $($depList -join ', ')" } else { "depends on lower levels" }
                $lines += "  Level $lvl : $dbs           ($depStr)"
            }
        }
        $lines += ""
    }

    # Cross-DB deps summary
    if ($CrossDbDeps -and $CrossDbDeps.Count -gt 0) {
        $lines += "Cross-Database Dependencies:"
        $grouped = @{}
        foreach ($dep in $CrossDbDeps) {
            $key = "$($dep.source_database) -> $($dep.target_database)"
            if (-not $grouped.ContainsKey($key)) { $grouped[$key] = @() }
            $grouped[$key] += $dep
        }
        foreach ($key in ($grouped.Keys | Sort-Object)) {
            $refs = $grouped[$key]
            $objectNames = ($refs | ForEach-Object { "$($_.target_schema).$($_.target_object)" } | Select-Object -Unique | Select-Object -First 5) -join ', '
            $more = if ($refs.Count -gt 5) { ", ... (+$($refs.Count - 5) more)" } else { '' }
            $lines += "  $key : $($refs.Count) references ($objectNames$more)"
        }
        $lines += ""
    }

    if ($Warnings -and $Warnings.Count -gt 0) {
        $lines += "Warnings:"
        foreach ($w in $Warnings) {
            $lines += "  - $w"
        }
        $lines += ""
    }

    $orderPath = Join-Path $OutputPath '_deployment_order.txt'
    $lines | Set-Content -Path $orderPath -Encoding UTF8
    return $orderPath
}

function Export-DependencyAnalysisReport {
    [CmdletBinding()]
    param(
        [string]$ConnectionString,
        [string]$Database,
        [string[]]$AllDatabases,   # scanned set - used to find incoming refs
        [string]$OutputPath
    )

    $sep1  = '=' * 100
    $sep2  = '-' * 100
    $sep3  = '-' * 96
    $lines = @()

    # -- Header --------------------------------------------------------------
    $dateStr = Get-Date -Format 'yyyy-MM-dd'
    $lines += $sep1
    $lines += 'DATABASE DEPENDENCY ANALYSIS REPORT'
    $lines += "Database: $Database  |  Instance: $(($ConnectionString -split ';' | Where-Object { $_ -match 'Server=' }) -replace 'Server=','')  |  Date: $dateStr"
    $lines += $sep1
    $lines += ''

    # -- Collect data ---------------------------------------------------------
    $tables       = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $Database -Query (Get-TableListQuery))
    $fks          = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $Database -Query (Get-ForeignKeysQuery))
    $progObjects  = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $Database -Query (Get-ProgrammableObjectListQuery))
    $intraDeps    = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $Database -Query (Get-ObjectDependenciesQuery))

    # Cross-DB outgoing deps from this DB
    $exprQ   = Get-CrossDbDependenciesQuery
    $synQ    = Get-CrossDbSynonymQuery
    $modQ    = Get-CrossDbLinkedServerScanQuery
    $outExpr = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $Database -Query $exprQ)
    $outSyn  = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $Database -Query $synQ)
    $outMod  = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $Database -Query $modQ)

    # Parse linked server refs from module text
    $lsPattern  = '\[[^\]]+\]\.\[([^\]]+)\]\.\[[^\]]+\]\.\[[^\]]+\]'
    $outLinked  = @()
    $seenLs     = @{}
    foreach ($row in $outMod) {
        if (-not $row.module_text) { continue }
        $hits = [regex]::Matches($row.module_text, $lsPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
        foreach ($hit in $hits) {
            $tDb = $hit.Groups[1].Value
            if ($tDb -ieq $Database) { continue }
            $key = "$($row.referencing_object)|$tDb"
            if ($seenLs.ContainsKey($key)) { continue }
            $seenLs[$key] = $true
            $outLinked += [PSCustomObject]@{
                source_database    = $Database
                referencing_schema = $row.referencing_schema
                referencing_object = $row.referencing_object
                referencing_type   = $row.referencing_type
                target_database    = $tDb
                target_schema      = ''
                target_object      = '(linked_server_ref)'
                dependency_source  = 'linked_server_scan'
            }
        }
    }
    $outgoingAll = @($outExpr) + @($outSyn) + @($outLinked)

    # Cross-DB incoming: scan other DBs for refs targeting $Database
    $incomingAll = @()
    foreach ($otherDb in ($AllDatabases | Where-Object { $_ -ine $Database })) {
        $otherExpr = @()
        $otherSyn  = @()
        $otherMod  = @()
        try {
            $otherExpr = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $otherDb -Query $exprQ |
                           Where-Object { $_.target_database -ieq $Database })
            $otherSyn  = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $otherDb -Query $synQ |
                           Where-Object { $_.target_database -ieq $Database })
            $otherMod  = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $otherDb -Query $modQ)
        } catch {
            $lines += "  NOTE: [$otherDb] incoming ref scan skipped (cannot connect: $($_.Exception.Message.Split([char]13)[0]))"
            continue
        }
        $seenIn    = @{}
        foreach ($row in $otherMod) {
            if (-not $row.module_text) { continue }
            $hits = [regex]::Matches($row.module_text, $lsPattern, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
            foreach ($hit in $hits) {
                $tDb = $hit.Groups[1].Value
                if ($tDb -ine $Database) { continue }
                $key = "$otherDb|$($row.referencing_object)"
                if ($seenIn.ContainsKey($key)) { continue }
                $seenIn[$key] = $true
                $incomingAll += [PSCustomObject]@{
                    source_database    = $otherDb
                    referencing_object = "$($row.referencing_schema).$($row.referencing_object)"
                    referencing_type   = $row.referencing_type
                    target_object      = '(linked_server_ref)'
                    dependency_source  = 'linked_server_scan'
                }
            }
        }
        $incomingAll += @($otherExpr | ForEach-Object {
            [PSCustomObject]@{ source_database = $otherDb; referencing_object = "$($_.referencing_schema).$($_.referencing_object)"; referencing_type = $_.referencing_type; target_object = "$($_.target_schema).$($_.target_object)"; dependency_source = $_.dependency_source }
        })
        $incomingAll += @($otherSyn | ForEach-Object {
            [PSCustomObject]@{ source_database = $otherDb; referencing_object = "$($_.referencing_schema).$($_.referencing_object)"; referencing_type = $_.referencing_type; target_object = "$($_.target_schema).$($_.target_object)"; dependency_source = $_.dependency_source }
        })
    }

    # Object type counts
    $views    = @($progObjects | Where-Object { $_.ObjectType -eq 'V' })
    $sps      = @($progObjects | Where-Object { $_.ObjectType -eq 'P' })
    $scalarFn = @($progObjects | Where-Object { $_.ObjectType -eq 'FN' })
    $tableFn  = @($progObjects | Where-Object { $_.ObjectType -in @('IF','TF') })
    $triggers = @($progObjects | Where-Object { $_.ObjectType -eq 'TR' })

    $outgoingDbs  = @($outgoingAll | Select-Object -ExpandProperty target_database -Unique)
    $incomingDbs  = @($incomingAll | Select-Object -ExpandProperty source_database -Unique)

    # -- Executive Summary ----------------------------------------------------
    $lines += 'EXECUTIVE SUMMARY'
    $lines += $sep2
    $lines += "  Tables                   : {0,6}" -f $tables.Count
    $lines += "  Foreign Keys             : {0,6}" -f $fks.Count
    $lines += "  Views                    : {0,6}" -f $views.Count
    $lines += "  Stored Procedures        : {0,6}" -f $sps.Count
    $lines += "  Scalar Functions         : {0,6}" -f $scalarFn.Count
    $lines += "  Table-Valued Functions   : {0,6}" -f $tableFn.Count
    $lines += "  Triggers                 : {0,6}" -f $triggers.Count
    $lines += "  Cross-DB refs (outgoing) : {0,6}  -> {1} database(s)" -f $outgoingAll.Count, $outgoingDbs.Count
    $lines += "  Referenced by            : {0,6}  database(s) (from scanned set)" -f $incomingDbs.Count
    $lines += ''

    # -- Section 1 - E/R Structure --------------------------------------------
    $lines += $sep1
    $lines += 'SECTION 1 - E/R STRUCTURE'
    $lines += $sep1
    $lines += ''

    # 1.1 Table deployment order
    $lines += '[1.1] Table Deployment Order (FK-based)'
    $lines += $sep2
    if ($tables.Count -gt 0) {
        $orderedTables = @(Resolve-TableOrder -Tables $tables -ForeignKeys $fks)

        # Build parent set per table for level display
        $tableParents = @{}
        foreach ($fk in $fks) {
            $child = "$($fk.ChildSchema).$($fk.ChildTable)"
            if (-not $tableParents.ContainsKey($child)) { $tableParents[$child] = @() }
            $tableParents[$child] += "$($fk.ParentSchema).$($fk.ParentTable)"
        }

        # Assign display levels from ordered list
        $tableLevel = @{}
        $levelGroups = @{}
        $lvl = 0
        $remaining = [System.Collections.Generic.List[string]]($orderedTables)
        $placed = @{}
        while ($remaining.Count -gt 0) {
            $thisLevel = @($remaining | Where-Object {
                $t = $_
                -not $tableParents.ContainsKey($t) -or
                (@($tableParents[$t] | Where-Object { -not $placed.ContainsKey($_) })).Count -eq 0
            })
            if ($thisLevel.Count -eq 0) { $thisLevel = @($remaining); }  # cycle break
            foreach ($t in $thisLevel) { $tableLevel[$t] = $lvl; $placed[$t] = $true }
            $levelGroups[$lvl] = $thisLevel
            foreach ($t in $thisLevel) { [void]$remaining.Remove($t) }
            $lvl++
        }

        for ($l = 0; $l -lt $lvl; $l++) {
            $grp = $levelGroups[$l]
            if ($l -eq 0) {
                $lines += "  Level 0 - $($grp.Count) base table(s) (no FK dependencies):"
                $lines += "    $($grp -join ', ')"
            } else {
                $lines += "  Level $l - $($grp.Count) table(s):"
                foreach ($t in ($grp | Sort-Object)) {
                    $parents = if ($tableParents.ContainsKey($t)) { $tableParents[$t] -join ', ' } else { '' }
                    $lines += "    $t$(if ($parents) { "  [FK -> $parents]" })"
                }
            }
            $lines += ''
        }
    } else {
        $lines += '  (no tables found)'
        $lines += ''
    }

    # 1.2 FK Inventory
    $lines += '[1.2] Foreign Key Inventory'
    $lines += $sep2
    if ($fks.Count -gt 0) {
        $lines += "  {0,-35}{1,-35}{2,-30}{3}" -f 'CHILD TABLE', 'FOREIGN KEY', 'PARENT TABLE', 'COLUMNS'
        $lines += "  $sep3"
        foreach ($fk in ($fks | Sort-Object ChildSchema, ChildTable, FKName)) {
            $child   = "$($fk.ChildSchema).$($fk.ChildTable)"
            $parent  = "$($fk.ParentSchema).$($fk.ParentTable)"
            $cols    = "$($fk.ChildColumns) -> $($fk.ParentColumns)"
            $lines += "  {0,-35}{1,-35}{2,-30}{3}" -f $child, $fk.FKName, $parent, $cols
        }
    } else {
        $lines += '  (no foreign keys found)'
    }
    $lines += ''

    # -- Section 2 - Programmable Objects -------------------------------------
    $lines += $sep1
    $lines += 'SECTION 2 - PROGRAMMABLE OBJECTS (Internal Dependencies)'
    $lines += $sep1
    $lines += ''

    # Build intra-dep lookup: referencing_name -> @(referenced entries)
    $depMap = @{}
    foreach ($d in $intraDeps) {
        if (-not $depMap.ContainsKey($d.referencing_name)) { $depMap[$d.referencing_name] = @() }
        $depMap[$d.referencing_name] += $d
    }

    # Objects that also have outgoing cross-DB refs (for annotation)
    $hasCrossDb = @{}
    foreach ($o in $outgoingAll) {
        $key = "$($o.referencing_schema).$($o.referencing_object)"
        $hasCrossDb[$key] = $true
    }

    $typeMap = @{
        'V'  = @{ Label = 'Views';                Objects = $views    }
        'FN' = @{ Label = 'Scalar Functions';     Objects = $scalarFn }
        'TF' = @{ Label = 'Table-Valued Functions'; Objects = $tableFn }
        'IF' = @{ Label = 'Table-Valued Functions'; Objects = $tableFn }
        'P'  = @{ Label = 'Stored Procedures';    Objects = $sps      }
        'TR' = @{ Label = 'Triggers';             Objects = $triggers  }
    }
    $sectionNum = 1
    foreach ($typeEntry in @(
        [PSCustomObject]@{ Label = 'Views';                   Objects = $views;    Num = '2.1' }
        [PSCustomObject]@{ Label = 'Scalar Functions';        Objects = $scalarFn; Num = '2.2' }
        [PSCustomObject]@{ Label = 'Table-Valued Functions';  Objects = $tableFn;  Num = '2.3' }
        [PSCustomObject]@{ Label = 'Stored Procedures';       Objects = $sps;      Num = '2.4' }
        [PSCustomObject]@{ Label = 'Triggers';                Objects = $triggers; Num = '2.5' }
    )) {
        $lines += "[$($typeEntry.Num)] $($typeEntry.Label) ($($typeEntry.Objects.Count) total)"
        $lines += $sep2
        if ($typeEntry.Objects.Count -eq 0) {
            $lines += '  (none)'
            $lines += ''
            continue
        }
        foreach ($obj in ($typeEntry.Objects | Sort-Object SchemaName, ObjectName)) {
            $fullName = "$($obj.SchemaName).$($obj.ObjectName)"
            $lines += "  [$($obj.SchemaName)].[$($obj.ObjectName)]"
            $deps = @()
            if ($depMap.ContainsKey($fullName)) { $deps = @($depMap[$fullName]) }
            if ($deps.Count -eq 0) {
                $lines += '    -> (no internal dependencies)'
            } else {
                foreach ($dep in ($deps | Sort-Object referenced_type, referenced_name)) {
                    $typeLabel = switch ($dep.referenced_type.Trim()) {
                        'U'  { 'TABLE ' } 'V'  { 'VIEW  ' } 'P'  { 'PROC  ' }
                        'FN' { 'FN    ' } 'TF' { 'TF    ' } 'IF' { 'TF    ' }
                        'TR' { 'TRIG  ' } default { $dep.referenced_type.Trim().PadRight(6) }
                    }
                    $lines += "    -> $typeLabel [$($dep.referenced_name)]"
                }
            }
            if ($hasCrossDb.ContainsKey($fullName)) {
                $lines += '    (+ cross-DB refs - see Section 3)'
            }
            $lines += ''
        }
    }

    # -- Section 3 - Cross-DB References --------------------------------------
    $lines += $sep1
    $lines += 'SECTION 3 - CROSS-DATABASE REFERENCES (External Dependencies)'
    $lines += $sep1
    $lines += ''

    # 3.1 Outgoing
    $lines += "[3.1] Outgoing - objects in $Database that reference external databases"
    $lines += $sep2
    if ($outgoingAll.Count -eq 0) {
        $lines += '  (none detected)'
    } else {
        $lines += "  {0,-50}{1,-18}{2,-35}{3}" -f 'SOURCE OBJECT', '-> TARGET DB', 'TARGET OBJECT', 'TYPE'
        $lines += "  $sep3"
        foreach ($o in ($outgoingAll | Sort-Object target_database, referencing_object)) {
            $src = "[$($o.referencing_schema)].[$($o.referencing_object)] ($($o.referencing_type.Trim()))"
            $tgt = "$($o.target_schema).$($o.target_object)".TrimStart('.')
            $lines += "  {0,-50}{1,-18}{2,-35}{3}" -f $src, $o.target_database, $tgt, $o.dependency_source
        }
        $lines += ''
        $lines += '  Summary:'
        foreach ($tDb in ($outgoingDbs | Sort-Object)) {
            $cnt     = @($outgoingAll | Where-Object { $_.target_database -ieq $tDb }).Count
            $objCnt  = @($outgoingAll | Where-Object { $_.target_database -ieq $tDb } | Select-Object -ExpandProperty referencing_object -Unique).Count
            $lines += "    -> {0,-20}: {1,4} refs from {2} object(s)" -f $tDb, $cnt, $objCnt
        }
    }
    $lines += ''

    # 3.2 Incoming
    $scannedLabel = if ($AllDatabases.Count -gt 1) { "Scanned: $($AllDatabases -join ', ')" } else { 'No other databases in scanned set' }
    $lines += "[3.2] Incoming - external databases that reference $Database"
    $lines += $sep2
    $lines += "  ($scannedLabel)"
    if ($incomingAll.Count -eq 0) {
        $lines += '  (none detected in scanned set)'
    } else {
        $lines += ''
        $lines += "  {0,-20}{1,-50}{2}" -f 'SOURCE DATABASE', 'SOURCE OBJECT', 'TARGET OBJECT'
        $lines += "  $sep3"
        foreach ($i in ($incomingAll | Sort-Object source_database, referencing_object)) {
            $lines += "  {0,-20}{1,-50}{2}" -f $i.source_database, $i.referencing_object, $i.target_object
        }
    }
    $lines += ''
    $lines += $sep1

    # Write file
    $safeName   = $Database -replace '[\\/:*?"<>|]', '_'
    $reportPath = Join-Path $OutputPath "${safeName}_dependency_analysis.txt"
    $lines | Set-Content -Path $reportPath -Encoding UTF8
    return $reportPath
}

function Export-LostObjectsReport {
    [CmdletBinding()]
    param(
        [hashtable]$BlindStubMap,
        [array]$AllScripts,
        [string]$BasePath,
        [string]$PrimaryDatabase,
        [string]$OutputPath,
        [string]$Instance
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    $sep   = '=' * 56
    $dash  = '-' * 56

    $lines.Add($sep)
    $lines.Add('  LOST OBJECTS PRE-DEPLOYMENT RISK REPORT')
    $lines.Add("  Generated : $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $lines.Add("  Instance  : $Instance  |  Database: $PrimaryDatabase")
    $lines.Add($sep)
    $lines.Add('')

    if ($BlindStubMap.Count -eq 0) {
        $lines.Add('  Blind-stub databases  : 0')
        $lines.Add('  Total at-risk objects : 0')
        $lines.Add('  -> All cross-DB schemas were accessible. No compilation risk detected.')
        $lines.Add('')
        $lines.Add($sep)
        $safeName   = $PrimaryDatabase -replace '[\\/:*?"<>|]', '_'
        $reportPath = Join-Path $OutputPath "${safeName}_lost_objects_report.txt"
        $lines | Set-Content -Path $reportPath -Encoding UTF8
        return $reportPath
    }

    # List blind-stub databases in header
    $lines.Add('BLIND-STUB DATABASES (inaccessible during extraction):')
    foreach ($bdb in ($BlindStubMap.Keys | Sort-Object)) {
        $tableCount = $BlindStubMap[$bdb].Count
        $colCount   = ($BlindStubMap[$bdb].Values | ForEach-Object { $_.Count } | Measure-Object -Sum).Sum
        $lines.Add("  * $bdb  -- $tableCount table$(if ($tableCount -ne 1) {'s'}), $colCount column$(if ($colCount -ne 1) {'s'}) inferred")
    }
    $lines.Add('')

    $totalAtRisk = 0

    # Phase3 scripts only (SP / view / function / trigger)
    $programmable = @($AllScripts | Where-Object { $_.phase -eq 'Phase3_Programmable' })

    foreach ($bdb in ($BlindStubMap.Keys | Sort-Object)) {
        $lines.Add($dash)
        $lines.Add("  [$bdb]")
        $lines.Add($dash)

        $tables = $BlindStubMap[$bdb]

        # Build regex patterns for this DB
        $dbEsc  = [regex]::Escape($bdb)
        $dbPat  = "(?i)(?:\[$dbEsc\]|$dbEsc)"
        $segAny = '(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)'

        $atRiskInDb = [System.Collections.Generic.List[hashtable]]::new()

        foreach ($script in $programmable) {
            $filePath = Join-Path $BasePath $script.file
            if (-not (Test-Path $filePath)) { continue }
            $body = [System.IO.File]::ReadAllText($filePath)

            # Quick check: does this file reference the blind DB at all?
            if ($body -notmatch $dbPat) { continue }

            $refTables = [System.Collections.Generic.List[string]]::new()
            $refCols   = [System.Collections.Generic.List[string]]::new()

            foreach ($tbl in ($tables.Keys | Sort-Object)) {
                $tblEsc = [regex]::Escape($tbl)
                $tblPat = "(?i)(?:\[$tblEsc\]|$tblEsc)"
                $fullPat = "$segAny\.$dbPat\.$segAny\.$tblPat"
                if ($body -match $fullPat) {
                    $refTables.Add($tbl)
                    foreach ($col in $tables[$tbl]) {
                        $refCols.Add("$bdb.$tbl : $col")
                    }
                }
            }

            if ($refTables.Count -gt 0) {
                $atRiskInDb.Add(@{
                    Name  = $script.object_name
                    File  = $script.file
                    Cols  = @($refCols)
                })
            }
        }

        $totalAtRisk += $atRiskInDb.Count

        $maxShow = 3
        $shown   = 0
        foreach ($obj in $atRiskInDb) {
            if ($shown -ge $maxShow) { break }
            $lines.Add("  AT-RISK  $($obj.Name)")
            $lines.Add("    File -> $($obj.File)")
            foreach ($ref in ($obj.Cols | Select-Object -Unique | Sort-Object)) {
                $lines.Add("    $ref")
            }
            $lines.Add('')
            $shown++
        }
        if ($atRiskInDb.Count -gt $maxShow) {
            $lines.Add("  [ + $($atRiskInDb.Count - $maxShow) more at-risk object$(if ($atRiskInDb.Count - $maxShow -ne 1) {'s'}) referencing [$bdb] ]")
            $lines.Add('')
        }
        if ($atRiskInDb.Count -eq 0) {
            $lines.Add("  (No Phase3 objects found referencing [$bdb] -- stubs generated as safety measure.)")
            $lines.Add('')
        }
    }

    # Summary
    $lines.Add($sep)
    $lines.Add('  SUMMARY')
    $lines.Add("  Blind-stub databases  : $($BlindStubMap.Count)")
    $lines.Add("  Total at-risk objects : $totalAtRisk")
    if ($totalAtRisk -gt 0) {
        $lines.Add("  -> Deploy as-is: ~$totalAtRisk SP$(if ($totalAtRisk -ne 1) {'s'}) may fail with Msg 8180 (column validation error).")
        $lines.Add('  -> Re-extract with -RefineStubs Y to fix stubs and eliminate all failures.')
    } else {
        $lines.Add('  -> Blind-stub DBs detected but no Phase3 objects reference them directly.')
        $lines.Add('  -> Low compilation risk.')
    }
    $lines.Add($sep)

    $safeName   = $PrimaryDatabase -replace '[\\/:*?"<>|]', '_'
    $reportPath = Join-Path $OutputPath "${safeName}_lost_objects_report.txt"
    $lines | Set-Content -Path $reportPath -Encoding UTF8
    return $reportPath
}

function Get-StubColumnRefs {
    [CmdletBinding()]
    param(
        [array]$AllScripts,
        [string]$BasePath,
        [string]$TargetDb,
        [string[]]$TargetTables
    )
    # Returns hashtable: { 'TABLE_UPPER' => [ordered]@{ col = 'SQL_TYPE' } }

    $result = @{}
    foreach ($t in $TargetTables) {
        $result[$t.ToUpper()] = [ordered]@{}   # case-insensitive keys: TransfAmount and transfamount are the same
    }

    $dbEsc  = [regex]::Escape($TargetDb)
    $dbPat  = "(?:\[$dbEsc\]|$dbEsc)"
    $segAny = '(?:\[[^\]]+\]|[A-Za-z_][A-Za-z0-9_]*)'

    foreach ($script in $AllScripts) {
        $filePath = Join-Path $BasePath $script.file
        if (-not (Test-Path $filePath)) { continue }
        $body = [System.IO.File]::ReadAllText($filePath)

        foreach ($tbl in $TargetTables) {
            $tblEsc = [regex]::Escape($tbl)
            $tblPat = "(?:\[$tblEsc\]|$tblEsc)"
            # Match 4-part reference with optional alias
            $refPat  = "(?i)$segAny\.$dbPat\.$segAny\.$tblPat\s*(?:AS\s+)?([A-Za-z_][A-Za-z0-9_]*)?"
            $refHits = [regex]::Matches($body, $refPat)

            foreach ($hit in $refHits) {
                $alias = $hit.Groups[1].Value.Trim()
                if ($alias -and $alias -notmatch '(?i)^(WHERE|ON|SET|JOIN|LEFT|RIGHT|INNER|OUTER|CROSS|SELECT|INSERT|UPDATE|DELETE|WITH|GO|AS)$') {
                    $colPat  = "(?i)\b$([regex]::Escape($alias))\.([A-Za-z_][A-Za-z0-9_]*)"
                    $colHits = [regex]::Matches($body, $colPat)
                    foreach ($ch in $colHits) {
                        $col = $ch.Groups[1].Value
                        if ($col -ne '*') {
                            if (-not $result[$tbl.ToUpper()].Contains($col)) {
                                $result[$tbl.ToUpper()][$col] = 'NVARCHAR(255)'
                            }
                        }
                    }
                }
            }

            # Bare agg and GROUP BY scans only run when this script actually references $tbl
            if ($refHits.Count -gt 0) {
                # Determine if any other target table is also referenced in this script.
                # When multiple target tables appear, bare column names are ambiguous --
                # we cannot safely determine which table they belong to.
                $multiTable = $false
                foreach ($otherTbl in $TargetTables) {
                    if ($otherTbl.ToUpper() -eq $tbl.ToUpper()) { continue }
                    $oEsc = [regex]::Escape($otherTbl)
                    $oPat = "(?:\[$oEsc\]|$oEsc)"
                    if ([regex]::IsMatch($body, "(?i)$segAny\.$dbPat\.$segAny\.$oPat")) {
                        $multiTable = $true
                        break
                    }
                }

                # Agg scan: bare columns in SUM/AVG/MIN/MAX -> DECIMAL(18,2)
                # Multi-table scripts: only upgrade columns already captured by alias scan
                # (prevents adding Senders' columns to Transfers stub and vice versa)
                $aggPat  = '(?i)\b(?:SUM|AVG|MIN|MAX)\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)'
                $aggHits = [regex]::Matches($body, $aggPat)
                foreach ($ah in $aggHits) {
                    $col = $ah.Groups[1].Value
                    if ($col -notmatch '(?i)^(DISTINCT|ALL)$') {
                        if (-not $multiTable -or $result[$tbl.ToUpper()].Contains($col)) {
                            $result[$tbl.ToUpper()][$col] = 'DECIMAL(18,2)'
                        }
                    }
                }

                # GROUP BY bare column scan -- only safe for single-table scripts
                if (-not $multiTable) {
                    $grpPat  = '(?i)\bGROUP\s+BY\b([^\n\r;]+)'
                    $grpHits = [regex]::Matches($body, $grpPat)
                    foreach ($gh in $grpHits) {
                        foreach ($item in ($gh.Groups[1].Value -split ',')) {
                            $bare = ($item.Trim() -replace '\s+.*$', '')
                            if ($bare -match '^[A-Za-z_][A-Za-z0-9_]*$' -and
                                $bare -notmatch '(?i)^(ASC|DESC|ROLLUP|CUBE|GROUPING|SETS|WITH)$') {
                                if (-not $result[$tbl.ToUpper()].Contains($bare)) {
                                    $result[$tbl.ToUpper()][$bare] = 'NVARCHAR(255)'
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    $out = @{}
    foreach ($k in $result.Keys) {
        $sorted = [ordered]@{}
        foreach ($col in ($result[$k].Keys | Sort-Object)) { $sorted[$col] = $result[$k][$col] }
        $out[$k] = $sorted
    }
    return $out
}

function Export-MockEnvironmentScript {
    [CmdletBinding()]
    param(
        [string]$ConnectionString,
        [string]$PrimaryDatabase,
        [array]$CrossDbDeps,
        [array]$AllScripts,
        [string]$BasePath,
        [string]$OutputPath,
        [string]$Instance,
        [bool]$IncludeLinkedServers   = $false,
        [string]$LinkedServerPassword = '',
        [hashtable]$BlindStubMap      = $null,
        [bool]$RefineStubs            = $false,
        [bool]$GenerateRepairScript   = $false
    )

    $sep     = "-- $('=' * 97)"
    $dateStr = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $lines   = [System.Collections.Generic.List[string]]::new()

    $lines.Add($sep)
    $lines.Add("-- MOCK ENVIRONMENT SCRIPT: [$PrimaryDatabase]")
    $lines.Add("-- Instance  : $Instance")
    $lines.Add("-- Generated : $dateStr")
    $lines.Add("-- Contents  : Primary DB (full objects) + cross-DB dependencies (E-style stubs)")
    $lines.Add($sep)
    $lines.Add('')
    $lines.Add('-- NOTE: SQL Server may emit "depends on missing object" messages during execution.')
    $lines.Add('-- These are informational only. Stored procedures are created via deferred name')
    $lines.Add('-- resolution regardless of whether referenced objects exist at creation time.')
    $lines.Add('-- All referenced objects are present in this script and will resolve at runtime.')
    $lines.Add('')

    # -- STEP 0: LINKED SERVERS ------------------------------------------
    if ($IncludeLinkedServers) {
        $linkedServerNames = @($CrossDbDeps |
            Where-Object { $_.dependency_source -eq 'linked_server_scan' -and
                           $_.PSObject.Properties['linked_server_name'] -and $_.linked_server_name } |
            ForEach-Object { $_.linked_server_name.ToUpper() } |
            Select-Object -Unique | Sort-Object)

        if ($linkedServerNames.Count -gt 0) {
            $lsPass = if ($LinkedServerPassword) { $LinkedServerPassword } else { 'replace_with_sa_password' }
            $lines.Add("-- $('=' * 60)")
            $lines.Add('-- STEP 0: LINKED SERVERS (loopback to this instance)')
            $lines.Add('-- Each linked server points to @@SERVERNAME so 4-part references')
            $lines.Add('-- resolve against databases deployed in this same mock environment.')
            $lines.Add("-- $('=' * 60)")
            $lines.Add('')
            $lines.Add('USE [master];')
            $lines.Add('GO')
            $lines.Add('')
            foreach ($lsName in $linkedServerNames) {
                $lines.Add("-- [$lsName] -> loopback")
                $lines.Add("IF EXISTS (SELECT 1 FROM sys.servers WHERE name = N'$lsName' AND is_linked = 1)")
                $lines.Add("    EXEC sp_dropserver @server = N'$lsName', @droplogins = 'droplogins';")
                $lines.Add('GO')
                $lines.Add("EXEC sp_addlinkedserver @server=N'$lsName', @srvproduct=N'',")
                $lines.Add("    @provider=N'MSOLEDBSQL19', @datasrc=@@SERVERNAME,")
                $lines.Add("    @provstr=N'TrustServerCertificate=yes;';")
                $lines.Add('GO')
                $lines.Add("EXEC sp_addlinkedsrvlogin @rmtsrvname=N'$lsName', @useself='TRUE';")
                $lines.Add('GO')
                $lines.Add("EXEC sp_serveroption N'$lsName', 'rpc',                 'true';")
                $lines.Add("EXEC sp_serveroption N'$lsName', 'rpc out',             'true';")
                $lines.Add("EXEC sp_serveroption N'$lsName', 'query timeout',       '30';")
                $lines.Add("EXEC sp_serveroption N'$lsName', 'collation compatible','true';")
                $lines.Add('GO')
                $lines.Add("-- lazy schema validation: defers remote column validation to runtime.")
                $lines.Add("-- Msg 15169 may appear on editions that do not support this option - ignored.")
                $lines.Add('BEGIN TRY')
                $lines.Add("    EXEC sp_serveroption N'$lsName', 'lazy schema validation', 'true';")
                $lines.Add('END TRY')
                $lines.Add('BEGIN CATCH')
                $lines.Add("    -- Msg 15169: 'lazy schema validation' not supported on this edition - safely ignored.")
                $lines.Add('END CATCH;')
                $lines.Add('GO')
                $lines.Add('')
            }
        }
    }

    # -- STEP 1: CREATE DATABASES ----------------------------------------
    $lines.Add("-- $('=' * 60)")
    $lines.Add('-- STEP 1: CREATE DATABASES')
    $lines.Add("-- $('=' * 60)")
    $lines.Add('')
    $crossDbNames = @($CrossDbDeps |
        Select-Object -ExpandProperty target_database |
        ForEach-Object { if ($_) { $_.ToUpper() } } |
        Select-Object -Unique |
        Where-Object { $_ -and $_ -ne $PrimaryDatabase.ToUpper() })
    $allDbsToCreate = @($PrimaryDatabase) + $crossDbNames
    foreach ($db in $allDbsToCreate) {
        $lines.Add("IF NOT EXISTS (SELECT 1 FROM sys.databases WHERE name = N'$db')")
        $lines.Add("    CREATE DATABASE [$db];")
        $lines.Add('GO')
        $lines.Add('')
    }

    # -- STEP 2: MOCK STUBS IN CROSS-DB DATABASES ------------------------
    if ($crossDbNames.Count -gt 0) {
        $lines.Add("-- $('=' * 60)")
        $lines.Add('-- STEP 2: MOCK OBJECTS IN CROSS-DB DATABASES (empty stubs)')
        $lines.Add("-- $('=' * 60)")
        $lines.Add('')

        # Group named target objects by database (normalize DB name to uppercase for case-insensitive keying)
        $depsByDb = @{}
        foreach ($dep in $CrossDbDeps) {
            if ($dep.target_object -and $dep.target_object -ne '(linked_server_ref)') {
                $dbKey = $dep.target_database.ToUpper()
                if (-not $depsByDb.ContainsKey($dbKey)) {
                    $depsByDb[$dbKey] = [System.Collections.Generic.List[string]]::new()
                }
                if (-not $depsByDb[$dbKey].Contains($dep.target_object)) {
                    $depsByDb[$dbKey].Add($dep.target_object)
                }
            }
        }

        foreach ($cdb in ($crossDbNames | Sort-Object)) {
            $lines.Add("USE [$cdb];")
            $lines.Add('GO')
            $lines.Add('')

            if ($depsByDb.ContainsKey($cdb) -and $depsByDb[$cdb].Count -gt 0) {
                $refObjNames = @($depsByDb[$cdb] | Sort-Object -Unique)
                $lines.Add("-- [$cdb] - $($refObjNames.Count) mock stub(s)")
                $lines.Add('')
                try {
                    $mockRows    = @(Invoke-FastQuery -ConnectionString $ConnectionString `
                        -Database $cdb -Query (Get-MockObjectsQuery -ObjectNames $refObjNames))
                    $allTblCols  = @(Invoke-FastQuery -ConnectionString $ConnectionString `
                        -Database $cdb -Query (Get-TableColumnsQuery))
                    $allViewCols = @(Invoke-FastQuery -ConnectionString $ConnectionString `
                        -Database $cdb -Query (Get-ViewColumnsQuery))
                    $allProgSigs = @(Invoke-FastQuery -ConnectionString $ConnectionString `
                        -Database $cdb -Query (Get-ProgrammableObjectsSignatureQuery))

                    # Build object_id lookup maps
                    $tblColMap  = @{}
                    foreach ($c in $allTblCols) {
                        $k = [string]$c.object_id
                        if (-not $tblColMap.ContainsKey($k)) { $tblColMap[$k] = [System.Collections.Generic.List[object]]::new() }
                        $tblColMap[$k].Add($c)
                    }
                    $viewColMap = @{}
                    foreach ($c in $allViewCols) {
                        $k = [string]$c.object_id
                        if (-not $viewColMap.ContainsKey($k)) { $viewColMap[$k] = [System.Collections.Generic.List[object]]::new() }
                        $viewColMap[$k].Add($c)
                    }
                    $progSigMap = @{}
                    foreach ($o in $allProgSigs) { $progSigMap[[string]$o.object_id] = $o }

                    foreach ($row in $mockRows) {
                        $schm = $row.schema_name
                        $name = $row.object_name
                        $type = $row.object_type.Trim()
                        $oid  = [string]$row.object_id

                        $lines.Add("-- [$schm].[$name] (type: $type)")
                        switch ($type) {
                            'U' {
                                $cols = if ($tblColMap.ContainsKey($oid)) { @($tblColMap[$oid]) } else { @() }
                                $ddl  = New-TableDDLNoConstraints -SchemaName $schm -TableName $name -Columns $cols
                                $lines.Add("IF OBJECT_ID(N'[$schm].[$name]') IS NULL")
                                $lines.Add($ddl.TrimEnd())
                                $lines.Add('GO')
                                $lines.Add('')
                            }
                            'V' {
                                $cols = if ($viewColMap.ContainsKey($oid)) { @($viewColMap[$oid]) } else { @() }
                                $ddl  = New-EmptyView -SchemaName $schm -ObjectName $name -Columns $cols
                                $lines.Add("IF OBJECT_ID(N'[$schm].[$name]', 'V') IS NULL")
                                $lines.Add("    EXEC('CREATE VIEW [$schm].[$name] AS SELECT NULL AS [_mock];');")
                                $lines.Add('GO')
                                $lines.Add(($ddl -replace 'CREATE VIEW', 'ALTER VIEW').TrimEnd())
                                $lines.Add('GO')
                                $lines.Add('')
                            }
                            'P' {
                                $sig    = $progSigMap[$oid]
                                $params = if ($sig -and $sig.Parameters) { $sig.Parameters } else { '' }
                                $ddl    = New-EmptyStoredProcedure -SchemaName $schm -ObjectName $name -Parameters $params
                                $lines.Add("IF OBJECT_ID(N'[$schm].[$name]', 'P') IS NULL")
                                $lines.Add("    EXEC('CREATE PROCEDURE [$schm].[$name] AS BEGIN RETURN 0; END');")
                                $lines.Add('GO')
                                $lines.Add(($ddl -replace 'CREATE PROCEDURE', 'ALTER PROCEDURE').TrimEnd())
                                $lines.Add('GO')
                                $lines.Add('')
                            }
                            'FN' {
                                $sig    = $progSigMap[$oid]
                                $params = if ($sig -and $sig.Parameters) { $sig.Parameters } else { '' }
                                $ret    = if ($sig -and $sig.ReturnType)  { $sig.ReturnType  } else { 'INT' }
                                $ddl    = New-EmptyScalarFunction -SchemaName $schm -ObjectName $name -Parameters $params -ReturnType $ret
                                $lines.Add("IF OBJECT_ID(N'[$schm].[$name]', 'FN') IS NULL")
                                $lines.Add("    EXEC('CREATE FUNCTION [$schm].[$name]() RETURNS INT AS BEGIN RETURN 0; END');")
                                $lines.Add('GO')
                                $lines.Add(($ddl -replace 'CREATE FUNCTION', 'ALTER FUNCTION').TrimEnd())
                                $lines.Add('GO')
                                $lines.Add('')
                            }
                            default {
                                $sig    = $progSigMap[$oid]
                                $params = if ($sig -and $sig.Parameters) { $sig.Parameters } else { '' }
                                $ddl    = New-EmptyTableFunction -SchemaName $schm -ObjectName $name -Parameters $params
                                $lines.Add("IF OBJECT_ID(N'[$schm].[$name]') IS NULL")
                                $lines.Add("    EXEC('CREATE FUNCTION [$schm].[$name]() RETURNS TABLE AS RETURN SELECT 1 AS _col;');")
                                $lines.Add('GO')
                                $lines.Add(($ddl -replace 'CREATE FUNCTION', 'ALTER FUNCTION').TrimEnd())
                                $lines.Add('GO')
                                $lines.Add('')
                            }
                        }
                    }
                    $foundNames = @($mockRows | ForEach-Object { $_.object_name })
                    foreach ($missing in ($refObjNames | Where-Object { $foundNames -notcontains $_ })) {
                        $lines.Add("-- WARNING: Object '$missing' not found in [$cdb] - manual stub may be needed")
                    }
                } catch {
                    $lines.Add("-- ERROR querying [$cdb]: $($_.Exception.Message.Split([char]10)[0].TrimEnd([char]13))")

                    # Resolve column map: prefer pre-built BlindStubMap, fall back to inline scan
                    $colMap = @{}
                    if ($BlindStubMap -and $BlindStubMap.ContainsKey($cdb.ToUpper())) {
                        $lines.Add("-- Stub columns sourced from pre-extraction availability check.")
                        foreach ($k in $BlindStubMap[$cdb.ToUpper()].Keys) {
                            $colMap[$k.ToUpper()] = $BlindStubMap[$cdb.ToUpper()][$k]
                        }
                    } elseif ($RefineStubs -and $AllScripts.Count -gt 0) {
                        $lines.Add("-- Scanning SP bodies for column references to enrich stubs...")
                        $colMap = Get-StubColumnRefs -AllScripts $AllScripts -BasePath $BasePath `
                                                      -TargetDb $cdb -TargetTables $refObjNames
                    } else {
                        $lines.Add("-- Schema unavailable - generating minimal blind stubs (tables) for compilation.")
                    }
                    $lines.Add('')

                    foreach ($stubName in $refObjNames) {
                        $cols = if ($colMap.ContainsKey($stubName.ToUpper())) { $colMap[$stubName.ToUpper()] } else { @{} }
                        $lines.Add("IF OBJECT_ID(N'[dbo].[$stubName]') IS NULL")
                        if ($cols.Count -gt 0) {
                            $colDefs = ($cols.Keys | ForEach-Object { "    [$_] $($cols[$_])" }) -join ",`n"
                            $lines.Add("    CREATE TABLE [dbo].[$stubName] (`n$colDefs`n);")
                        } else {
                            $lines.Add("    CREATE TABLE [dbo].[$stubName] ([_stub_col] BIT);")
                        }
                        $lines.Add('GO')
                        $lines.Add('')
                    }
                }
            } else {
                $lines.Add("-- [$cdb] - referenced via linked server (specific objects unknown)")
                $lines.Add("-- Review the dependency analysis report for required objects")
                $lines.Add('')
            }
        }
    }

    # -- STEPS 3-5: PRIMARY DATABASE PHASES ------------------------------
    $phaseOrder = @(
        @{ Key = 'Phase1_Structure';    Label = 'STEP 3: PRIMARY DATABASE - STRUCTURE (Phase 1)' }
        @{ Key = 'Phase2_Constraints';  Label = 'STEP 4: PRIMARY DATABASE - CONSTRAINTS (Phase 2)' }
        @{ Key = 'Phase3_Programmable'; Label = 'STEP 5: PRIMARY DATABASE - PROGRAMMABLE OBJECTS (Phase 3)' }
    )

    foreach ($phaseEntry in $phaseOrder) {
        $phaseKey     = $phaseEntry.Key
        $phaseLabel   = $phaseEntry.Label
        $phaseScripts = @($AllScripts |
            Where-Object { $_.phase -eq $phaseKey -and $_.database -eq $PrimaryDatabase } |
            Sort-Object file)

        if ($phaseScripts.Count -eq 0) { continue }

        $lines.Add("-- $('=' * 60)")
        $lines.Add("-- $phaseLabel")
        $lines.Add("-- $('=' * 60)")
        $lines.Add('')
        $lines.Add("USE [$PrimaryDatabase];")
        $lines.Add('GO')
        $lines.Add('')

        $emittedObjects = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        foreach ($s in $phaseScripts) {
            # Skip duplicate object definitions (same schema.name extracted more than once)
            if ($s.object_name -and -not $emittedObjects.Add($s.object_name)) { continue }

            # AllScripts[].file is relative to BasePath with forward slashes
            $filePath = Join-Path $BasePath ($s.file -replace '/', '\')
            if (Test-Path -LiteralPath $filePath) {
                $content = Get-Content -LiteralPath $filePath -Raw -Encoding UTF8
                # Strip the USE [db] GO header added by Format-FileContent
                $content = $content -replace '(?i)^USE\s+\[[^\]]+\]\s*\r?\nGO\s*\r?\n', ''
                $lines.Add("-- [$($s.object_type)] $($s.object_name)")
                $lines.Add($content.TrimEnd())
                # Script content already ends with GO; just add blank separator
                $lines.Add('')
            }
        }
    }

    $lines.Add($sep)
    $lines.Add("-- END OF MOCK ENVIRONMENT SCRIPT: [$PrimaryDatabase]")
    $lines.Add($sep)

    $outFile   = Join-Path $OutputPath "${PrimaryDatabase}_mock_environment.sql"
    $utf8NoBom = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllLines($outFile, $lines, $utf8NoBom)

    if ($GenerateRepairScript) {
        Export-StubRepairScript -CrossDbDeps $CrossDbDeps -AllScripts $AllScripts `
                                 -BasePath $BasePath -OutputPath $OutputPath `
                                 -PrimaryDatabase $PrimaryDatabase -BlindStubMap $BlindStubMap
    }

    return $outFile
}

function Export-StubRepairScript {
    [CmdletBinding()]
    param(
        [array]$CrossDbDeps,
        [array]$AllScripts,
        [string]$BasePath,
        [string]$OutputPath,
        [string]$PrimaryDatabase,
        [hashtable]$BlindStubMap = $null
    )

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('-- STUB REPAIR SCRIPT')
    $lines.Add('-- Adds inferred columns to blind-stub tables and re-creates affected SPs.')
    $lines.Add('-- Run this against an existing mock deployment to fix Msg 8180 SP compile failures.')
    $lines.Add('')

    # Identify blind-stub databases from linked-server scan deps
    $blindDbs = @($CrossDbDeps |
        Where-Object { $_.dependency_source -eq 'linked_server_scan' } |
        ForEach-Object { $_.target_database.ToUpper() } |
        Select-Object -Unique | Sort-Object)

    foreach ($bdb in $blindDbs) {
        $tables = @($CrossDbDeps |
            Where-Object { $_.target_database.ToUpper() -eq $bdb -and $_.target_object -ne '(linked_server_ref)' } |
            ForEach-Object { $_.target_object } | Select-Object -Unique | Sort-Object)

        if ($tables.Count -eq 0) { continue }

        # Prefer pre-built BlindStubMap; fall back to inline scan
        $colMap = @{}
        if ($BlindStubMap -and $BlindStubMap.ContainsKey($bdb)) {
            foreach ($k in $BlindStubMap[$bdb].Keys) {
                $colMap[$k.ToUpper()] = $BlindStubMap[$bdb][$k]
            }
        } else {
            $colMap = Get-StubColumnRefs -AllScripts $AllScripts -BasePath $BasePath `
                                          -TargetDb $bdb -TargetTables $tables
        }

        if ($colMap.Count -eq 0) { continue }

        $lines.Add("-- [$bdb] stub column additions")
        $lines.Add("USE [$bdb];")
        $lines.Add('GO')
        foreach ($tbl in ($colMap.Keys | Sort-Object)) {
            foreach ($col in $colMap[$tbl].Keys) {
                $lines.Add("IF COL_LENGTH('[dbo].[$tbl]', '$col') IS NULL")
                $lines.Add("    ALTER TABLE [dbo].[$tbl] ADD [$col] $($colMap[$tbl][$col]);")
            }
        }
        $lines.Add('GO')
        $lines.Add('')
    }

    # Re-create affected SPs
    $affectedSps = @($CrossDbDeps |
        Where-Object { $_.dependency_source -eq 'linked_server_scan' } |
        ForEach-Object { $_.referencing_object } | Select-Object -Unique | Sort-Object)

    if ($affectedSps.Count -gt 0) {
        $lines.Add("-- Re-create SPs affected by stub column changes")
        $lines.Add("USE [$PrimaryDatabase];")
        $lines.Add('GO')
        foreach ($spName in $affectedSps) {
            $spScript = $AllScripts | Where-Object {
                $_.object_name -like "*.$spName" -and $_.object_type -eq 'STORED_PROCEDURE'
            } | Select-Object -First 1
            if ($spScript) {
                $filePath = Join-Path $BasePath $spScript.file
                if (Test-Path $filePath) {
                    $ddl = [System.IO.File]::ReadAllText($filePath)
                    $lines.Add("IF OBJECT_ID(N'[dbo].[$spName]', 'P') IS NOT NULL DROP PROCEDURE [dbo].[$spName];")
                    $lines.Add('GO')
                    $lines.Add($ddl.TrimEnd())
                    $lines.Add('GO')
                    $lines.Add('')
                }
            }
        }
    }

    $safeName   = $PrimaryDatabase -replace '[\\/:*?"<>|]', '_'
    $repairPath = Join-Path $OutputPath "${safeName}_stub_repair.sql"
    $utf8NoBom  = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllLines($repairPath, $lines, $utf8NoBom)
    return $repairPath
}

#endregion

Export-ModuleMember -Function *
