#Requires -Version 5.1

<#
.SYNOPSIS
    Unit tests for SqlExtractPhased.psm1 — pure DDL generator functions (no SQL, no file I/O).
    Requires Pester 5.x.
#>

BeforeAll {
    Import-Module (Join-Path $PSScriptRoot '..\Modules\SqlExtractPhased.psd1') -Force
    Import-Module (Join-Path $PSScriptRoot '..\Modules\SqlExtractCore.psd1')  -Force

    # Helper: build a minimal column object for testing
    function script:New-TestColumn {
        param(
            [string]$ColumnName      = 'Id',
            [string]$DataTypeName    = 'int',
            [bool]  $is_nullable     = $false,
            [bool]  $is_identity     = $false,
            [int]   $seed_value      = 1,
            [int]   $increment_value = 1,
            [string]$computed_definition = $null,
            [bool]  $is_persisted    = $false,
            [int]   $max_length      = 4
        )
        [PSCustomObject]@{
            ColumnName           = $ColumnName
            DataTypeName         = $DataTypeName
            is_user_defined_type = 0
            is_nullable          = $is_nullable
            is_identity          = $is_identity
            seed_value           = $seed_value
            increment_value      = $increment_value
            computed_definition  = $computed_definition
            is_persisted         = $is_persisted
            max_length           = $max_length
        }
    }
}

# ============================================================
Describe 'New-TableDDLNoConstraints' {
# ============================================================

    It 'Contains CREATE TABLE with correct schema and table name' {
        $col    = New-TestColumn -ColumnName 'Id' -DataTypeName 'int'
        $result = New-TableDDLNoConstraints -SchemaName 'dbo' -TableName 'Orders' -Columns @($col)
        $result | Should -Match 'CREATE TABLE \[dbo\]\.\[Orders\]'
    }

    It 'NOT NULL column produces NOT NULL' {
        $col    = New-TestColumn -ColumnName 'Code' -DataTypeName 'varchar' -max_length 10 -is_nullable $false
        $result = New-TableDDLNoConstraints -SchemaName 'dbo' -TableName 'T' -Columns @($col)
        $result | Should -Match 'NOT NULL'
    }

    It 'Nullable column produces NULL (not NOT NULL)' {
        $col    = New-TestColumn -ColumnName 'Note' -DataTypeName 'nvarchar' -max_length 200 -is_nullable $true
        $result = New-TableDDLNoConstraints -SchemaName 'dbo' -TableName 'T' -Columns @($col)
        $result | Should -Match '\bNULL\b'
        $result | Should -Not -Match 'NOT NULL'
    }

    It 'Identity column produces IDENTITY(1,1)' {
        $col    = New-TestColumn -ColumnName 'Id' -DataTypeName 'int' -is_identity $true -seed_value 1 -increment_value 1
        $result = New-TableDDLNoConstraints -SchemaName 'dbo' -TableName 'T' -Columns @($col)
        $result | Should -Match 'IDENTITY\(1,1\)'
    }

    It 'Computed column uses AS keyword' {
        $col = [PSCustomObject]@{
            ColumnName          = 'FullName'
            computed_definition = '([FirstName] + '' '' + [LastName])'
            is_persisted        = $false
            DataTypeName        = 'nvarchar'
            is_user_defined_type = 0
            is_nullable         = $true
            is_identity         = $false
            max_length          = -1
        }
        $result = New-TableDDLNoConstraints -SchemaName 'dbo' -TableName 'T' -Columns @($col)
        $result | Should -Match '\[FullName\] AS'
    }

    It 'PERSISTED computed column includes PERSISTED keyword' {
        $col = [PSCustomObject]@{
            ColumnName          = 'Total'
            computed_definition = '([Qty] * [Price])'
            is_persisted        = $true
            DataTypeName        = 'decimal'
            is_user_defined_type = 0
            is_nullable         = $true
            is_identity         = $false
            max_length          = 9
        }
        $result = New-TableDDLNoConstraints -SchemaName 'dbo' -TableName 'T' -Columns @($col)
        $result | Should -Match 'PERSISTED'
    }

    It 'Multiple columns all appear in output' {
        $cols = @(
            New-TestColumn -ColumnName 'Id'   -DataTypeName 'int'
            New-TestColumn -ColumnName 'Name' -DataTypeName 'nvarchar' -max_length 100 -is_nullable $true
        )
        $result = New-TableDDLNoConstraints -SchemaName 'dbo' -TableName 'T' -Columns $cols
        $result | Should -Match '\[Id\]'
        $result | Should -Match '\[Name\]'
    }
}

