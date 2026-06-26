#Requires -Version 5.1

<#
.SYNOPSIS
    Unit tests for SqlExtractCore.psm1 — pure logic functions (no SQL, no file I/O).
    Requires Pester 5.x.
#>

BeforeAll {
    $modulePath = Join-Path $PSScriptRoot '..\Modules\SqlExtractCore.psd1'
    Import-Module $modulePath -Force
}

# ============================================================
Describe 'New-ConnectionString' {
# ============================================================

    It 'Windows auth: contains Integrated Security, no User Id' {
        $config = @{
            OriginInstance        = 'SQLDEV01'
            AuthMethod            = 'W'
            TrustServerCertificate = $false
        }
        $result = New-ConnectionString -Config $config
        $result | Should -Match 'Integrated Security=True'
        $result | Should -Not -Match 'User Id'
    }

    It 'SQL auth: contains User Id and Password' {
        $config = @{
            OriginInstance        = 'SQLDEV01'
            AuthMethod            = 'S'
            Username              = 'sa'
            Password              = 'MyPass!'
            TrustServerCertificate = $false
        }
        $result = New-ConnectionString -Config $config
        $result | Should -Match 'User Id=sa'
        $result | Should -Match 'Password=MyPass!'
        $result | Should -Not -Match 'Integrated Security'
    }

    It 'TrustServerCertificate=$true adds the flag' {
        $config = @{
            OriginInstance        = 'SQLDEV01'
            AuthMethod            = 'W'
            TrustServerCertificate = $true
        }
        $result = New-ConnectionString -Config $config
        $result | Should -Match 'TrustServerCertificate=True'
    }

    It 'TrustServerCertificate=$false omits the flag' {
        $config = @{
            OriginInstance        = 'SQLDEV01'
            AuthMethod            = 'W'
            TrustServerCertificate = $false
        }
        $result = New-ConnectionString -Config $config
        $result | Should -Not -Match 'TrustServerCertificate'
    }

    It 'Server name is embedded in the connection string' {
        $config = @{ OriginInstance = 'MYPROD\SQL2022'; AuthMethod = 'W'; TrustServerCertificate = $false }
        $result = New-ConnectionString -Config $config
        $result | Should -Match 'Server=MYPROD\\SQL2022'
    }

    It 'Always includes Connection Timeout' {
        $config = @{ OriginInstance = 'S'; AuthMethod = 'W'; TrustServerCertificate = $false }
        $result = New-ConnectionString -Config $config
        $result | Should -Match 'Connection Timeout=30'
    }
}

# ============================================================
Describe 'Invoke-TopologicalSort' {
# ============================================================

    It 'Empty input returns empty array' {
        $result = Invoke-TopologicalSort -ItemIds @() -DependsOn @{}
        $result | Should -BeNullOrEmpty
    }

    It 'Linear chain A->B->C: A first, C last' {
        # B depends on A; C depends on B
        $result = Invoke-TopologicalSort -ItemIds @('A','B','C') -DependsOn @{ B=@('A'); C=@('B') }
        $result[0] | Should -Be 'A'
        $result[-1] | Should -Be 'C'
        $result | Should -HaveCount 3
    }

    It 'Independent items: all returned, no items lost' {
        $result = Invoke-TopologicalSort -ItemIds @('X','Y','Z') -DependsOn @{}
        $result | Should -HaveCount 3
    }

    It 'Diamond dependency: D is last' {
        # B depends on A; C depends on A; D depends on B and C
        $deps = @{ B=@('A'); C=@('A'); D=@('B','C') }
        $result = Invoke-TopologicalSort -ItemIds @('A','B','C','D') -DependsOn $deps
        $result[-1] | Should -Be 'D'
        $result[0] | Should -Be 'A'
    }

    It 'Circular dependency: all items returned (no infinite loop)' {
        # A depends on B; B depends on A — cycle
        $result = Invoke-TopologicalSort -ItemIds @('A','B') -DependsOn @{ A=@('B'); B=@('A') }
        $result | Should -HaveCount 2
        $result | Should -Contain 'A'
        $result | Should -Contain 'B'
    }

    It 'Items with no deps appear before their dependents' {
        $deps = @{ Child=@('Parent') }
        $result = Invoke-TopologicalSort -ItemIds @('Child','Parent') -DependsOn $deps
        $parentIdx = [Array]::IndexOf($result, 'Parent')
        $childIdx  = [Array]::IndexOf($result, 'Child')
        $parentIdx | Should -BeLessThan $childIdx
    }
}

