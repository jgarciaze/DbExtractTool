#Requires -Version 5.1
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
# ============================================================
# SqlExtractPhased.psm1
# Phase-specific DDL generators and phased extraction core
# for three-phase deployment output (Structure, Constraints,
# Programmable). Used by DBobjectExtract.ps1.
# ============================================================

Import-Module "$PSScriptRoot\SqlExtractCore.psm1" -Force

#region ============ Phase DDL Generators ============

# Phase 1: Table with columns + identity only, NO constraints
function New-TableDDLNoConstraints {
    [CmdletBinding()]
    param(
        [string]$SchemaName,
        [string]$TableName,
        [array]$Columns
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
            # NO default constraints, NO PK/UQ/CK in Phase 1
            $colDefs += "    [$($c.ColumnName)] $dt$ident$null_"
        }
    }

    $body = $colDefs -join ",`n"

    return @"
CREATE TABLE [$SchemaName].[$TableName]
(
$body
);
"@
}

# Phase 2 constraint DDL generators
function New-PrimaryKeyDDL {
    [CmdletBinding()]
    param(
        [string]$SchemaName,
        [string]$TableName,
        [string]$ConstraintName,
        [string]$KeyColumns,
        [string]$IndexType
    )

    $idxType = if ($IndexType -eq 'NONCLUSTERED') { 'NONCLUSTERED ' } else { 'CLUSTERED ' }
    return @"
ALTER TABLE [$SchemaName].[$TableName]
    ADD CONSTRAINT [$ConstraintName] PRIMARY KEY ${idxType}($KeyColumns);
"@
}

function New-UniqueConstraintDDL {
    [CmdletBinding()]
    param(
        [string]$SchemaName,
        [string]$TableName,
        [string]$ConstraintName,
        [string]$KeyColumns,
        [string]$IndexType
    )

    $idxType = if ($IndexType -eq 'NONCLUSTERED') { 'NONCLUSTERED ' } else { 'CLUSTERED ' }
    return @"
ALTER TABLE [$SchemaName].[$TableName]
    ADD CONSTRAINT [$ConstraintName] UNIQUE ${idxType}($KeyColumns);
"@
}

function New-CheckConstraintDDL {
    [CmdletBinding()]
    param(
        [string]$SchemaName,
        [string]$TableName,
        [string]$ConstraintName,
        [string]$Definition
    )

    return @"
ALTER TABLE [$SchemaName].[$TableName]
    ADD CONSTRAINT [$ConstraintName] CHECK $Definition;
"@
}

function New-DefaultConstraintDDL {
    [CmdletBinding()]
    param(
        [string]$SchemaName,
        [string]$TableName,
        [string]$ConstraintName,
        [string]$ColumnName,
        [string]$Definition
    )

    return @"
ALTER TABLE [$SchemaName].[$TableName]
    ADD CONSTRAINT [$ConstraintName] DEFAULT $Definition FOR [$ColumnName];
"@
}

function New-IndexDDL {
    [CmdletBinding()]
    param(
        [string]$SchemaName,
        [string]$TableName,
        $Index
    )

    # Columnstore indexes: no key columns, no INCLUDE
    if ($Index.IndexType -match 'COLUMNSTORE') {
        $ddl = "CREATE $($Index.IndexType) INDEX [$($Index.IndexName)]`n    ON [$SchemaName].[$TableName];"
        return $ddl
    }

    $unique = if ($Index.is_unique) { 'UNIQUE ' } else { '' }
    $idxType = if ($Index.IndexType -eq 'CLUSTERED') { 'CLUSTERED ' } else { 'NONCLUSTERED ' }
    $ddl = "CREATE ${unique}${idxType}INDEX [$($Index.IndexName)]`n    ON [$SchemaName].[$TableName] ($($Index.KeyColumns))"
    if ($Index.IncludedColumns) {
        $ddl += "`n    INCLUDE ($($Index.IncludedColumns))"
    }
    if ($Index.FilterDefinition) {
        $ddl += "`n    WHERE $($Index.FilterDefinition)"
    }
    $ddl += ";"
    return $ddl
}

