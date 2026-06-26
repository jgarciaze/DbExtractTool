@{
    Severity = @('Warning', 'Error')

    ExcludeRules = @(
        # Interactive scripts use Write-Host intentionally for colored console output
        'PSAvoidUsingWriteHost',
        # Positional parameters are acceptable for internal helper calls
        'PSAvoidUsingPositionalParameters',
        # Project convention: UTF-8 No BOM (except files with non-ASCII requiring BOM)
        'PSUseBOMForUnicodeEncodedFile',
        # New-* DDL generators return strings; they do not modify system state
        'PSUseShouldProcessForStateChangingFunctions',
        # Function names follow established project naming (e.g. Get-AllCrossDbDependencies)
        'PSUseSingularNouns',
        # Script-level params are accessed via $PSBoundParameters in interactive scripts
        'PSReviewUnusedParameter',
        # Variables used in sub-expressions or downstream scopes trigger false positives
        'PSUseDeclaredVarsMoreThanAssignments',
        # CLI password parameters are by design; SecureString conversion happens at input
        'PSAvoidUsingPlainTextForPassword'
    )

    Rules = @{
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1')
        }
    }
}
