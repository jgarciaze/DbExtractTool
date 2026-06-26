# CHG025 – Fix Stale Script Names, Paths, and Author References

## Context

After the initial project was published to `C:\DbExtractTool`, several stale references remained
from the development environment:

- Old script filenames embedded in comment headers and help text
  (`DBobjectExtract_WithDependencies.ps1`, `InteractiveDBobject_Extract.ps1`)
- `FromClaude\` development folder paths in documentation and historical change log files
- `Author = 'Intermex'` in all three `.psd1` module manifests

This change removes all stale references so the published codebase is internally consistent
and ready for the Azure DevOps repository.

---

## Changes Made

### GROUP 1 — `Scripts\DBobjectExtract.ps1` (11 occurrences)

All references to the old filename `DBobjectExtract_WithDependencies.ps1` replaced with
`DBobjectExtract.ps1` — including the comment header (line 3) and all 10 occurrences
in the inline help text block.

---

### GROUP 2 — `Scripts\InteractiveExtract.ps1` (10 occurrences)

- 9 occurrences of `InteractiveDBobject_Extract.ps1` → `InteractiveExtract.ps1`
  (comment header + inline help text)
- 1 cross-reference to `DBobjectExtract_WithDependencies.ps1` → `DBobjectExtract.ps1`
  (in the help text that points users to the full extraction script)

---

### GROUP 3 — `Scripts\Deploy-SqlExtract.ps1` (1 occurrence)

Cross-reference in help text: `DBobjectExtract_WithDependencies.ps1` → `DBobjectExtract.ps1`

---

### GROUP 4 — `Modules\*.psd1` — Author field (3 files)

| File | Field | Before | After |
|---|---|---|---|
| `SqlExtractCore.psd1` | `Author` | `'Intermex'` | `'Jonathan Garcia'` |
| `SqlExtractPhased.psd1` | `Author` | `'Intermex'` | `'Jonathan Garcia'` |
| `SqlExtractDependencies.psd1` | `Author` | `'Intermex'` | `'Jonathan Garcia'` |

---

### GROUP 5 — `docs\ARCHITECTURE.md`

All occurrences of `FromClaude/` replaced with `DbExtractTool/` to reflect the published
project folder structure.

---

### GROUP 6 — `docs\Deploy-SqlExtract.README.md`

`FromClaude/` path references replaced with `DbExtractTool/`.

---

### GROUP 7 — `docs\ControlChanges\CHG010` through `CHG020` (historical change logs)

Path prefixes in the historical control change records updated to reflect the published location:

| Old pattern | New pattern |
|---|---|
| `FromClaude\DBobjectExtract_WithDependencies.ps1` | `Scripts\DBobjectExtract.ps1` |
| `FromClaude\Deploy-SqlExtract.ps1` | `Scripts\Deploy-SqlExtract.ps1` |
| `FromClaude\Modules\SqlExtractCore.psm1` | `Modules\SqlExtractCore.psm1` |
| `FromClaude\Modules\SqlExtractPhased.psm1` | `Modules\SqlExtractPhased.psm1` |
| `FromClaude\Modules\SqlExtractDependencies.psm1` | `Modules\SqlExtractDependencies.psm1` |
| `FromClaude\` (remaining) | `DbExtractTool\` |
| `FromClaude/` (remaining) | `DbExtractTool/` |

---

## Verification

```powershell
# Confirm no stale references remain
Select-String -Path 'C:\DbExtractTool' -Recurse `
    -Pattern 'DBobjectExtract_WithDependencies|InteractiveDBobject_Extract|FromClaude|Intermex'
# Expected: 0 results

# Confirm author field updated in all manifests
Select-String -Path 'C:\DbExtractTool\Modules' -Pattern 'Jonathan Garcia'
# Expected: 3 results (one per .psd1)
```