# ============================================================
Describe 'Invoke-TopologicalSortWithLevels' {
# ============================================================

    It 'Empty input returns empty array' {
        $result = Invoke-TopologicalSortWithLevels -ItemIds @() -DependsOn @{}
        $result | Should -BeNullOrEmpty
    }

    It 'Linear chain produces one item per level' {
        $result = Invoke-TopologicalSortWithLevels -ItemIds @('A','B','C') -DependsOn @{ B=@('A'); C=@('B') }
        $result | Should -HaveCount 3
        $result[0] | Should -Contain 'A'
        $result[1] | Should -Contain 'B'
        $result[2] | Should -Contain 'C'
    }

    It 'Parallel items (no deps): all items returned, no items lost' {
        # PowerShell unwraps the single level into its items on return.
        # What we can verify: all 3 parallel items are present in the output.
        $result = Invoke-TopologicalSortWithLevels -ItemIds @('X','Y','Z') -DependsOn @{}
        $result | Should -HaveCount 3
        $result | Should -Contain 'X'
        $result | Should -Contain 'Y'
        $result | Should -Contain 'Z'
    }

    It 'Diamond: A in level 0; B+C in level 1; D in level 2' {
        $deps = @{ B=@('A'); C=@('A'); D=@('B','C') }
        $result = Invoke-TopologicalSortWithLevels -ItemIds @('A','B','C','D') -DependsOn $deps
        $result[0] | Should -Contain 'A'
        $result[1] | Should -Contain 'B'
        $result[1] | Should -Contain 'C'
        $result[2] | Should -Contain 'D'
    }

    It 'Circular: both items returned, no infinite loop' {
        $result = Invoke-TopologicalSortWithLevels -ItemIds @('A','B') -DependsOn @{ A=@('B'); B=@('A') }
        $flat = $result | ForEach-Object { $_ }
        $flat | Should -Contain 'A'
        $flat | Should -Contain 'B'
    }
}

# ============================================================
Describe 'Resolve-TableOrder' {
# ============================================================

    It 'Single table with no FKs returns that table key' {
        $tables = @([PSCustomObject]@{ SchemaName='dbo'; TableName='MyTable' })
        $result  = Resolve-TableOrder -Tables $tables -ForeignKeys @()
        $result | Should -HaveCount 1
        $result | Should -Contain 'dbo.MyTable'
    }

    It 'Parent appears before Child when FK exists' {
        $tables = @(
            [PSCustomObject]@{ SchemaName='dbo'; TableName='Child' },
            [PSCustomObject]@{ SchemaName='dbo'; TableName='Parent' }
        )
        $fks = @([PSCustomObject]@{
            ChildSchema='dbo'; ChildTable='Child'
            ParentSchema='dbo'; ParentTable='Parent'
        })
        $result = Resolve-TableOrder -Tables $tables -ForeignKeys $fks
        $parentIdx = [Array]::IndexOf($result, 'dbo.Parent')
        $childIdx  = [Array]::IndexOf($result, 'dbo.Child')
        $parentIdx | Should -BeLessThan $childIdx
    }

    It 'No tables are lost even with FKs' {
        $tables = @(
            [PSCustomObject]@{ SchemaName='dbo'; TableName='A' },
            [PSCustomObject]@{ SchemaName='dbo'; TableName='B' },
            [PSCustomObject]@{ SchemaName='dbo'; TableName='C' }
        )
        $fks = @(
            [PSCustomObject]@{ ChildSchema='dbo'; ChildTable='B'; ParentSchema='dbo'; ParentTable='A' },
            [PSCustomObject]@{ ChildSchema='dbo'; ChildTable='C'; ParentSchema='dbo'; ParentTable='B' }
        )
        $result = Resolve-TableOrder -Tables $tables -ForeignKeys $fks
        $result | Should -HaveCount 3
    }
}

