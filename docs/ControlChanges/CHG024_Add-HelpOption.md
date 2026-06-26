# CHG024 – Add -Help Option to All .ps1 Scripts

## Context

CHG023 added CLI parameter support to all three scripts. This change adds a `-Help` switch to each script that prints a full parameter reference — what each option does, valid values, when to use it, and complete command-line examples — then exits immediately without connecting to SQL Server or prompting for input.

## Changes Per Script

### DBobjectExtract.ps1

1. `[switch]$Help` added to `param()` block
2. `Show-Help` function added in a new `#region Help` block (after Import-Module lines)
3. `if ($Help) { Show-Help; return }` guard added before `Write-Banner` in the main orchestration region

Covers all 15 parameters: `-Instance` `-AuthMethod` `-Username` `-Password` `-TrustCert` `-Mode` `-AnalysisDatabases` `-ExtractionMethod` `-Database` `-ExcludeDatabases` `-ObjectTypes` `-ObjectTypeSelection` `-ObjectBody` `-OutputPath` `-ExportManifest`

### Deploy-SqlExtract.ps1

Same three changes. Guard placed before `Main` call at the bottom of the script.

Covers all 11 parameters: `-Instance` `-AuthMethod` `-Username` `-Password` `-TrustCert` `-SourcePath` `-DeployScope` `-Database` `-Databases` `-UseManifest` `-DryRun`

### InteractiveExtract.ps1

Same three changes. Guard placed before `Write-Banner` in the main orchestration region.

Covers all 11 parameters: `-Instance` `-AuthMethod` `-Username` `-Password` `-TrustCert` `-ExtractionMethod` `-Database` `-ObjectTypes` `-ObjectTypeSelection` `-ObjectBody` `-OutputPath`

## Help Output Format

```
=================================================================  (Cyan)
  ScriptName.ps1  --  HELP                                         (Cyan)
=================================================================

USAGE                                                              (Cyan)
  .\script.ps1 [parameters]                                        (Gray)

SECTION HEADER                                                     (Cyan)
  -ParamName  <values>       constraint                            (Yellow + White)
      Description line                                             (White)
      When to use: ...                                             (White)

EXAMPLES                                                           (Cyan)
  # comment                                                        (DarkGray)
  .\script.ps1 -Param ...                                          (Gray)
=================================================================  (Cyan)
```

## Usage

```powershell
.\DBobjectExtract.ps1 -Help
.\Deploy-SqlExtract.ps1 -Help
.\InteractiveExtract.ps1 -Help
```

Script exits cleanly after printing. No SQL connection is attempted.
