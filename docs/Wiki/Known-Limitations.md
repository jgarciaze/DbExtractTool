# Known Limitations

These are documented behaviors that are not bugs in the extraction or deployment
tool itself, but constraints arising from the SQL Server environment, schema state,
or deployment strategy.

---

## 1. Linked Server Objects

**What happens:** Stored procedures and views that reference objects through linked
servers will fail to deploy on any target environment where those linked servers are
not configured.

**Why:** The extraction tool faithfully reproduces the source object definition,
including all linked server references. SQL Server validates linked server references
at object creation time. If the linked server does not exist on the target, the
`CREATE PROCEDURE` or `CREATE VIEW` statement fails.

**Error pattern:**
```
Error: Could not find server '<name>' in sys.servers.
Error: The OLE DB provider "..." for linked server "..." does not contain the table "...".
```

**Workaround:** Configure the same linked server names on the target instance before
deployment, or accept these failures as environment-specific and filter them out of
the error summary.

---

## 2. Cross-Database References to Non-Deployed Databases

**What happens:** Objects that use 3-part names (`OtherDB.dbo.TableName`) to
reference a database that was excluded from extraction or has not yet been deployed
will fail with `Invalid object name`.

**Why:** The deploy tool deploys only what was extracted. If a database was excluded
via `-ExcludeDatabases` or not yet deployed in the current run, 3-part references
from other databases to it will fail.

**Workaround:** Either deploy all referenced databases together, or ensure databases
referenced by 3-part names are deployed first.

---

## 3. Deploy Requires a Fresh Target

**What happens:** If a database already exists on the target server with the same
objects, re-running the deploy tool will produce `object already exists` errors.

**Why:** The deploy tool uses `CREATE TABLE`, `CREATE PROCEDURE`, etc. — not
`CREATE OR ALTER` or `DROP IF EXISTS`. It creates the database if absent, but does
not drop or recreate objects that already exist.

**Workaround:** Drop the target database(s) manually before re-deploying, or use
the deploy tool only for net-new deployments.

---

## 4. Source Schema Drift — Stale Stored Procedure Code

**What happens:** Stored procedures that reference columns, tables, or objects that
have been removed or renamed in the source database may fail to deploy even though
they deploy correctly on the source server.

**Why:** SQL Server stores the SP definition text at creation time and does not
automatically update it when referenced objects change. The SP continues to work on
the source only because SQL Server's late binding allows it to fail at runtime rather
than at creation time. When re-created on a fresh target, the same SP may fail during
the `CREATE PROCEDURE` statement if the referenced column or table no longer exists.

**Error pattern:**
```
Error: Invalid column name 'ColumnName'.
Error: Invalid object name 'dbo.TableName'.
```

**Workaround:** This is application code debt on the source server. The SP definition
must be updated on the source to reflect the current schema. The extraction tool
cannot correct this.

---

## 5. Intra-Phase3 Object Ordering

**What happens:** Within Phase3_Programmable, objects in a single database are
deployed in the order they were extracted (numerically by file prefix). If a view
calls a scalar UDF, and the view was assigned a lower sequence number than the UDF,
the view creation fails because the UDF does not yet exist.

**Why:** The phased extraction assigns sequence numbers by the order SQL Server
returns objects from system catalog queries, which is not dependency-aware within
a single database's programmable objects. Cross-database ordering is handled by
the manifest; intra-database ordering within Phase3 is not.

**Error pattern:**
```
Error: Cannot find either column "dbo" or the user-defined function or aggregate "dbo.FunctionName", or the name is ambiguous.
```

**Workaround:** Manually re-order the affected scripts by renaming file prefixes
(e.g., change the UDF file from `0019_...` to `0007_...` so it deploys before the
view that depends on it). Future improvement: dependency-sort within Phase3 per
database.

---

## 6. `sp_rename` Backup Procedures (`__OLD` Pattern)

**Status: Fixed in CHG033**

When developers use `sp_rename` to create a backup copy of a procedure (e.g.,
`MyProc` renamed to `MyProc__OLD20240101`), `sys.sql_modules` retains the original
`CREATE PROCEDURE MyProc` statement for both objects. CHG033 fixed the extraction
tool to normalize the name in the generated DDL. This limitation no longer applies
to extractions performed after CHG033.

---

## 7. Interactive Prompts Require Native PowerShell

The scripts must be run from a native `powershell.exe` or `pwsh.exe` terminal.
Running from Git Bash, WSL, cmd.exe, or non-PowerShell terminals will cause parameter
binding failures or unexpected interactive prompts.

Always paste the single-line command format shown in the
[Happy Path Developer Guide](../HappyPath-DeveloperGuide).
