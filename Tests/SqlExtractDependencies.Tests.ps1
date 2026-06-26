#Requires -Version 5.1

<#
.SYNOPSIS
    Unit tests for SqlExtractDependencies.psm1 — pure logic + file I/O functions.
    File I/O tests use Pester's TestDrive: PSDrive (temporary folder, auto-cleaned).
    Requires Pester 5.x.
#>

BeforeAll {
    # Import Dependencies/Phased first (their psm1 bodies reimport SqlExtractCore internally).
    # Importing SqlExtractCore.psd1 last ensures its exported functions stay in session.
    Import-Module (Join-Path $PSScriptRoot '..\Modules\SqlExtractDependencies.psd1') -Force
    Import-Module (Join-Path $PSScriptRoot '..\Modules\SqlExtractPhased.psd1') -Force
    Import-Module (Join-Path $PSScriptRoot '..\Modules\SqlExtractCore.psd1') -Force
}

# ============================================================
Describe 'New-DatabaseDependencyGraph' {
# ============================================================

    It 'Empty deps and databases returns empty adjacency and edges' {
        $graph = New-DatabaseDependencyGraph -CrossDbDeps @() -AllDatabases @()
        $graph | Should -Not -BeNullOrEmpty
        $graph.edges | Should -BeNullOrEmpty
    }

    It 'Returns object with adjacency, edges, and warnings properties' {
        $graph = New-DatabaseDependencyGraph -CrossDbDeps @() -AllDatabases @('AppDB','ReportDB')
        $graph.Keys | Should -Contain 'adjacency'
        $graph.Keys | Should -Contain 'edges'
        $graph.Keys | Should -Contain 'warnings'
    }

    It 'All databases are in the adjacency hashtable' {
        $graph = New-DatabaseDependencyGraph -CrossDbDeps @() -AllDatabases @('AppDB','ReportDB')
        $graph.adjacency.ContainsKey('AppDB')    | Should -BeTrue
        $graph.adjacency.ContainsKey('ReportDB') | Should -BeTrue
    }

    It 'Single A->B dependency: B appears in adjacency[A] or edges' {
        $dep = [PSCustomObject]@{
            source_database    = 'AppDB'
            referencing_schema = 'dbo'
            referencing_object = 'usp_Test'
            referencing_type   = 'P'
            target_database    = 'ReportDB'
            target_schema      = 'dbo'
            target_object      = 'vw_Data'
            dependency_source  = 'sql_expression'
        }
        $graph = New-DatabaseDependencyGraph -CrossDbDeps @($dep) -AllDatabases @('AppDB','ReportDB')
        $graph.edges | Should -Not -BeNullOrEmpty
    }

    It 'Dependency to database not in AllDatabases is recorded as warning' {
        $dep = [PSCustomObject]@{
            source_database    = 'AppDB'
            referencing_schema = 'dbo'
            referencing_object = 'usp_Test'
            referencing_type   = 'P'
            target_database    = 'UnknownDB'
            target_schema      = 'dbo'
            target_object      = 'SomeObject'
            dependency_source  = 'sql_expression'
        }
        $graph = New-DatabaseDependencyGraph -CrossDbDeps @($dep) -AllDatabases @('AppDB')
        $graph.warnings | Should -Not -BeNullOrEmpty
        $graph.warnings[0] | Should -Match 'UnknownDB'
    }

    It 'Multiple deps from same source all recorded' {
        $deps = @(
            [PSCustomObject]@{
                source_database='A'; referencing_schema='dbo'; referencing_object='O1'
                referencing_type='P'; target_database='B'; target_schema='dbo'
                target_object='X'; dependency_source='sql_expression'
            },
            [PSCustomObject]@{
                source_database='A'; referencing_schema='dbo'; referencing_object='O2'
                referencing_type='P'; target_database='C'; target_schema='dbo'
                target_object='Y'; dependency_source='sql_expression'
            }
        )
        $graph = New-DatabaseDependencyGraph -CrossDbDeps $deps -AllDatabases @('A','B','C')
        $graph.edges.Count | Should -BeGreaterOrEqual 2
    }
}