#endregion

#region ============ Phase File Writing ============

function Write-PhasedObjectFile {
    [CmdletBinding()]
    param(
        [string]$BasePath,
        [string]$Phase,
        [string]$DbName,
        [string]$Subfolder,
        [int]$Sequence,
        [string]$SchemaName,
        [string]$ObjectName,
        [string]$DDL,
        [hashtable]$FolderCache
    )

    $folderKey = "$Phase\$DbName\$Subfolder"
    if (-not $FolderCache.ContainsKey($folderKey)) {
        $dir = Join-Path $BasePath (Join-Path $Phase (Join-Path $DbName $Subfolder))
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

    # Return relative path for manifest
    return "$Phase/$DbName/$Subfolder/$fileName"
}

#endregion

#region ============ Phased Database Extraction Core ============

function Invoke-PhasedDatabaseExtraction {
    [CmdletBinding()]
    param(
        [string]$DbName,
        [string]$ConnectionString,
        [string]$BasePath,
        [hashtable]$Config
    )

    $startTime = Get-Date
    $stats = @{
        Phase1 = @{}
        Phase2 = @{}
        Phase3 = @{}
    }
    $allScripts = @()
    $folderCache = @{}
    $objectCounts = @{}
    $p1Seq = 0
    $p2Seq = 0
    $p3Seq = 0

    try {
        # ============ PHASE 1: Structure ============
        $p1Seq = 0

        # Schemas
        $schemas = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-SchemaQuery))
        if ($schemas -and $schemas.Count -gt 0) {
            $stats.Phase1['Schemas'] = $schemas.Count
            $objectCounts['schemas'] = $schemas.Count
            foreach ($s in ($schemas | Sort-Object -Property SchemaName)) {
                $p1Seq++
                $ddl = New-SchemaDDL -SchemaName $s.SchemaName
                $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase1_Structure' -DbName $DbName -Subfolder 'Schemas' -Sequence $p1Seq -SchemaName $s.SchemaName -ObjectName '' -DDL $ddl -FolderCache $folderCache
                $allScripts += [PSCustomObject]@{ phase = 'Phase1_Structure'; database = $DbName; file = $relPath; object_type = 'SCHEMA'; object_name = "$($s.SchemaName)" }
            }
        }

        # User-Defined Types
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

            $stats.Phase1['Types'] = $types.Count
            $objectCounts['types'] = $types.Count
            foreach ($t in ($types | Sort-Object -Property { "$($_.SchemaName).$($_.TypeName)" })) {
                $p1Seq++
                if ($t.is_table_type) {
                    $cols = $ttColMap[[string]$t.user_type_id]
                    $ddl = New-TableTypeDDL -TypeRow $t -Columns $cols
                } else {
                    $ddl = New-ScalarTypeDDL -TypeRow $t
                }
                $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase1_Structure' -DbName $DbName -Subfolder 'Types' -Sequence $p1Seq -SchemaName $t.SchemaName -ObjectName $t.TypeName -DDL $ddl -FolderCache $folderCache
                $allScripts += [PSCustomObject]@{ phase = 'Phase1_Structure'; database = $DbName; file = $relPath; object_type = 'TYPE'; object_name = "$($t.SchemaName).$($t.TypeName)" }
            }
        }

        # Tables (bare, no constraints)
        $tables = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-TablesQuery))
        $allColumns = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-TableColumnsQuery))
        $allConstraints = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-TableConstraintsQuery))
        $allFKs = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ForeignKeysQuery))
        $allIndexes = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-IndexesQuery))

        # Build lookup maps
        $colMap = @{}
        if ($allColumns) { foreach ($c in $allColumns) { $key = [string]$c.object_id; if (-not $colMap.ContainsKey($key)) { $colMap[$key] = @() }; $colMap[$key] += $c } }
        $conMap = @{}
        if ($allConstraints) { foreach ($c in $allConstraints) { $key = [string]$c.object_id; if (-not $conMap.ContainsKey($key)) { $conMap[$key] = @() }; $conMap[$key] += $c } }
        $idxMap = @{}
        if ($allIndexes) { foreach ($i in $allIndexes) { $key = [string]$i.object_id; if (-not $idxMap.ContainsKey($key)) { $idxMap[$key] = @() }; $idxMap[$key] += $i } }

        $tableNameToId = @{}
        if ($tables) { foreach ($t in $tables) { $tableNameToId["$($t.SchemaName).$($t.TableName)"] = [string]$t.object_id } }

        if ($tables -and $tables.Count -gt 0) {
            $sortedTableKeys = @(Resolve-TableOrder -Tables $tables -ForeignKeys $allFKs)
            $stats.Phase1['Tables'] = $sortedTableKeys.Count
            $objectCounts['tables'] = $sortedTableKeys.Count

            foreach ($tKey in $sortedTableKeys) {
                $p1Seq++
                $oid = $tableNameToId[$tKey]
                $parts = $tKey.Split('.')
                $sName = $parts[0]
                $tName = $parts[1]
                $cols = $colMap[$oid]
                if (-not $cols) { $cols = @() }

                $ddl = New-TableDDLNoConstraints -SchemaName $sName -TableName $tName -Columns $cols
                $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase1_Structure' -DbName $DbName -Subfolder 'Tables' -Sequence $p1Seq -SchemaName $sName -ObjectName $tName -DDL $ddl -FolderCache $folderCache
                $allScripts += [PSCustomObject]@{ phase = 'Phase1_Structure'; database = $DbName; file = $relPath; object_type = 'TABLE'; object_name = "$sName.$tName" }
            }
        }

        # ============ PHASE 2: Constraints ============
        $p2Seq = 0

        if ($tables -and $tables.Count -gt 0) {
            # Primary Keys
            $pkCount = 0
            foreach ($tKey in $sortedTableKeys) {
                $oid = $tableNameToId[$tKey]
                $cons = $conMap[$oid]
                if (-not $cons) { continue }
                $pks = $cons | Where-Object { $_.ConstraintType -eq 'PK' }
                $parts = $tKey.Split('.')
                foreach ($pk in $pks) {
                    $p2Seq++; $pkCount++
                    $ddl = New-PrimaryKeyDDL -SchemaName $parts[0] -TableName $parts[1] -ConstraintName $pk.ConstraintName -KeyColumns $pk.KeyColumns -IndexType $pk.IndexType
                    $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase2_Constraints' -DbName $DbName -Subfolder 'PrimaryKeys' -Sequence $p2Seq -SchemaName $parts[0] -ObjectName $pk.ConstraintName -DDL $ddl -FolderCache $folderCache
                    $allScripts += [PSCustomObject]@{ phase = 'Phase2_Constraints'; database = $DbName; file = $relPath; object_type = 'PRIMARY_KEY'; object_name = "$($parts[0]).$($pk.ConstraintName)" }
                }
            }
            if ($pkCount -gt 0) { $stats.Phase2['PrimaryKeys'] = $pkCount; $objectCounts['primary_keys'] = $pkCount }

            # Unique Constraints
            $uqCount = 0
            foreach ($tKey in $sortedTableKeys) {
                $oid = $tableNameToId[$tKey]
                $cons = $conMap[$oid]
                if (-not $cons) { continue }
                $uqs = $cons | Where-Object { $_.ConstraintType -eq 'UQ' }
                $parts = $tKey.Split('.')
                foreach ($uq in $uqs) {
                    $p2Seq++; $uqCount++
                    $ddl = New-UniqueConstraintDDL -SchemaName $parts[0] -TableName $parts[1] -ConstraintName $uq.ConstraintName -KeyColumns $uq.KeyColumns -IndexType $uq.IndexType
                    $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase2_Constraints' -DbName $DbName -Subfolder 'UniqueConstraints' -Sequence $p2Seq -SchemaName $parts[0] -ObjectName $uq.ConstraintName -DDL $ddl -FolderCache $folderCache
                    $allScripts += [PSCustomObject]@{ phase = 'Phase2_Constraints'; database = $DbName; file = $relPath; object_type = 'UNIQUE_CONSTRAINT'; object_name = "$($parts[0]).$($uq.ConstraintName)" }
                }
            }
            if ($uqCount -gt 0) { $stats.Phase2['UniqueConstraints'] = $uqCount; $objectCounts['unique_constraints'] = $uqCount }

            # Default Constraints (from column metadata)
            $defCount = 0
            foreach ($tKey in $sortedTableKeys) {
                $oid = $tableNameToId[$tKey]
                $cols = $colMap[$oid]
                if (-not $cols) { continue }
                $parts = $tKey.Split('.')
                $defsInTable = $cols | Where-Object { $_.default_name -and $_.default_definition }
                foreach ($col in $defsInTable) {
                    $p2Seq++; $defCount++
                    $ddl = New-DefaultConstraintDDL -SchemaName $parts[0] -TableName $parts[1] -ConstraintName $col.default_name -ColumnName $col.ColumnName -Definition $col.default_definition
                    $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase2_Constraints' -DbName $DbName -Subfolder 'DefaultConstraints' -Sequence $p2Seq -SchemaName $parts[0] -ObjectName $col.default_name -DDL $ddl -FolderCache $folderCache
                    $allScripts += [PSCustomObject]@{ phase = 'Phase2_Constraints'; database = $DbName; file = $relPath; object_type = 'DEFAULT_CONSTRAINT'; object_name = "$($parts[0]).$($col.default_name)" }
                }
            }
            if ($defCount -gt 0) { $stats.Phase2['DefaultConstraints'] = $defCount; $objectCounts['default_constraints'] = $defCount }

            # Check Constraints
            $ckCount = 0
            foreach ($tKey in $sortedTableKeys) {
                $oid = $tableNameToId[$tKey]
                $cons = $conMap[$oid]
                if (-not $cons) { continue }
                $cks = $cons | Where-Object { $_.ConstraintType -eq 'CK' }
                $parts = $tKey.Split('.')
                foreach ($ck in $cks) {
                    $p2Seq++; $ckCount++
                    $ddl = New-CheckConstraintDDL -SchemaName $parts[0] -TableName $parts[1] -ConstraintName $ck.ConstraintName -Definition $ck.KeyColumns
                    $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase2_Constraints' -DbName $DbName -Subfolder 'CheckConstraints' -Sequence $p2Seq -SchemaName $parts[0] -ObjectName $ck.ConstraintName -DDL $ddl -FolderCache $folderCache
                    $allScripts += [PSCustomObject]@{ phase = 'Phase2_Constraints'; database = $DbName; file = $relPath; object_type = 'CHECK_CONSTRAINT'; object_name = "$($parts[0]).$($ck.ConstraintName)" }
                }
            }
            if ($ckCount -gt 0) { $stats.Phase2['CheckConstraints'] = $ckCount; $objectCounts['check_constraints'] = $ckCount }

            # Indexes
            $idxCount = 0
            foreach ($tKey in $sortedTableKeys) {
                $oid = $tableNameToId[$tKey]
                $idxs = $idxMap[$oid]
                if (-not $idxs) { continue }
                $parts = $tKey.Split('.')
                foreach ($idx in $idxs) {
                    $p2Seq++; $idxCount++
                    $ddl = New-IndexDDL -SchemaName $parts[0] -TableName $parts[1] -Index $idx
                    $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase2_Constraints' -DbName $DbName -Subfolder 'Indexes' -Sequence $p2Seq -SchemaName $parts[0] -ObjectName $idx.IndexName -DDL $ddl -FolderCache $folderCache
                    $allScripts += [PSCustomObject]@{ phase = 'Phase2_Constraints'; database = $DbName; file = $relPath; object_type = 'INDEX'; object_name = "$($parts[0]).$($idx.IndexName)" }
                }
            }
            if ($idxCount -gt 0) { $stats.Phase2['Indexes'] = $idxCount; $objectCounts['indexes'] = $idxCount }

            # Foreign Keys (last in Phase 2)
            if ($allFKs -and $allFKs.Count -gt 0) {
                $tableSequenceMap = @{}
                $tSeq = 0
                foreach ($tKey in $sortedTableKeys) { $tSeq++; $tableSequenceMap[$tKey] = $tSeq }

                $sortedFKs = @($allFKs | Sort-Object -Property {
                    $key = "$($_.ChildSchema).$($_.ChildTable)"
                    if ($tableSequenceMap.ContainsKey($key)) { $tableSequenceMap[$key] } else { 99999 }
                }, FKName)

                $stats.Phase2['ForeignKeys'] = $sortedFKs.Count
                $objectCounts['foreign_keys'] = $sortedFKs.Count
                foreach ($fk in $sortedFKs) {
                    $p2Seq++
                    $ddl = New-ForeignKeyDDL -FK $fk
                    $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase2_Constraints' -DbName $DbName -Subfolder 'ForeignKeys' -Sequence $p2Seq -SchemaName $fk.ChildSchema -ObjectName $fk.FKName -DDL $ddl -FolderCache $folderCache
                    $allScripts += [PSCustomObject]@{ phase = 'Phase2_Constraints'; database = $DbName; file = $relPath; object_type = 'FOREIGN_KEY'; object_name = "$($fk.ChildSchema).$($fk.FKName)" }
                }
            }
        }

        # ============ PHASE 3: Programmable Objects ============
        $p3Seq = 0
        $isFullBody = ($Config.ObjectBody -eq 'F')

        if ($isFullBody) {
            $progObjects = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ProgrammableObjectsFullQuery))
        } else {
            $progObjects = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ProgrammableObjectsSignatureQuery))
        }

        $deps = @(Invoke-FastQuery -ConnectionString $ConnectionString -Database $DbName -Query (Get-ObjectDependenciesQuery))
        if (-not $deps) { $deps = @() }
        if (-not $progObjects) { $progObjects = @() }

        $progMap = @{}
        foreach ($o in $progObjects) {
            $progMap["$($o.SchemaName).$($o.ObjectName)"] = $o
        }

        # Query view columns for stub generation
        $viewColMap = @{}
        if (-not $isFullBody) {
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
        $viewOrder = @(Resolve-ProgrammableObjectOrder -Objects $progObjects -Dependencies $deps -TypeFilter @('V'))
        if ($viewOrder -and $viewOrder.Count -gt 0) {
            $stats.Phase3['Views'] = $viewOrder.Count
            $objectCounts['views'] = $viewOrder.Count
            foreach ($key in $viewOrder) {
                $obj = $progMap[$key]
                if (-not $obj) { continue }
                $p3Seq++
                if ($isFullBody) { $ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName }
                else {
                    $cols = $viewColMap[[string]$obj.object_id]
                    $ddl = New-EmptyView -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -Columns $cols
                }
                $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase3_Programmable' -DbName $DbName -Subfolder 'Views' -Sequence $p3Seq -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -DDL $ddl -FolderCache $folderCache
                $allScripts += [PSCustomObject]@{ phase = 'Phase3_Programmable'; database = $DbName; file = $relPath; object_type = 'VIEW'; object_name = "$($obj.SchemaName).$($obj.ObjectName)" }
            }
        }

        # Functions
        $fnTypes = @('FN', 'IF', 'TF')
        $fnOrder = @(Resolve-ProgrammableObjectOrder -Objects $progObjects -Dependencies $deps -TypeFilter $fnTypes)
        if ($fnOrder -and $fnOrder.Count -gt 0) {
            $stats.Phase3['Functions'] = $fnOrder.Count
            $objectCounts['functions'] = $fnOrder.Count
            foreach ($key in $fnOrder) {
                $obj = $progMap[$key]
                if (-not $obj) { continue }
                $p3Seq++
                if ($isFullBody) {
                    $ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName
                } else {
                    $ot = $obj.ObjectType.Trim()
                    $ddl = switch ($ot) {
                        'FN' { New-EmptyScalarFunction -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -Parameters $obj.Parameters -ReturnType $obj.ReturnType }
                        default { New-EmptyTableFunction -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -Parameters $obj.Parameters }
                    }
                }
                $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase3_Programmable' -DbName $DbName -Subfolder 'Functions' -Sequence $p3Seq -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -DDL $ddl -FolderCache $folderCache
                $allScripts += [PSCustomObject]@{ phase = 'Phase3_Programmable'; database = $DbName; file = $relPath; object_type = 'FUNCTION'; object_name = "$($obj.SchemaName).$($obj.ObjectName)" }
            }
        }

        # Stored Procedures
        $spOrder = @(Resolve-ProgrammableObjectOrder -Objects $progObjects -Dependencies $deps -TypeFilter @('P'))
        if ($spOrder -and $spOrder.Count -gt 0) {
            $stats.Phase3['StoredProcedures'] = $spOrder.Count
            $objectCounts['stored_procedures'] = $spOrder.Count
            foreach ($key in $spOrder) {
                $obj = $progMap[$key]
                if (-not $obj) { continue }
                $p3Seq++
                if ($isFullBody) { $ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName }
                else { $ddl = New-EmptyStoredProcedure -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -Parameters $obj.Parameters }
                $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase3_Programmable' -DbName $DbName -Subfolder 'StoredProcedures' -Sequence $p3Seq -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -DDL $ddl -FolderCache $folderCache
                $allScripts += [PSCustomObject]@{ phase = 'Phase3_Programmable'; database = $DbName; file = $relPath; object_type = 'STORED_PROCEDURE'; object_name = "$($obj.SchemaName).$($obj.ObjectName)" }
            }
        }

        # Triggers
        $triggers = @($progObjects | Where-Object { $_.ObjectType.Trim() -eq 'TR' } | Sort-Object -Property { "$($_.SchemaName).$($_.ObjectName)" })
        if ($triggers -and $triggers.Count -gt 0) {
            $stats.Phase3['Triggers'] = $triggers.Count
            $objectCounts['triggers'] = $triggers.Count
            foreach ($obj in $triggers) {
                $p3Seq++
                if ($isFullBody) { $ddl = Repair-ObjectDefinitionName -Definition $obj.Definition -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName }
                else { $ddl = New-EmptyTrigger -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -ParentObject $obj.ParentObject }
                $relPath = Write-PhasedObjectFile -BasePath $BasePath -Phase 'Phase3_Programmable' -DbName $DbName -Subfolder 'Triggers' -Sequence $p3Seq -SchemaName $obj.SchemaName -ObjectName $obj.ObjectName -DDL $ddl -FolderCache $folderCache
                $allScripts += [PSCustomObject]@{ phase = 'Phase3_Programmable'; database = $DbName; file = $relPath; object_type = 'TRIGGER'; object_name = "$($obj.SchemaName).$($obj.ObjectName)" }
            }
        }

        $totalObjects = $p1Seq + $p2Seq + $p3Seq
        $duration = (Get-Date) - $startTime
        return [PSCustomObject]@{
            Database     = $DbName
            ObjectCount  = $totalObjects
            Duration     = [math]::Round($duration.TotalSeconds, 2)
            Success      = $true
            Stats        = $stats
            Scripts      = $allScripts
            ObjectCounts = $objectCounts
            Message      = 'Success'
        }
    }
    catch {
        $totalObjects = $p1Seq + $p2Seq + $p3Seq
        return [PSCustomObject]@{
            Database     = $DbName
            ObjectCount  = $totalObjects
            Duration     = [math]::Round(((Get-Date) - $startTime).TotalSeconds, 2)
            Success      = $false
            Stats        = $stats
            Scripts      = $allScripts
            ObjectCounts = $objectCounts
            Message      = $_.Exception.Message
        }
    }
}

#endregion

Export-ModuleMember -Function *
