# CHG023 – Add CLI Parameter Support to All .ps1 Scripts

## Context

All three scripts required full interactive input on every run with no way to automate or script them. This change adds a `param()` block to each script and modifies the parameter-collection functions to accept a `[hashtable]$P` argument. When a parameter is supplied via the CLI, the corresponding prompt is skipped. When it is omitted, the script falls through to the existing interactive prompt — fully backward compatible.

## Rule: Provide → skip prompt. Omit → interactive as before.

## Files Changed

### DBobjectExtract.ps1

**New `param()` block (top of script):**

| Parameter | Type | Valid Values | Prompt # |
|---|---|---|---|
| `-Instance` | string | server / server\instance | 1 |
| `-AuthMethod` | string | W / S | 2 |
| `-Username` | string | any | 2a |
| `-Password` | string | any | 2b |
| `-TrustCert` | string | Y / N | 3 |
| `-Mode` | string | E / D | 4 |
| `-AnalysisDatabases` | string | comma-separated or blank | 4a |
| `-ExtractionMethod` | string | D / S / M | 5 |
| `-Database` | string | any DB name | 5a |
| `-ExcludeDatabases` | string | comma-separated or blank | 5b |
| `-ObjectTypes` | string | A / R / P / S | 6 |
| `-ObjectTypeSelection` | string | comma-separated 1-8 | 6a |
| `-ObjectBody` | string | F / E | 7 |
| `-OutputPath` | string | valid path | 8 |
| `-ExportManifest` | string | Y / N | 9 |

**Modified:** `Get-ExtractionParameters` now accepts `param([hashtable]$P = @{})`. Every prompt wrapped with `if ($P.Key) { use value } else { Read-Host... }`.

**Updated call site:** `$config = Get-ExtractionParameters -P @{ Instance = $Instance; ... }`

---

### Deploy-SqlExtract.ps1

**New `param()` block (top of script):**

| Parameter | Type | Valid Values | Prompt # |
|---|---|---|---|
| `-Instance` | string | server / server\instance | 1 |
| `-AuthMethod` | string | W / S | 2 |
| `-Username` | string | any | 2a |
| `-Password` | string | any | 2b |
| `-TrustCert` | string | Y / N | 3 |
| `-SourcePath` | string | valid existing path | 4 |
| `-DeployScope` | string | A / S / L | 5a |
| `-Database` | string | single DB name (scope S) | 5b |
| `-Databases` | string | comma-separated (scope L) | 5c |
| `-UseManifest` | string | Y / N | 5d |
| `-DryRun` | switch | (present = dry run) | 6 |

> `-DryRun` is a `[switch]` — passing it activates dry-run mode without needing a value. Absent = no dry run.

When `-DeployScope` is supplied, the entire interactive scope+manifest selection loop is bypassed. Folder-existence validation for `-Database`/`-Databases` is skipped (caller is responsible).

**Modified:** `Get-DeployParameters` now accepts `param([hashtable]$P = @{})`.

**Updated call site:** `$config = Get-DeployParameters -P @{ Instance = $Instance; ... }`

---

### InteractiveExtract.ps1

**New `param()` block (top of script):**

| Parameter | Type | Valid Values | Prompt # |
|---|---|---|---|
| `-Instance` | string | server / server\instance | 1 |
| `-AuthMethod` | string | W / S | 2 |
| `-Username` | string | any | 2a |
| `-Password` | string | any | 2b |
| `-TrustCert` | string | Y / N | 3 |
| `-ExtractionMethod` | string | S / A | 4 |
| `-Database` | string | any DB name | 4a |
| `-ObjectTypes` | string | A / R / P / S | 5 |
| `-ObjectTypeSelection` | string | comma-separated 1-8 | 5a |
| `-ObjectBody` | string | F / E | 6 |
| `-OutputPath` | string | valid path | 7 |

**Modified:** `Get-ExtractionParameters` now accepts `param([hashtable]$P = @{})`.

**Updated call site:** `$config = Get-ExtractionParameters -P @{ Instance = $Instance; ... }`

---

## Usage Examples

```powershell
# Non-interactive mock extraction (SQL auth)
.\DBobjectExtract.ps1 `
    -Instance "SQLDEV01" -AuthMethod S -Username sa -Password "MyPass" `
    -Mode E -ExtractionMethod M -Database "WireSearch" `
    -ObjectTypes A -ObjectBody F -OutputPath "C:\Output\WireSearch"

# Dependency-aware extraction, exclude system DBs
.\DBobjectExtract.ps1 `
    -Instance "SQLDEV01" -Mode E -ExtractionMethod D `
    -ExcludeDatabases "master,model,msdb,tempdb" `
    -OutputPath "C:\Output\AllDbs"

# Deploy single DB, dry run
.\Deploy-SqlExtract.ps1 `
    -Instance "SQLDEV01" -SourcePath "C:\Output\WireSearch" `
    -DeployScope S -Database "WireSearch" -DryRun

# Interactive as before (no params)
.\DBobjectExtract.ps1
.\Deploy-SqlExtract.ps1
.\InteractiveExtract.ps1
```