# ============================================================
Describe 'Initialize-DependencyLog (file I/O)' {
# ============================================================

    It 'Creates _dependency_log.txt in the OutputPath' {
        $logPath = Initialize-DependencyLog -OutputPath $TestDrive
        Test-Path (Join-Path $TestDrive '_dependency_log.txt') | Should -BeTrue
    }

    It 'Returns the path to the log file' {
        $logPath = Initialize-DependencyLog -OutputPath $TestDrive
        $logPath | Should -Match '_dependency_log\.txt$'
    }

    It 'Log file contains header text' {
        $logPath = Initialize-DependencyLog -OutputPath $TestDrive
        $content = Get-Content $logPath -Raw
        $content | Should -Match 'Cross-Database Dependency'
    }

    It 'Log file contains a timestamp line' {
        $logPath = Initialize-DependencyLog -OutputPath $TestDrive
        $content = Get-Content $logPath -Raw
        $content | Should -Match 'Started:'
    }
}

# ============================================================
Describe 'Write-DependencyLogEntry (file I/O)' {
# ============================================================

    BeforeEach {
        $script:logPath = Initialize-DependencyLog -OutputPath $TestDrive
    }

    It 'Appends a line to the log file' {
        Write-DependencyLogEntry -LogPath $script:logPath -Message 'Test message'
        $lines = Get-Content $script:logPath
        $lines | Should -Contain ($lines | Where-Object { $_ -match 'Test message' })
    }

    It 'Multiple calls produce multiple appended lines' {
        Write-DependencyLogEntry -LogPath $script:logPath -Message 'Line 1'
        Write-DependencyLogEntry -LogPath $script:logPath -Message 'Line 2'
        $content = Get-Content $script:logPath -Raw
        $content | Should -Match 'Line 1'
        $content | Should -Match 'Line 2'
    }

    It 'Each entry contains a timestamp prefix in [HH:mm:ss.fff] format' {
        Write-DependencyLogEntry -LogPath $script:logPath -Message 'Timestamped'
        $lines = Get-Content $script:logPath
        $entryLine = $lines | Where-Object { $_ -match 'Timestamped' }
        $entryLine | Should -Match '^\[\d{2}:\d{2}:\d{2}\.\d{3}\]'
    }

    It 'Does not throw when LogPath is empty string' {
        { Write-DependencyLogEntry -LogPath '' -Message 'No-op' } | Should -Not -Throw
    }
}

# ============================================================
Describe 'Write-ObjectFile (file I/O)' {
# ============================================================

    It 'Creates a .sql file at the expected path' {
        $cache = @{}
        Write-ObjectFile -BasePath $TestDrive -DbName 'AppDB' -Subfolder 'Schemas' `
            -Sequence 1 -SchemaName 'dbo' -ObjectName '' -DDL 'CREATE SCHEMA [dbo];' -FolderCache $cache
        $expected = Join-Path $TestDrive 'AppDB\Schemas\0001_dbo..sql'
        Test-Path $expected | Should -BeTrue
    }

    It 'File content contains USE [DbName]' {
        $cache = @{}
        Write-ObjectFile -BasePath $TestDrive -DbName 'TestDB' -Subfolder 'Tables' `
            -Sequence 1 -SchemaName 'dbo' -ObjectName 'MyTable' -DDL 'CREATE TABLE [dbo].[MyTable](Id INT);' -FolderCache $cache
        $file = Get-ChildItem (Join-Path $TestDrive 'TestDB\Tables') -Filter '*.sql' | Select-Object -First 1
        Get-Content $file.FullName -Raw | Should -Match 'USE \[TestDB\]'
    }

    It 'File content contains the DDL that was passed in' {
        $cache  = @{}
        $ddl    = 'CREATE TABLE [dbo].[Orders](Id INT NOT NULL);'
        Write-ObjectFile -BasePath $TestDrive -DbName 'DB1' -Subfolder 'Tables' `
            -Sequence 1 -SchemaName 'dbo' -ObjectName 'Orders' -DDL $ddl -FolderCache $cache
        $file = Get-ChildItem (Join-Path $TestDrive 'DB1\Tables') -Filter '*.sql' | Select-Object -First 1
        Get-Content $file.FullName -Raw | Should -Match 'CREATE TABLE'
    }

    It 'Sequence number is zero-padded to 4 digits in file name' {
        $cache = @{}
        Write-ObjectFile -BasePath $TestDrive -DbName 'DB2' -Subfolder 'Views' `
            -Sequence 7 -SchemaName 'dbo' -ObjectName 'vMyView' -DDL 'x' -FolderCache $cache
        $files = Get-ChildItem (Join-Path $TestDrive 'DB2\Views') -Filter '*.sql'
        $files.Name | Should -Match '^0007_'
    }

    It 'FolderCache is populated after write' {
        $cache = @{}
        Write-ObjectFile -BasePath $TestDrive -DbName 'DB3' -Subfolder 'Schemas' `
            -Sequence 1 -SchemaName 'hr' -ObjectName '' -DDL 'x' -FolderCache $cache
        $cache.ContainsKey('DB3\Schemas') | Should -BeTrue
    }

    It 'Creates nested directory automatically' {
        $cache = @{}
        $subDir = Join-Path $TestDrive 'NewDB\SomeSubfolder'
        Test-Path $subDir | Should -BeFalse  # not created yet
        Write-ObjectFile -BasePath $TestDrive -DbName 'NewDB' -Subfolder 'SomeSubfolder' `
            -Sequence 1 -SchemaName 'dbo' -ObjectName 'Obj' -DDL 'x' -FolderCache $cache
        Test-Path $subDir | Should -BeTrue
    }
}