# ============================================================
Describe 'New-PrimaryKeyDDL' {
# ============================================================

    It 'Contains ADD CONSTRAINT PRIMARY KEY CLUSTERED' {
        $result = New-PrimaryKeyDDL -SchemaName 'dbo' -TableName 'Orders' -ConstraintName 'PK_Orders' -KeyColumns '[Id] ASC' -IndexType 'CLUSTERED'
        $result | Should -Match 'PRIMARY KEY CLUSTERED'
    }

    It 'Contains ADD CONSTRAINT PRIMARY KEY NONCLUSTERED' {
        $result = New-PrimaryKeyDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'PK_T' -KeyColumns '[Id]' -IndexType 'NONCLUSTERED'
        $result | Should -Match 'PRIMARY KEY NONCLUSTERED'
    }

    It 'Correct table name referenced in ALTER TABLE' {
        $result = New-PrimaryKeyDDL -SchemaName 'dbo' -TableName 'Invoices' -ConstraintName 'PK_Inv' -KeyColumns '[Id]' -IndexType 'CLUSTERED'
        $result | Should -Match 'ALTER TABLE \[dbo\]\.\[Invoices\]'
    }

    It 'Constraint name included in output' {
        $result = New-PrimaryKeyDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'PK_MyPK' -KeyColumns '[Id]' -IndexType 'CLUSTERED'
        $result | Should -Match '\[PK_MyPK\]'
    }
}

# ============================================================
Describe 'New-UniqueConstraintDDL' {
# ============================================================

    It 'Contains UNIQUE keyword' {
        $result = New-UniqueConstraintDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'UQ_T_Code' -KeyColumns '[Code]' -IndexType 'NONCLUSTERED'
        $result | Should -Match 'UNIQUE'
    }

    It 'Correct table and constraint names' {
        $result = New-UniqueConstraintDDL -SchemaName 'dbo' -TableName 'Products' -ConstraintName 'UQ_Prod_SKU' -KeyColumns '[SKU]' -IndexType 'NONCLUSTERED'
        $result | Should -Match '\[Products\]'
        $result | Should -Match '\[UQ_Prod_SKU\]'
    }

    It 'CLUSTERED variant uses CLUSTERED keyword' {
        $result = New-UniqueConstraintDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'UQ' -KeyColumns '[X]' -IndexType 'CLUSTERED'
        $result | Should -Match 'UNIQUE CLUSTERED'
    }
}

# ============================================================
Describe 'New-CheckConstraintDDL' {
# ============================================================

    It 'Contains CHECK keyword' {
        $result = New-CheckConstraintDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'CK_T_Qty' -Definition '([Qty] > 0)'
        $result | Should -Match 'CHECK'
    }

    It 'Definition expression is present in output' {
        $result  = New-CheckConstraintDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'CK' -Definition '([Status] IN (0,1,2))'
        $pattern = [regex]::Escape('([Status] IN (0,1,2))')
        $result | Should -Match $pattern
    }

    It 'Correct table and constraint names' {
        $result = New-CheckConstraintDDL -SchemaName 'sales' -TableName 'Orders' -ConstraintName 'CK_Orders_Status' -Definition '([Status] >= 0)'
        $result | Should -Match '\[Orders\]'
        $result | Should -Match '\[CK_Orders_Status\]'
    }
}