# ============================================================
Describe 'Format-ColumnDataType' {
# ============================================================

    It 'User-defined type returns schema.typename' {
        $col = [PSCustomObject]@{
            is_user_defined_type = 1
            user_type_schema     = 'dbo'
            user_type_name       = 'MyType'
            DataTypeName         = 'int'
        }
        $result = Format-ColumnDataType -Col $col
        $result | Should -Be '[dbo].[MyType]'
    }

    It 'varchar(50) returns varchar(50)' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='varchar'; max_length=50 }
        Format-ColumnDataType -Col $col | Should -Be 'varchar(50)'
    }

    It 'nvarchar(-1) returns nvarchar(MAX)' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='nvarchar'; max_length=-1 }
        Format-ColumnDataType -Col $col | Should -Be 'nvarchar(MAX)'
    }

    It 'varbinary(100) returns varbinary(100)' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='varbinary'; max_length=100 }
        Format-ColumnDataType -Col $col | Should -Be 'varbinary(100)'
    }

    It 'decimal(18,4) returns decimal(18,4)' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='decimal'; precision=18; scale=4 }
        Format-ColumnDataType -Col $col | Should -Be 'decimal(18,4)'
    }

    It 'datetime2 with scale=7 returns plain datetime2' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='datetime2'; scale=7 }
        Format-ColumnDataType -Col $col | Should -Be 'datetime2'
    }

    It 'datetime2 with scale=3 returns datetime2(3)' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='datetime2'; scale=3 }
        Format-ColumnDataType -Col $col | Should -Be 'datetime2(3)'
    }

    It 'float with precision=53 returns plain float' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='float'; precision=53 }
        Format-ColumnDataType -Col $col | Should -Be 'float'
    }

    It 'float with precision=24 returns float(24)' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='float'; precision=24 }
        Format-ColumnDataType -Col $col | Should -Be 'float(24)'
    }

    It 'int (default case) returns int' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='int' }
        Format-ColumnDataType -Col $col | Should -Be 'int'
    }

    It 'bit (default case) returns bit' {
        $col = [PSCustomObject]@{ is_user_defined_type=0; DataTypeName='bit' }
        Format-ColumnDataType -Col $col | Should -Be 'bit'
    }
}

# ============================================================
Describe 'New-SchemaDDL' {
# ============================================================

    It 'Contains IF NOT EXISTS guard' {
        New-SchemaDDL -SchemaName 'Sales' | Should -Match 'IF NOT EXISTS'
    }

    It 'Contains CREATE SCHEMA with the correct name' {
        New-SchemaDDL -SchemaName 'Sales' | Should -Match '\[Sales\]'
    }

    It 'Uses EXEC wrapper for CREATE SCHEMA' {
        New-SchemaDDL -SchemaName 'Sales' | Should -Match "EXEC\("
    }
}

# ============================================================
Describe 'New-ScalarTypeDDL' {
# ============================================================

    It 'Returns CREATE TYPE statement' {
        $typeRow = [PSCustomObject]@{
            SchemaName   = 'dbo'
            TypeName     = 'PhoneNumber'
            BaseTypeName = 'varchar'
            max_length   = 20
            is_nullable  = $true
            precision    = 0
            scale        = 0
        }
        $result = New-ScalarTypeDDL -TypeRow $typeRow
        $result | Should -Match 'CREATE TYPE'
        $result | Should -Match '\[dbo\]\.\[PhoneNumber\]'
        $result | Should -Match 'FROM varchar'
    }

    It 'Nullable type includes NULL' {
        $typeRow = [PSCustomObject]@{ SchemaName='dbo'; TypeName='T'; BaseTypeName='int'; max_length=4; is_nullable=$true; precision=0; scale=0 }
        New-ScalarTypeDDL -TypeRow $typeRow | Should -Match '\bNULL\b'
    }

    It 'Non-nullable type includes NOT NULL' {
        $typeRow = [PSCustomObject]@{ SchemaName='dbo'; TypeName='T'; BaseTypeName='int'; max_length=4; is_nullable=$false; precision=0; scale=0 }
        New-ScalarTypeDDL -TypeRow $typeRow | Should -Match 'NOT NULL'
    }
}