# ============================================================
Describe 'Write-PhasedObjectFile (file I/O)' {
# ============================================================

    It 'Creates file under the correct phase folder' {
        $cache = @{}
        Write-PhasedObjectFile -BasePath $TestDrive -Phase 'Phase1_Structure' -DbName 'AppDB' `
            -Subfolder 'Tables' -Sequence 1 -SchemaName 'dbo' -ObjectName 'Orders' `
            -DDL 'CREATE TABLE ...' -FolderCache $cache
        $phaseDir = Join-Path $TestDrive 'Phase1_Structure\AppDB\Tables'
        Test-Path $phaseDir | Should -BeTrue
    }

    It 'Returns the relative file path string' {
        $cache = @{}
        $relPath = Write-PhasedObjectFile -BasePath $TestDrive -Phase 'Phase2_Constraints' -DbName 'AppDB' `
            -Subfolder 'Constraints' -Sequence 1 -SchemaName 'dbo' -ObjectName 'PK_Orders' `
            -DDL 'ALTER TABLE ...' -FolderCache $cache
        $relPath | Should -Match 'Phase2_Constraints'
        $relPath | Should -Match '\.sql$'
    }

    It 'File content wraps DDL with USE [DbName]' {
        $cache = @{}
        Write-PhasedObjectFile -BasePath $TestDrive -Phase 'Phase3_Programmable' -DbName 'ReportDB' `
            -Subfolder 'Programmable' -Sequence 1 -SchemaName 'dbo' -ObjectName 'usp_Get' `
            -DDL 'CREATE PROCEDURE ...' -FolderCache $cache
        $file = Get-ChildItem (Join-Path $TestDrive 'Phase3_Programmable\ReportDB\Programmable') -Filter '*.sql' | Select-Object -First 1
        Get-Content $file.FullName -Raw | Should -Match 'USE \[ReportDB\]'
    }

    It 'FolderCache is keyed by Phase\DbName\Subfolder' {
        $cache = @{}
        Write-PhasedObjectFile -BasePath $TestDrive -Phase 'Phase1_Structure' -DbName 'DB4' `
            -Subfolder 'Tables' -Sequence 1 -SchemaName 'dbo' -ObjectName 'T' `
            -DDL 'x' -FolderCache $cache
        $cache.ContainsKey('Phase1_Structure\DB4\Tables') | Should -BeTrue
    }
}

