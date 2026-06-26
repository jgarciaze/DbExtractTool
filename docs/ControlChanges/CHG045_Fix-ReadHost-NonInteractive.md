# CHG045 — Fix Read-Host Throws in NonInteractive Mode (All Scripts)

## Problem

When any of the three scripts (`DBobjectExtract.ps1`, `Deploy-SqlExtract.ps1`,
`InteractiveExtract.ps1`) are invoked in `-NonInteractive` PowerShell mode with
**some optional parameters omitted** (e.g. `-AuthMethod`, `-TrustCert`, `-Mode`),
the script enters the interactive prompts branch of `Get-ExtractionParameters` /
`Get-DeployParameters` and calls `Read-Host`. PowerShell's `Read-Host` throws
`PSInvalidOperationException` in NonInteractive mode, producing visible error output:

```
Read-Host : Windows PowerShell is in NonInteractive mode.
Read and Prompt functionality is not available.
```

## Root Cause

All three scripts define optional parameters with default empty strings:
```powershell
[string]$AuthMethod = ''   # W or S
[string]$TrustCert  = ''   # Y or N
```

Inside `Get-ExtractionParameters`, the guard is:
```powershell
if ($P.AuthMethod) {   # empty string → falsy
    $config.AuthMethod = $P.AuthMethod.Trim().ToUpper()
} else {
    $authChoice = Read-Host "..."   # fires when param not explicitly passed
}
```

Empty string is falsy in PowerShell, so any parameter with an implicit default
falls through to `Read-Host` — which throws in NonInteractive mode. The scripts
completed successfully (defaults applied via try/catch pattern) but printed error
messages to the output stream on every NonInteractive invocation with default params.

## Fix

Added a `Read-HostSafe` wrapper function to each of the three scripts, immediately
after module imports:

```powershell
# NonInteractive-safe wrapper for Read-Host (throws in -NonInteractive mode)
function Read-HostSafe {
    param([string]$Prompt = '')
    try { Microsoft.PowerShell.Utility\Read-Host $Prompt } catch { '' }
}
```

`Deploy-SqlExtract.ps1` uses `Read-Host -AsSecureString` for password prompts, so
its helper includes SecureString support:

```powershell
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
```

All call sites (`Read-Host "..."`) were replaced with `Read-HostSafe "..."` using
global replace. The helper's internal body uses the fully-qualified cmdlet name
`Microsoft.PowerShell.Utility\Read-Host` so the global replace did not affect it.

## Files Changed

| File | Change |
|------|--------|
| `Scripts\DBobjectExtract.ps1` | Added `Read-HostSafe` helper; replaced all 20 `Read-Host "` calls |
| `Scripts\Deploy-SqlExtract.ps1` | Added `Read-HostSafe` helper (SecureString variant); replaced all 14 `Read-Host "` calls including `-AsSecureString` |
| `Scripts\InteractiveExtract.ps1` | Added `Read-HostSafe` helper; replaced all 9 `Read-Host "` calls |
| `Tests\Scripts.Tests.ps1` | New test file: 6 static analysis tests verifying helper presence and no bare `Read-Host "` calls |
| `CHANGELOG.md` | Added v1.1.1 section with CHG045 entry |

## Verification

Before fix — NonInteractive invocation with optional params omitted:
```
Read-Host : Windows PowerShell is in NonInteractive mode.
Read and Prompt functionality is not available.
At DBobjectExtract.ps1:213 char:23
```

After fix — same invocation produces clean output, zero `Read-Host` errors.

## Pattern Consistency

This is the same fix applied to `Invoke-CrossDbAvailabilityCheck` in CHG039
(`Read-Host` → `try { Read-Host } catch { '' }`), now applied comprehensively
to all interactive prompt paths in all three scripts.