# ============================================================
Describe 'New-TableDDL' {
# ============================================================

    It 'Contains CREATE TABLE with correct schema and table name' {
        $col = [PSCustomObject]@{
            ColumnName          = 'Id'
            DataTypeName        = 'int'
            is_user_defined_type = 0
            is_identity         = $false
            is_nullable         = $false
            computed_definition = $null
            default_name        = $null
            default_definition  = $null
        }
        $result = New-TableDDL -SchemaName 'dbo' -TableName 'Orders' -Columns @($col) -Constraints @() -Indexes @()
        $result | Should -Match 'CREATE TABLE \[dbo\]\.\[Orders\]'
    }

    It 'Identity column includes IDENTITY keyword' {
        $col = [PSCustomObject]@{
            ColumnName          = 'Id'
            DataTypeName        = 'int'
            is_user_defined_type = 0
            is_identity         = $true
            seed_value          = 1
            increment_value     = 1
            is_nullable         = $false
            computed_definition = $null
            default_name        = $null
            default_definition  = $null
        }
        $result = New-TableDDL -SchemaName 'dbo' -TableName 'T' -Columns @($col) -Constraints @() -Indexes @()
        $result | Should -Match 'IDENTITY\(1,1\)'
    }

    It 'Nullable column includes NULL (not NOT NULL)' {
        $col = [PSCustomObject]@{
            ColumnName          = 'Notes'
            DataTypeName        = 'nvarchar'
            max_length          = 500
            is_user_defined_type = 0
            is_identity         = $false
            is_nullable         = $true
            computed_definition = $null
            default_name        = $null
            default_definition  = $null
        }
        $result = New-TableDDL -SchemaName 'dbo' -TableName 'T' -Columns @($col) -Constraints @() -Indexes @()
        $result | Should -Match '\bNULL\b'
        $result | Should -Not -Match 'NOT NULL'
    }

    It 'Non-nullable column includes NOT NULL' {
        $col = [PSCustomObject]@{
            ColumnName          = 'Code'
            DataTypeName        = 'varchar'
            max_length          = 10
            is_user_defined_type = 0
            is_identity         = $false
            is_nullable         = $false
            computed_definition = $null
            default_name        = $null
            default_definition  = $null
        }
        $result = New-TableDDL -SchemaName 'dbo' -TableName 'T' -Columns @($col) -Constraints @() -Indexes @()
        $result | Should -Match 'NOT NULL'
    }
}

# ============================================================
Describe 'New-ForeignKeyDDL' {
# ============================================================

    It 'Contains FOREIGN KEY and REFERENCES' {
        $fk = [PSCustomObject]@{
            ChildSchema   = 'dbo'
            ChildTable    = 'Orders'
            FKName        = 'FK_Orders_Customers'
            ChildColumns  = '[CustomerId]'
            ParentSchema  = 'dbo'
            ParentTable   = 'Customers'
            ParentColumns = '[Id]'
            DeleteAction  = 'NO_ACTION'
            UpdateAction  = 'NO_ACTION'
        }
        $result = New-ForeignKeyDDL -FK $fk
        $result | Should -Match 'FOREIGN KEY'
        $result | Should -Match 'REFERENCES'
        $result | Should -Match '\[Orders\]'
        $result | Should -Match '\[Customers\]'
    }

    It 'ON DELETE CASCADE included when specified' {
        $fk = [PSCustomObject]@{
            ChildSchema='dbo'; ChildTable='T'; FKName='FK'; ChildColumns='[A]'
            ParentSchema='dbo'; ParentTable='P'; ParentColumns='[Id]'
            DeleteAction='CASCADE'; UpdateAction='NO_ACTION'
        }
        New-ForeignKeyDDL -FK $fk | Should -Match 'ON DELETE CASCADE'
    }

    It 'No ON DELETE when action is NO_ACTION' {
        $fk = [PSCustomObject]@{
            ChildSchema='dbo'; ChildTable='T'; FKName='FK'; ChildColumns='[A]'
            ParentSchema='dbo'; ParentTable='P'; ParentColumns='[Id]'
            DeleteAction='NO_ACTION'; UpdateAction='NO_ACTION'
        }
        New-ForeignKeyDDL -FK $fk | Should -Not -Match 'ON DELETE'
    }

    It 'Constraint name included in output' {
        $fk = [PSCustomObject]@{
            ChildSchema='dbo'; ChildTable='T'; FKName='FK_MyConstraint'; ChildColumns='[A]'
            ParentSchema='dbo'; ParentTable='P'; ParentColumns='[Id]'
            DeleteAction='NO_ACTION'; UpdateAction='NO_ACTION'
        }
        New-ForeignKeyDDL -FK $fk | Should -Match '\[FK_MyConstraint\]'
    }
}

