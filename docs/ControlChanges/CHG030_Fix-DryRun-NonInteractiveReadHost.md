# CHG030 — Fix: DryRun Read-Host Error in Non-Interactive Mode

**Date:** 2026-03-12
**Author:** Jonathan Garcia
**Files Changed:** `Scripts/Deploy-SqlExtract.ps1`
**Pester Impact:** 0 regressions (170/170 passing after fix)

---

## Problem

When `Deploy-SqlExtract.ps1` is invoked non-interactively with all required parameters
(`-Instance`, `-SourcePath`, `-DeployScope`, etc.) but **without** the `-DryRun` switch,
the script threw the following error:

```
Read-Host : Windows PowerShell is in NonInteractive mode.
Read and Prompt functionality is not available.
At Deploy-SqlExtract.ps1:330 char:22
+         $dryChoice = Read-Host "Dry run? Y / [N]"
```

**Root cause:**

`-DryRun` is a `[switch]` parameter. When not passed, its value is `$false` (a
`SwitchParameter` with `IsPresent = $false`). The original guard in `Get-DeployParameters`
was:

```powershell
if ($P.DryRun) {
    $dryRun = $P.DryRun   # only true when switch IS passed
} else {
    $dryChoice = Read-Host "Dry run? Y / [N]"  # hit even in non-interactive CLI runs
}
```

Because `$false` is falsy, the `else` branch always ran when `-DryRun` was not explicitly
provided — including in fully parameterized non-interactive CLI invocations. Under
`$ErrorActionPreference = 'Continue'`, the `Read-Host` exception was swallowed and
`$dryRun` defaulted to `$false`, so the deployment still worked — but the error message
was printed.

---

## Fix

### Change 1 — `Invoke-DeploymentMain` (line ~895)

Use `$DryRun.IsPresent` to distinguish "switch explicitly passed" (`$true`) from
"switch not passed" (`$null`):

```powershell
# Before
DryRun = $DryRun

# After
DryRun = if ($DryRun.IsPresent) { $true } else { $null }
```

### Change 2 — `Get-DeployParameters` (lines ~326-337)

Use a three-way check:
1. `$P.DryRun` is non-null → switch was explicitly set, use its value.
2. `$P.Instance` is provided → CLI mode, default DryRun to `$false` silently.
3. Neither → fully interactive mode, prompt with `Read-Host`.

```powershell
# Before
if ($P.DryRun) {
    $dryRun = $P.DryRun
} else {
    Write-Host ""
    $dryChoice = Read-Host "Dry run? Y / [N]"
    if (-not $dryChoice) { $dryChoice = 'N' }
    $dryRun = ($dryChoice.Substring(0,1).ToUpper() -eq 'Y')
}

# After
if ($null -ne $P.DryRun) {
    # Explicitly set via -DryRun switch
    $dryRun = [bool]$P.DryRun
} elseif ($P.Instance) {
    # CLI mode (Instance was provided) — -DryRun was not passed, default to false
    $dryRun = $false
} else {
    Write-Host ""
    $dryChoice = Read-Host "Dry run? Y / [N]"
    if (-not $dryChoice) { $dryChoice = 'N' }
    $dryRun = ($dryChoice.Substring(0,1).ToUpper() -eq 'Y')
}
```

---

## Behavior After Fix

| Invocation | DryRun Result | Prompt? |
|------------|--------------|---------|
| `.\Deploy-SqlExtract.ps1 -Instance ... -DryRun` | `$true` | No |
| `.\Deploy-SqlExtract.ps1 -Instance ... ` (no -DryRun) | `$false` | No |
| `.\Deploy-SqlExtract.ps1` (fully interactive) | Prompted | Yes |

---

## Verified By

Deploy trial runs 3–8 completed without `Read-Host` error:
- Run 3: Flat / Single / Live — 4 scripts, 0 failures
- Run 4: Flat / List / Live — 6 scripts, 0 failures
- Run 5: Flat / All / Live — 6 scripts, 0 failures
- Run 6: Manifest / Single / Live — 4 scripts, 0 failures
- Run 7: Manifest / List / Live — 6 scripts, 0 failures
- Run 8: Manifest / All / Live — 6 scripts, 0 failures
