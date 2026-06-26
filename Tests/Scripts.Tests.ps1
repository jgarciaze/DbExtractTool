#Requires -Version 5.1

<#
.SYNOPSIS
    Script-level static analysis tests for DBobjectExtract.ps1,
    Deploy-SqlExtract.ps1, and InteractiveExtract.ps1.
    No SQL connection required — tests validate code structure and safety patterns.
#>

BeforeAll {
    $script:scriptRoot = Join-Path $PSScriptRoot '..\Scripts'
}

# ============================================================
Describe 'Read-HostSafe — NonInteractive guard (CHG045)' {
# ============================================================

    It 'DBobjectExtract.ps1 defines Read-HostSafe helper' {
        $content = Get-Content (Join-Path $script:scriptRoot 'DBobjectExtract.ps1') -Raw
        $content | Should -Match 'function Read-HostSafe'
    }

    It 'DBobjectExtract.ps1 has no bare Read-Host calls' {
        $content = Get-Content (Join-Path $script:scriptRoot 'DBobjectExtract.ps1') -Raw
        # All call sites must use Read-HostSafe; only the helper body uses the
        # fully-qualified Microsoft.PowerShell.Utility\Read-Host form
        $content | Should -Not -Match 'Read-Host "'
    }

    It 'Deploy-SqlExtract.ps1 defines Read-HostSafe helper' {
        $content = Get-Content (Join-Path $script:scriptRoot 'Deploy-SqlExtract.ps1') -Raw
        $content | Should -Match 'function Read-HostSafe'
    }

    It 'Deploy-SqlExtract.ps1 has no bare Read-Host calls' {
        $content = Get-Content (Join-Path $script:scriptRoot 'Deploy-SqlExtract.ps1') -Raw
        $content | Should -Not -Match 'Read-Host "'
    }

    It 'InteractiveExtract.ps1 defines Read-HostSafe helper' {
        $content = Get-Content (Join-Path $script:scriptRoot 'InteractiveExtract.ps1') -Raw
        $content | Should -Match 'function Read-HostSafe'
    }

    It 'InteractiveExtract.ps1 has no bare Read-Host calls' {
        $content = Get-Content (Join-Path $script:scriptRoot 'InteractiveExtract.ps1') -Raw
        $content | Should -Not -Match 'Read-Host "'
    }
}

# ============================================================
Describe 'Script structure — Help switch' {
# ============================================================

    It 'DBobjectExtract.ps1 declares -Help switch parameter' {
        $content = Get-Content (Join-Path $script:scriptRoot 'DBobjectExtract.ps1') -Raw
        $content | Should -Match '\[switch\]\$Help'
    }

    It 'Deploy-SqlExtract.ps1 declares -Help switch parameter' {
        $content = Get-Content (Join-Path $script:scriptRoot 'Deploy-SqlExtract.ps1') -Raw
        $content | Should -Match '\[switch\]\$Help'
    }

    It 'InteractiveExtract.ps1 declares -Help switch parameter' {
        $content = Get-Content (Join-Path $script:scriptRoot 'InteractiveExtract.ps1') -Raw
        $content | Should -Match '\[switch\]\$Help'
    }
}

# ============================================================
Describe 'Script structure — Assert-Safe call sites (CHG040)' {
# ============================================================

    It 'DBobjectExtract.ps1 imports SqlExtractCore module (provides Assert-Safe*)' {
        $content = Get-Content (Join-Path $script:scriptRoot 'DBobjectExtract.ps1') -Raw
        $content | Should -Match 'SqlExtractCore'
    }

    It 'Deploy-SqlExtract.ps1 imports SqlExtractCore module (provides Assert-Safe*)' {
        $content = Get-Content (Join-Path $script:scriptRoot 'Deploy-SqlExtract.ps1') -Raw
        $content | Should -Match 'SqlExtractCore'
    }
}