# ============================================================
Describe 'New-EmptyStoredProcedure' {
# ============================================================

    It 'Contains CREATE PROCEDURE with correct schema and name' {
        $result = New-EmptyStoredProcedure -SchemaName 'dbo' -ObjectName 'usp_GetOrders' -Parameters ''
        $result | Should -Match 'CREATE PROCEDURE \[dbo\]\.\[usp_GetOrders\]'
    }

    It 'Contains SET NOCOUNT ON' {
        New-EmptyStoredProcedure -SchemaName 'dbo' -ObjectName 'P' -Parameters '' | Should -Match 'SET NOCOUNT ON'
    }

    It 'Parameters are included when provided' {
        $result = New-EmptyStoredProcedure -SchemaName 'dbo' -ObjectName 'P' -Parameters '@Id INT, @Name NVARCHAR(100)'
        $result | Should -Match '@Id INT'
    }

    It 'Contains RETURN 0' {
        New-EmptyStoredProcedure -SchemaName 'dbo' -ObjectName 'P' -Parameters '' | Should -Match 'RETURN 0'
    }
}

# ============================================================
Describe 'New-EmptyScalarFunction' {
# ============================================================

    It 'Contains CREATE FUNCTION with schema and name' {
        $result = New-EmptyScalarFunction -SchemaName 'dbo' -ObjectName 'fn_GetValue' -Parameters '' -ReturnType 'INT'
        $result | Should -Match 'CREATE FUNCTION \[dbo\]\.\[fn_GetValue\]'
    }

    It 'Contains RETURNS with the specified return type' {
        New-EmptyScalarFunction -SchemaName 'dbo' -ObjectName 'F' -Parameters '' -ReturnType 'NVARCHAR(50)' |
            Should -Match 'RETURNS NVARCHAR\(50\)'
    }

    It 'Contains RETURN @Result' {
        New-EmptyScalarFunction -SchemaName 'dbo' -ObjectName 'F' -Parameters '' -ReturnType 'INT' |
            Should -Match 'RETURN @Result'
    }
}

# ============================================================
Describe 'New-EmptyTableFunction' {
# ============================================================

    It 'Contains CREATE FUNCTION with RETURNS TABLE' {
        $result = New-EmptyTableFunction -SchemaName 'dbo' -ObjectName 'fn_List' -Parameters ''
        $result | Should -Match 'CREATE FUNCTION \[dbo\]\.\[fn_List\]'
        $result | Should -Match 'RETURNS @ResultTable TABLE'
    }

    It 'Contains RETURN statement' {
        New-EmptyTableFunction -SchemaName 'dbo' -ObjectName 'F' -Parameters '' | Should -Match '\bRETURN\b'
    }
}