# ============================================================
Describe 'Export-DeploymentManifest (file I/O)' {
# ============================================================

    # Helper: build minimal AllScripts and DbLevels for a single-DB manifest
    BeforeAll {
        $script:manifestOutputPath = Join-Path $TestDrive 'ManifestTest'
        New-Item -Path $script:manifestOutputPath -ItemType Directory -Force | Out-Null

        $script:testScripts = @(
            [PSCustomObject]@{
                phase       = 'Phase1_Structure'
                database    = 'AppDB'
                file        = 'Phase1_Structure/AppDB/Tables/0001_dbo.Orders.sql'
                object_type = 'TABLE'
                object_name = 'dbo.Orders'
            }
        )
        $script:dbLevels   = @(, @('AppDB'))
        $script:dependsOn  = @{ AppDB = @() }
        $script:dependedBy = @{ AppDB = @() }
        $script:objCounts  = @{ AppDB = @{ Tables=1 } }
    }

    It 'Creates _deployment_manifest.json in OutputPath' {
        Export-DeploymentManifest `
            -OutputPath      $script:manifestOutputPath `
            -Instance        'SQLDEV01' `
            -DbLevels        $script:dbLevels `
            -CrossDbDeps     @() `
            -DbDependsOn     $script:dependsOn `
            -DbDependedOnBy  $script:dependedBy `
            -AllScripts      $script:testScripts `
            -Warnings        @() `
            -CircularDeps    @() `
            -DbObjectCounts  $script:objCounts
        Test-Path (Join-Path $script:manifestOutputPath '_deployment_manifest.json') | Should -BeTrue
    }

    It 'Manifest JSON is valid (parseable)' {
        $filePath = Join-Path $script:manifestOutputPath '_deployment_manifest.json'
        { Get-Content $filePath -Raw | ConvertFrom-Json } | Should -Not -Throw
    }

    It 'Manifest contains deployment_order property' {
        $json = Get-Content (Join-Path $script:manifestOutputPath '_deployment_manifest.json') -Raw | ConvertFrom-Json
        $json.PSObject.Properties.Name | Should -Contain 'deployment_order'
    }

    It 'Manifest contains database_summary property' {
        $json = Get-Content (Join-Path $script:manifestOutputPath '_deployment_manifest.json') -Raw | ConvertFrom-Json
        $json.PSObject.Properties.Name | Should -Contain 'database_summary'
    }

    It 'Manifest contains instance name' {
        $json = Get-Content (Join-Path $script:manifestOutputPath '_deployment_manifest.json') -Raw | ConvertFrom-Json
        $json.instance | Should -Be 'SQLDEV01'
    }

    It 'Manifest contains generated_at timestamp' {
        $json = Get-Content (Join-Path $script:manifestOutputPath '_deployment_manifest.json') -Raw | ConvertFrom-Json
        $json.generated_at | Should -Not -BeNullOrEmpty
    }
}

# ============================================================
Describe 'Get-StubColumnRefs' {
# ============================================================

    BeforeAll {
        $script:gscDir = Join-Path $TestDrive 'StubColRefs'
        New-Item -Path $script:gscDir -ItemType Directory -Force | Out-Null

        # Fake SP file: references WIRETRANSFERS.Deny_List via alias 'w'
        $sp1 = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_CheckDenyList]
AS
BEGIN
    SELECT w.Name, w.BirthDate, w.Country
    FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Deny_List] w
    WHERE w.SSN IS NOT NULL
END
GO
'@
        # Fake SP file: references WIRETRANSFERS.Transfers via alias 't'
        $sp2 = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_ProcessTransfer]
AS
BEGIN
    SELECT t.Amount, t.Status
    FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Transfers] t
END
GO
'@
        # Fake SP: reference uses unbracketed DB name
        $sp3 = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_GetRisk]
AS
BEGIN
    SELECT r.Score
    FROM [SQLMAIN].RISKDB.[dbo].[RiskScore] r
