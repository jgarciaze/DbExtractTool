# CHG042 -- Add [CmdletBinding()] to All Functions + Export Reconciliation

## Problem

1. `CLAUDE.md` stated "All exported functions use `[CmdletBinding()]`" but zero functions had the attribute.
2. `Repair-ObjectDefinitionName` was called from `SqlExtractPhased.psm1` but was missing from `SqlExtractCore.psd1` FunctionsToExport.
3. `SqlExtractDependencies.psm1` contained non-ASCII characters (em dashes, arrows) in comments. With BOM removed for project encoding consistency, PowerShell 5.1 failed to parse these under its default ANSI code page.

## Solution

### CmdletBinding
Added `[CmdletBinding()]` to all 69 exported functions:
- SqlExtractCore.psm1: 47 functions (including 2 new Assert-* from CHG040)
- SqlExtractPhased.psm1: 8 functions
- SqlExtractDependencies.psm1: 14 functions

For parameterless functions (query generators, `Write-Banner`), added `[CmdletBinding()] param()`.
For functions with existing `param()` blocks, added `[CmdletBinding()]` before `param()`.

This is purely additive -- enables `-Verbose`, `-Debug`, `-ErrorAction` without changing behavior.

### Export Fix
Added `Repair-ObjectDefinitionName` to `SqlExtractCore.psd1` FunctionsToExport.

### Non-ASCII Fix
Replaced non-ASCII characters in `SqlExtractDependencies.psm1`:
- Em dash (U+2014) -> `--`
- Right arrow (U+2192) -> `->`
- Middle dot (U+00B7) -> `*`

This allows the file to be UTF-8 No BOM (project convention) while remaining parseable by PowerShell 5.1.

## Files Changed
- `Modules/SqlExtractCore.psm1` -- [CmdletBinding()] on 47 functions
- `Modules/SqlExtractCore.psd1` -- added Repair-ObjectDefinitionName to exports
- `Modules/SqlExtractPhased.psm1` -- [CmdletBinding()] on 8 functions
- `Modules/SqlExtractDependencies.psm1` -- [CmdletBinding()] on 14 functions, non-ASCII replacement, BOM removed

## Test Result
215/215 Pester tests passing.