# ============================================================
Describe 'New-EmptyView' {
# ============================================================

    It 'Without columns: contains PlaceholderColumn' {
        $result = New-EmptyView -SchemaName 'dbo' -ObjectName 'vw_Test' -Columns @()
        $result | Should -Match 'CREATE VIEW \[dbo\]\.\[vw_Test\]'
        $result | Should -Match 'PlaceholderColumn'
        $result | Should -Match 'WHERE 1 = 0'
    }

    It 'With columns: contains CAST(NULL AS ...) for each column' {
        $col = [PSCustomObject]@{
            ColumnName          = 'OrderId'
            DataTypeName        = 'int'
            is_user_defined_type = 0
        }
        $result = New-EmptyView -SchemaName 'dbo' -ObjectName 'vw_Orders' -Columns @($col)
        $result | Should -Match 'CAST\(NULL AS int\)'
        $result | Should -Match '\[OrderId\]'
        $result | Should -Match 'WHERE 1 = 0'
    }

    It 'With columns: does NOT contain PlaceholderColumn' {
        $col = [PSCustomObject]@{ ColumnName='X'; DataTypeName='bit'; is_user_defined_type=0 }
        New-EmptyView -SchemaName 'dbo' -ObjectName 'V' -Columns @($col) | Should -Not -Match 'PlaceholderColumn'
    }
}

# ============================================================
Describe 'New-EmptyTrigger' {
# ============================================================

    It 'Contains CREATE TRIGGER with schema and name' {
        $result = New-EmptyTrigger -SchemaName 'dbo' -ObjectName 'trg_AfterInsert' -ParentObject 'dbo.Orders'
        $result | Should -Match 'CREATE TRIGGER \[dbo\]\.\[trg_AfterInsert\]'
    }

    It 'Contains ON reference to the parent table' {
        New-EmptyTrigger -SchemaName 'dbo' -ObjectName 'T' -ParentObject 'dbo.MyTable' |
            Should -Match 'ON \[dbo\]\.\[MyTable\]'
    }
}

# ============================================================
Describe 'Format-FileContent' {
# ============================================================

    It 'Contains USE [DbName] GO header' {
        $result = Format-FileContent -DbName 'AppDB' -DDL 'SELECT 1'
        $result | Should -Match 'USE \[AppDB\]'
        $result | Should -Match '(?m)^GO'
    }

    It 'Contains the DDL that was passed in' {
        $ddl     = 'CREATE TABLE [dbo].[Test] ( Id INT NOT NULL );'
        $pattern = [regex]::Escape($ddl)
        Format-FileContent -DbName 'TestDB' -DDL $ddl | Should -Match $pattern
    }
}

# ============================================================
Describe 'Get-*Query functions: return non-empty strings with SET NOCOUNT ON' {
# ============================================================

    $queryFunctions = @(
        @{ Name='Get-DatabaseListQuery'; Contains='sys.databases' },
        @{ Name='Get-SchemaQuery';       Contains='sys.schemas' },
        @{ Name='Get-UserDefinedTypeQuery'; Contains='sys.types' },
        @{ Name='Get-TableTypeColumnsQuery'; Contains='sys.table_types' },
        @{ Name='Get-TablesQuery';       Contains='sys.tables' },
        @{ Name='Get-TableColumnsQuery'; Contains='sys.columns' },
        @{ Name='Get-ViewColumnsQuery';  Contains='sys.views' },
        @{ Name='Get-TableConstraintsQuery'; Contains='sys.key_constraints' },
        @{ Name='Get-ForeignKeysQuery';  Contains='sys.foreign_keys' },
        @{ Name='Get-IndexesQuery';      Contains='sys.indexes' },
        @{ Name='Get-ProgrammableObjectsFullQuery'; Contains='sys.objects' },
        @{ Name='Get-ProgrammableObjectsSignatureQuery'; Contains='sys.objects' },
        @{ Name='Get-ObjectDependenciesQuery'; Contains='sys.sql_expression_dependencies' },
        @{ Name='Get-CrossDbDependenciesQuery'; Contains='sys.sql_expression_dependencies' },
        @{ Name='Get-CrossDbSynonymQuery'; Contains='sys.synonyms' },
        @{ Name='Get-TableListQuery';    Contains='sys.tables' },
        @{ Name='Get-ProgrammableObjectListQuery'; Contains='sys.objects' }
    )

    It '<Name> returns a non-empty string' -TestCases $queryFunctions {
        param($Name, $Contains)
        $result = & $Name
        $result | Should -Not -BeNullOrEmpty
        $result.GetType().Name | Should -Be 'String'
    }

    It '<Name> starts with SET NOCOUNT ON' -TestCases $queryFunctions {
        param($Name, $Contains)
        (& $Name).TrimStart() | Should -Match '^SET NOCOUNT ON'
    }

    It '<Name> references expected system catalog (<Contains>)' -TestCases $queryFunctions {
        param($Name, $Contains)
        $pattern = [regex]::Escape($Contains)
        & $Name | Should -Match $pattern
    }

    It 'Get-CrossDbLinkedServerScanQuery returns non-empty string' {
        $result = Get-CrossDbLinkedServerScanQuery
        $result | Should -Not -BeNullOrEmpty
        $result.TrimStart() | Should -Match '^SET NOCOUNT ON'
    }
}

