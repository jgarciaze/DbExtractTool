# CHG041 -- Fix SecureString BSTR Memory Leak

## Problem

`Deploy-SqlExtract.ps1` (lines 180-182) converted a SecureString to plaintext for the connection string but never called `ZeroFreeBSTR()` to clear the BSTR from memory:

```powershell
$password = [Runtime.InteropServices.Marshal]::PtrToStringAuto(
    [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass))
```

The correct pattern already existed in `SqlExtractDependencies.psm1` (lines 249-252).

## Solution

Wrapped in try/finally with ZeroFreeBSTR, matching the Dependencies module pattern:

```powershell
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secPass)
try   { $password = [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr) }
finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
```

## Files Changed
- `Scripts/Deploy-SqlExtract.ps1` -- SecureString BSTR cleanup in `Get-DeployParameters`

## Test Result
215/215 Pester tests passing (no test impact -- interactive code path).