# ============================================================
Describe 'New-DefaultConstraintDDL' {
# ============================================================

    It 'Contains DEFAULT keyword' {
        $result = New-DefaultConstraintDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'DF_T_Active' -ColumnName 'IsActive' -Definition '((1))'
        $result | Should -Match 'DEFAULT'
    }

    It 'Column name appears in FOR clause' {
        $result = New-DefaultConstraintDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'DF' -ColumnName 'CreatedDate' -Definition '(getdate())'
        $result | Should -Match 'FOR \[CreatedDate\]'
    }

    It 'Definition value is present in output' {
        $result  = New-DefaultConstraintDDL -SchemaName 'dbo' -TableName 'T' -ConstraintName 'DF' -ColumnName 'Col' -Definition '((0))'
        $pattern = [regex]::Escape('((0))')
        $result | Should -Match $pattern
    }
}

# ============================================================
Describe 'New-IndexDDL' {
# ============================================================

    It 'NONCLUSTERED index contains CREATE NONCLUSTERED INDEX' {
        $idx = [PSCustomObject]@{
            IndexName       = 'IX_Orders_CustomerId'
            IndexType       = 'NONCLUSTERED'
            is_unique       = $false
            KeyColumns      = '[CustomerId] ASC'
            IncludedColumns = $null
            FilterDefinition = $null
        }
        $result = New-IndexDDL -SchemaName 'dbo' -TableName 'Orders' -Index $idx
        $result | Should -Match 'CREATE NONCLUSTERED INDEX'
    }

    It 'CLUSTERED index contains CREATE CLUSTERED INDEX' {
        $idx = [PSCustomObject]@{
            IndexName='IX'; IndexType='CLUSTERED'; is_unique=$false
            KeyColumns='[Id] ASC'; IncludedColumns=$null; FilterDefinition=$null
        }
        New-IndexDDL -SchemaName 'dbo' -TableName 'T' -Index $idx | Should -Match 'CREATE CLUSTERED INDEX'
    }

    It 'UNIQUE index contains CREATE UNIQUE' {
        $idx = [PSCustomObject]@{
            IndexName='IX'; IndexType='NONCLUSTERED'; is_unique=$true
            KeyColumns='[Code] ASC'; IncludedColumns=$null; FilterDefinition=$null
        }
        New-IndexDDL -SchemaName 'dbo' -TableName 'T' -Index $idx | Should -Match 'CREATE UNIQUE'
    }

    It 'Columnstore index contains COLUMNSTORE' {
        $idx = [PSCustomObject]@{
            IndexName='IX_CS'; IndexType='NONCLUSTERED COLUMNSTORE'; is_unique=$false
            KeyColumns=$null; IncludedColumns=$null; FilterDefinition=$null
        }
        New-IndexDDL -SchemaName 'dbo' -TableName 'T' -Index $idx | Should -Match 'COLUMNSTORE'
    }

    It 'Index name and table name appear in output' {
        $idx = [PSCustomObject]@{
            IndexName='IX_MyIndex'; IndexType='NONCLUSTERED'; is_unique=$false
            KeyColumns='[X]'; IncludedColumns=$null; FilterDefinition=$null
        }
        $result = New-IndexDDL -SchemaName 'dbo' -TableName 'Customers' -Index $idx
        $result | Should -Match '\[IX_MyIndex\]'
        $result | Should -Match '\[Customers\]'
    }

    It 'INCLUDE clause appears when IncludedColumns is provided' {
        $idx = [PSCustomObject]@{
            IndexName='IX'; IndexType='NONCLUSTERED'; is_unique=$false
            KeyColumns='[Id]'; IncludedColumns='[Name],[Email]'; FilterDefinition=$null
        }
        New-IndexDDL -SchemaName 'dbo' -TableName 'T' -Index $idx | Should -Match 'INCLUDE'
    }

    It 'WHERE clause appears when FilterDefinition is provided' {
        $idx = [PSCustomObject]@{
            IndexName='IX'; IndexType='NONCLUSTERED'; is_unique=$false
            KeyColumns='[Id]'; IncludedColumns=$null; FilterDefinition='([IsActive] = 1)'
        }
        New-IndexDDL -SchemaName 'dbo' -TableName 'T' -Index $idx | Should -Match 'WHERE'
    }
}