# ── Input Validation ─────────────────────────────────────────

Describe 'Assert-SafeDatabaseName' {
    It 'accepts a normal database name' {
        { Assert-SafeDatabaseName -Name 'MyDatabase' } | Should -Not -Throw
    }

    It 'accepts names with hyphens' {
        { Assert-SafeDatabaseName -Name 'My-Database' } | Should -Not -Throw
    }

    It 'accepts names with dots' {
        { Assert-SafeDatabaseName -Name 'My.Database' } | Should -Not -Throw
    }

    It 'accepts names with spaces' {
        { Assert-SafeDatabaseName -Name 'My Database' } | Should -Not -Throw
    }

    It 'accepts names with underscores' {
        { Assert-SafeDatabaseName -Name 'My_Database_01' } | Should -Not -Throw
    }

    It 'rejects names containing semicolons' {
        { Assert-SafeDatabaseName -Name 'master;Password=X' } | Should -Throw '*invalid characters*'
    }

    It 'rejects names containing single quotes' {
        { Assert-SafeDatabaseName -Name "test'db" } | Should -Throw '*invalid characters*'
    }

    It 'rejects names containing path traversal (..)' {
        { Assert-SafeDatabaseName -Name 'test..db' } | Should -Throw '*invalid characters*'
    }

    It 'rejects names containing forward slash' {
        { Assert-SafeDatabaseName -Name 'test/db' } | Should -Throw '*invalid characters*'
    }

    It 'rejects names containing backslash' {
        { Assert-SafeDatabaseName -Name 'test\db' } | Should -Throw '*invalid characters*'
    }

    It 'rejects names longer than 128 characters' {
        $longName = 'A' * 129
        { Assert-SafeDatabaseName -Name $longName } | Should -Throw '*exceeds 128*'
    }

    It 'rejects null or empty names' {
        { Assert-SafeDatabaseName -Name '' } | Should -Throw '*null or empty*'
    }
}

Describe 'Assert-SafeInstanceName' {
    It 'accepts a simple hostname' {
        { Assert-SafeInstanceName -Name 'myserver' } | Should -Not -Throw
    }

    It 'accepts hostname\instance format' {
        { Assert-SafeInstanceName -Name 'myserver\SQLEXPRESS' } | Should -Not -Throw
    }

    It 'accepts FQDN format' {
        { Assert-SafeInstanceName -Name 'server.domain.com' } | Should -Not -Throw
    }

    It 'accepts hostname,port format' {
        { Assert-SafeInstanceName -Name 'myserver,1433' } | Should -Not -Throw
    }

    It 'rejects names containing semicolons' {
        { Assert-SafeInstanceName -Name 'evil;Password=X' } | Should -Throw '*invalid characters*'
    }

    It 'rejects names containing spaces' {
        { Assert-SafeInstanceName -Name 'my server' } | Should -Throw '*invalid characters*'
    }

    It 'rejects null or empty names' {
        { Assert-SafeInstanceName -Name '' } | Should -Throw '*null or empty*'
    }
}

Describe 'New-ConnectionString — Instance Validation' {
    It 'throws when OriginInstance contains a semicolon' {
        $config = @{ OriginInstance = 'evil;Password=X'; AuthMethod = 'W' }
        { New-ConnectionString -Config $config } | Should -Throw '*invalid characters*'
    }
}