END
GO
'@
        $sp1Path = Join-Path $script:gscDir 'sp1.sql'
        $sp2Path = Join-Path $script:gscDir 'sp2.sql'
        $sp3Path = Join-Path $script:gscDir 'sp3.sql'
        Set-Content -Path $sp1Path -Value $sp1 -Encoding UTF8
        Set-Content -Path $sp2Path -Value $sp2 -Encoding UTF8
        Set-Content -Path $sp3Path -Value $sp3 -Encoding UTF8

        $script:scripts = @(
            [PSCustomObject]@{ file = 'StubColRefs\sp1.sql'; phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_CheckDenyList' }
            [PSCustomObject]@{ file = 'StubColRefs\sp2.sql'; phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_ProcessTransfer' }
            [PSCustomObject]@{ file = 'StubColRefs\sp3.sql'; phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_GetRisk' }
        )
    }

    It 'Returns empty hashtable when AllScripts is empty' {
        $result = Get-StubColumnRefs -AllScripts @() -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Deny_List')
        $result['DENY_LIST'].Count | Should -Be 0
    }

    It 'Extracts columns from alias-based 4-part references' {
        $result = Get-StubColumnRefs -AllScripts $script:scripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Deny_List')
        $result['DENY_LIST'].Keys | Should -Contain 'Name'
        $result['DENY_LIST'].Keys | Should -Contain 'BirthDate'
        $result['DENY_LIST'].Keys | Should -Contain 'Country'
        $result['DENY_LIST'].Keys | Should -Contain 'SSN'
        $result['DENY_LIST']['Name'] | Should -Be 'NVARCHAR(255)'
    }

    It 'Returns sorted column names' {
        $result = Get-StubColumnRefs -AllScripts $script:scripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Deny_List')
        $sorted = @($result['DENY_LIST'].Keys | Sort-Object)
        @($result['DENY_LIST'].Keys) | Should -Be $sorted
    }

    It 'Handles multiple tables in parallel' {
        $result = Get-StubColumnRefs -AllScripts $script:scripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Deny_List', 'Transfers')
        $result['DENY_LIST'].Keys  | Should -Contain 'Name'
        $result['TRANSFERS'].Keys  | Should -Contain 'Amount'
        $result['TRANSFERS'].Keys  | Should -Contain 'Status'
    }

    It 'Is case-insensitive for unbracketed DB name' {
        $result = Get-StubColumnRefs -AllScripts $script:scripts -BasePath $TestDrive `
            -TargetDb 'RISKDB' -TargetTables @('RiskScore')
        $result['RISKSCORE'].Keys | Should -Contain 'Score'
    }

    It 'Does not include wildcard (*) as a column' {
        $wildcardSql = @'
SELECT r.*
FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Deny_List] r
'@
        $wildcardPath = Join-Path $script:gscDir 'sp_wild.sql'
        Set-Content -Path $wildcardPath -Value $wildcardSql -Encoding UTF8
        $wildcardScripts = @(
            [PSCustomObject]@{ file = 'StubColRefs\sp_wild.sql'; phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_Wild' }
        )
        $result = Get-StubColumnRefs -AllScripts $wildcardScripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Deny_List')
        $result['DENY_LIST'].Keys | Should -Not -Contain '*'
    }

    It 'Returns empty columns for a table with no alias refs in files' {
        $result = Get-StubColumnRefs -AllScripts $script:scripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('NonExistentTable')
        $result['NONEXISTENTTABLE'].Count | Should -Be 0
    }

    It 'Assigns DECIMAL(18,2) to bare SUM column' {
        $spAgg = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_AggTest]
AS
BEGIN
    SELECT SUM(TotalAmt) as Total
    FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Transfers] t
END
GO
'@
        $spAggPath = Join-Path $script:gscDir 'sp_agg.sql'
        Set-Content -Path $spAggPath -Value $spAgg -Encoding UTF8
        $aggScripts = @(
            [PSCustomObject]@{ file = 'StubColRefs\sp_agg.sql'; phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_AggTest' }
        )
        $result = Get-StubColumnRefs -AllScripts $aggScripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Transfers')
        $result['TRANSFERS']['TotalAmt'] | Should -Be 'DECIMAL(18,2)'
    }

    It 'Assigns NVARCHAR(255) to bare GROUP BY column' {
        $spGrp = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_GrpTest]
AS
BEGIN
    SELECT SndCountry, COUNT(*) as Cnt
    FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Senders] s
    GROUP BY SndCountry
END
GO
'@
        $spGrpPath = Join-Path $script:gscDir 'sp_grp.sql'
        Set-Content -Path $spGrpPath -Value $spGrp -Encoding UTF8
        $grpScripts = @(
            [PSCustomObject]@{ file = 'StubColRefs\sp_grp.sql'; phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_GrpTest' }
        )
        $result = Get-StubColumnRefs -AllScripts $grpScripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Senders')
        $result['SENDERS']['SndCountry'] | Should -Be 'NVARCHAR(255)'
    }

    It 'Bare SUM overrides NVARCHAR(255) type from alias scan for same column' {
        $spMixed = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_Override]
AS
BEGIN
    SELECT t.Amount, SUM(Amount) as TotAmt
    FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Transfers] t
END
GO
'@
        $spMixedPath = Join-Path $script:gscDir 'sp_mixed.sql'
        Set-Content -Path $spMixedPath -Value $spMixed -Encoding UTF8
        $mixedScripts = @(
            [PSCustomObject]@{ file = 'StubColRefs\sp_mixed.sql'; phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_Override' }
        )
        $result = Get-StubColumnRefs -AllScripts $mixedScripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Transfers')
        $result['TRANSFERS']['Amount'] | Should -Be 'DECIMAL(18,2)'
    }

    It 'Bare SUM in one script overrides NVARCHAR from alias in another script' {
        $spAlias2 = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_UseAlias2]
AS
BEGIN
    SELECT t.Revenue
    FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Transfers] t
END
GO
'@
        $spBareAgg = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_BareAgg]
AS
BEGIN
    SELECT SUM(Revenue) as TotRev
    FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Transfers] t
END
GO
'@
        $spAlias2Path  = Join-Path $script:gscDir 'sp_alias2.sql'
        $spBareAggPath = Join-Path $script:gscDir 'sp_bareagg.sql'
        Set-Content -Path $spAlias2Path  -Value $spAlias2  -Encoding UTF8
        Set-Content -Path $spBareAggPath -Value $spBareAgg -Encoding UTF8
        $twoScripts = @(
            [PSCustomObject]@{ file = 'StubColRefs\sp_alias2.sql';  phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_UseAlias2' }
            [PSCustomObject]@{ file = 'StubColRefs\sp_bareagg.sql'; phase = 'Phase3_Programmable'; object_type = 'STORED_PROCEDURE'; object_name = 'dbo.usp_BareAgg' }
        )
        $result = Get-StubColumnRefs -AllScripts $twoScripts -BasePath $TestDrive `
            -TargetDb 'WIRETRANSFERS' -TargetTables @('Transfers')
        $result['TRANSFERS']['Revenue'] | Should -Be 'DECIMAL(18,2)'
    }
}

# ============================================================
Describe 'Export-LostObjectsReport' {
# ============================================================

    BeforeAll {
        $script:lostDir = Join-Path $TestDrive 'LostObjReport'
        New-Item -Path $script:lostDir -ItemType Directory -Force | Out-Null

        # Phase3 SP file referencing WIRETRANSFERS.Deny_List
        $spBody = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_CheckDenyList]
AS
BEGIN
    SELECT w.Name FROM [SQLMAIN].[WIRETRANSFERS].[dbo].[Deny_List] w
END
GO
'@
        $spPath = Join-Path $script:lostDir 'Phase3_Programmable\WireCompliance\StoredProcedures'
        New-Item -Path $spPath -ItemType Directory -Force | Out-Null
        Set-Content -Path (Join-Path $spPath '0001_dbo.usp_CheckDenyList.sql') -Value $spBody -Encoding UTF8

        $script:allScripts = @(
            [PSCustomObject]@{
                file        = 'Phase3_Programmable\WireCompliance\StoredProcedures\0001_dbo.usp_CheckDenyList.sql'
                phase       = 'Phase3_Programmable'
                object_type = 'STORED_PROCEDURE'
                object_name = 'dbo.usp_CheckDenyList'
            }
        )

        $script:blindMap = @{
            'WIRETRANSFERS' = @{
                'Deny_List' = [ordered]@{ 'BirthDate' = 'NVARCHAR(255)'; 'Country' = 'NVARCHAR(255)'; 'Name' = 'NVARCHAR(255)' }
            }
        }
    }

    It 'Creates the report file in OutputPath' {
        Export-LostObjectsReport -BlindStubMap $script:blindMap -AllScripts $script:allScripts `
            -BasePath $script:lostDir -PrimaryDatabase 'WireCompliance' `
            -OutputPath $script:lostDir -Instance 'SQLDEV01'
        Test-Path (Join-Path $script:lostDir 'WireCompliance_lost_objects_report.txt') | Should -BeTrue
    }

    It 'Returns the path to the report file' {
        $path = Export-LostObjectsReport -BlindStubMap $script:blindMap -AllScripts $script:allScripts `
            -BasePath $script:lostDir -PrimaryDatabase 'WireCompliance' `
            -OutputPath $script:lostDir -Instance 'SQLDEV01'
        $path | Should -Match 'WireCompliance_lost_objects_report\.txt$'
    }

    It 'Reports 0 at-risk objects when BlindStubMap is empty' {
        $path = Export-LostObjectsReport -BlindStubMap @{} -AllScripts $script:allScripts `
            -BasePath $script:lostDir -PrimaryDatabase 'WireCompliance' `
            -OutputPath $script:lostDir -Instance 'SQLDEV01'
        $content = Get-Content $path -Raw
        $content | Should -Match '0'
        $content | Should -Match 'accessible'
    }

    It 'Lists blind-stub databases in the header' {
        $path = Export-LostObjectsReport -BlindStubMap $script:blindMap -AllScripts $script:allScripts `
            -BasePath $script:lostDir -PrimaryDatabase 'WireCompliance' `
            -OutputPath $script:lostDir -Instance 'SQLDEV01'
        $content = Get-Content $path -Raw
        $content | Should -Match 'WIRETRANSFERS'
    }

    It 'Shows AT-RISK section for an object referencing a blind-stub table' {
        $path = Export-LostObjectsReport -BlindStubMap $script:blindMap -AllScripts $script:allScripts `
            -BasePath $script:lostDir -PrimaryDatabase 'WireCompliance' `
            -OutputPath $script:lostDir -Instance 'SQLDEV01'
        $content = Get-Content $path -Raw
        $content | Should -Match 'AT-RISK'
        $content | Should -Match 'usp_CheckDenyList'
    }

    It 'Shows SUMMARY section with at-risk count' {
        $path = Export-LostObjectsReport -BlindStubMap $script:blindMap -AllScripts $script:allScripts `
            -BasePath $script:lostDir -PrimaryDatabase 'WireCompliance' `
            -OutputPath $script:lostDir -Instance 'SQLDEV01'
        $content = Get-Content $path -Raw
        $content | Should -Match 'SUMMARY'
        $content | Should -Match 'Total at-risk'
    }

    It 'Includes remediation note when at-risk objects exist' {
        $path = Export-LostObjectsReport -BlindStubMap $script:blindMap -AllScripts $script:allScripts `
            -BasePath $script:lostDir -PrimaryDatabase 'WireCompliance' `
            -OutputPath $script:lostDir -Instance 'SQLDEV01'
        $content = Get-Content $path -Raw
        $content | Should -Match '-RefineStubs Y'
    }

    It 'Handles BlindStubMap table with no Phase3 references gracefully' {
        $orphanMap = @{
            'ORPHANDB' = @{ 'SomeTable' = [ordered]@{ 'Col1' = 'NVARCHAR(255)' } }
        }
        $path = Export-LostObjectsReport -BlindStubMap $orphanMap -AllScripts $script:allScripts `
            -BasePath $script:lostDir -PrimaryDatabase 'WireCompliance' `
            -OutputPath $script:lostDir -Instance 'SQLDEV01'
        $content = Get-Content $path -Raw
        $content | Should -Match 'ORPHANDB'
        $content | Should -Not -Match '  AT-RISK  '
    }
}

