# CHG043 -- CI/CD Pipeline Hardening

## Problems

1. `azure-pipelines.yml` had `continueOnError: true` on the Pester step -- test failures did not block PR merges.
2. No code coverage metrics collected or published.
3. No PSScriptAnalyzer settings file -- pipeline used default rules only.
4. No `.editorconfig` for consistent formatting.
5. `Deploy-SqlExtract.ps1` used `CommandTimeout = 120` while `Invoke-FastQuery` in Core used 600 -- inconsistent and can timeout on large schemas.

## Solutions

### Pipeline (azure-pipelines.yml)
- Removed `continueOnError: true` from Pester step
- Added `$result = Invoke-Pester` with PassThru + exit-code check on `FailedCount`
- Enabled Pester `CodeCoverage` targeting all 3 `.psm1` modules
- Added `PublishBuildArtifacts` step for `CoverageResults.xml`
- Updated PSScriptAnalyzer step to reference `PSScriptAnalyzerSettings.psd1` when present

### Configuration Files
- Created `.editorconfig`: UTF-8, CRLF, 4-space indent for PowerShell, 2-space for YAML/Markdown
- Created `PSScriptAnalyzerSettings.psd1`: excludes `PSAvoidUsingWriteHost` and `PSAvoidUsingPositionalParameters`; targets PowerShell 5.1 syntax compatibility

### CommandTimeout
- Changed `Invoke-SqlDDL` timeout from 120 to 600 seconds (consistent with Core's `Invoke-FastQuery`)

## Files Changed
- `azure-pipelines.yml` -- fail gate, coverage, analyzer settings reference
- `.editorconfig` -- new file
- `PSScriptAnalyzerSettings.psd1` -- new file
- `Scripts/Deploy-SqlExtract.ps1` -- CommandTimeout 120 -> 600

## Test Result
215/215 Pester tests passing.
