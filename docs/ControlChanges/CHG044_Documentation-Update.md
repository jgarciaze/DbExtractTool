# CHG044 -- Documentation Update

## Problem

1. CHANGELOG.md only covered CHG001-CHG024 -- 15 post-release changes (CHG025-CHG039) were undocumented.
2. No security documentation in ARCHITECTURE.md.
3. No CHG docs for the v1.1.0 deployment-readiness changes.

## Solution

- Updated `CHANGELOG.md` with v1.0.1 (CHG025-CHG039) and v1.1.0 (CHG040-CHG044) sections
- Added Security Practices section to `ARCHITECTURE.md`
- Created CHG040-CHG044 control change documents

## Files Changed
- `CHANGELOG.md` -- added v1.0.1 and v1.1.0 sections
- `docs/ARCHITECTURE.md` -- added Security Practices section
- `docs/ControlChanges/CHG040_Security-Input-Validation.md` -- new
- `docs/ControlChanges/CHG041_Fix-SecureString-BSTR-Leak.md` -- new
- `docs/ControlChanges/CHG042_Add-CmdletBinding-And-Export-Fix.md` -- new
- `docs/ControlChanges/CHG043_CICD-Hardening.md` -- new
- `docs/ControlChanges/CHG044_Documentation-Update.md` -- new (this file)