# ============================================================
Describe 'Export-StubRepairScript' {
# ============================================================

    BeforeAll {
        $script:repairDir = Join-Path $TestDrive 'StubRepair'
        New-Item -Path $script:repairDir -ItemType Directory -Force | Out-Null

        # Fake SP file for re-creation test
        $spBody = @'
USE [WireCompliance]
GO
CREATE PROCEDURE [dbo].[usp_CheckDenyList]
AS BEGIN SELECT 1 END
GO
'@
        $spSubDir = Join-Path $script:repairDir 'Phase3_Programmable\WireCompliance\StoredProcedures'
        New-Item -Path $spSubDir -ItemType Directory -Force | Out-Null
        Set-Content -Path (Join-Path $spSubDir '0001_dbo.usp_CheckDenyList.sql') -Value $spBody -Encoding UTF8

        $script:repairScripts = @(
            [PSCustomObject]@{
                file        = 'Phase3_Programmable\WireCompliance\StoredProcedures\0001_dbo.usp_CheckDenyList.sql'
                phase       = 'Phase3_Programmable'
                object_type = 'STORED_PROCEDURE'
                object_name = 'dbo.usp_CheckDenyList'
            }
        )

        $script:repairDeps = @(
            [PSCustomObject]@{
                source_database    = 'WireCompliance'
                referencing_object = 'usp_CheckDenyList'
                target_database    = 'WIRETRANSFERS'
                target_object      = 'Deny_List'
                dependency_source  = 'linked_server_scan'
            }
        )

        $script:repairMap = @{
            'WIRETRANSFERS' = @{
                'Deny_List' = [ordered]@{ 'BirthDate' = 'NVARCHAR(255)'; 'Name' = 'NVARCHAR(255)' }
            }
        }
    }

    It 'Creates the stub repair file in OutputPath' {
        Export-StubRepairScript -CrossDbDeps $script:repairDeps -AllScripts $script:repairScripts `
            -BasePath $script:repairDir -OutputPath $script:repairDir `
            -PrimaryDatabase 'WireCompliance' -BlindStubMap $script:repairMap
        Test-Path (Join-Path $script:repairDir 'WireCompliance_stub_repair.sql') | Should -BeTrue
    }

    It 'Returns the path to the repair file' {
        $path = Export-StubRepairScript -CrossDbDeps $script:repairDeps -AllScripts $script:repairScripts `
            -BasePath $script:repairDir -OutputPath $script:repairDir `
            -PrimaryDatabase 'WireCompliance' -BlindStubMap $script:repairMap
        $path | Should -Match 'WireCompliance_stub_repair\.sql$'
    }

    It 'Generates ALTER TABLE ADD with IF COL_LENGTH guard for each column' {
        $path = Export-StubRepairScript -CrossDbDeps $script:repairDeps -AllScripts $script:repairScripts `
            -BasePath $script:repairDir -OutputPath $script:repairDir `
            -PrimaryDatabase 'WireCompliance' -BlindStubMap $script:repairMap
        $content = Get-Content $path -Raw
        $content | Should -Match 'IF COL_LENGTH'
        $content | Should -Match 'ALTER TABLE.*ADD \[BirthDate\]'
        $content | Should -Match 'ALTER TABLE.*ADD \[Name\]'
    }

    It 'Generates USE [DB] and GO headers for blind DB' {
        $path = Export-StubRepairScript -CrossDbDeps $script:repairDeps -AllScripts $script:repairScripts `
            -BasePath $script:repairDir -OutputPath $script:repairDir `
            -PrimaryDatabase 'WireCompliance' -BlindStubMap $script:repairMap
        $content = Get-Content $path -Raw
        $content | Should -Match 'USE \[WIRETRANSFERS\]'
        $content | Should -Match '(?m)^GO'
    }

    It 'Generates DROP + re-CREATE for affected SPs' {
        $path = Export-StubRepairScript -CrossDbDeps $script:repairDeps -AllScripts $script:repairScripts `
            -BasePath $script:repairDir -OutputPath $script:repairDir `
            -PrimaryDatabase 'WireCompliance' -BlindStubMap $script:repairMap
        $content = Get-Content $path -Raw
        $content | Should -Match 'DROP PROCEDURE.*usp_CheckDenyList'
        $content | Should -Match 'CREATE PROCEDURE.*usp_CheckDenyList'
    }

    It 'Produces no column/SP output when deps have no linked_server_scan source' {
        $nonLsDeps = @(
            [PSCustomObject]@{
                source_database   = 'WireCompliance'
                referencing_object = 'usp_Other'
                target_database   = 'OTHERDB'
                target_object     = 'SomeTable'
                dependency_source = 'expression_dependency'
            }
        )
        $path = Export-StubRepairScript -CrossDbDeps $nonLsDeps -AllScripts $script:repairScripts `
            -BasePath $script:repairDir -OutputPath $script:repairDir `
            -PrimaryDatabase 'WireCompliance' -BlindStubMap $script:repairMap
        $content = Get-Content $path -Raw
        $content | Should -Not -Match 'ALTER TABLE'
        $content | Should -Not -Match 'DROP PROCEDURE'
    }
}
