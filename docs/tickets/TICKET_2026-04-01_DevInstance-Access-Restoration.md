# Request: Restore SQL Server Read-Only Access to Dev AG Listeners

**User Story:** Implement Standardized Deployment Pipeline for Compliance Framework
**Requestor:** Jonathan Garcia — `INTERMEXWIRE\jogarcia`
**Date:** 2026-04-01

---

Hi team,

I'm currently working on the Standardized Deployment Pipeline for the Compliance Framework. As part of this effort, we use an internal DDL extraction tool that connects to the dev AG listeners to read database object definitions (tables, views, stored procedures, etc.) and generate versioned deployment scripts.

As of today, my domain account (`INTERMEXWIRE\jogarcia`) no longer has access to either dev instance. This was working through 2026-03-31.

Additionally, the `WIRETRANSFERS` database on the main listener is no longer visible in `sys.databases`. It was available during our last full extraction on 2026-03-25 and is a critical cross-database dependency for `WireCompliance`. Without it, several stored procedures fail at deployment time.

### Instances Affected

| Alias              | Listener                                                  |
|--------------------|-----------------------------------------------------------|
| sqlBridgeMain      | `dev-mainagl.intermexwire.intermexwiretransfers.com`      |
| SqlBridgeDataEntry | `dev-dataentagl.intermexwire.intermexwiretransfers.com`   |

### What We Need

1. **Restore login access** for `INTERMEXWIRE\jogarcia` on both listeners.
2. **Grant `db_datareader`** on all user databases — for system catalog view access (tables, columns, indexes, constraints, types, dependencies).
3. **Grant `VIEW DEFINITION`** on all user databases — required for `OBJECT_DEFINITION()` and `sys.sql_modules` to return stored procedure, function, view, and trigger body text. Without this, definitions come back as NULL and the extraction produces empty scripts.
4. **Grant `SELECT` on `sys.databases`** in `master` on both listeners (required for database discovery).
5. **Confirm the status of the `WIRETRANSFERS` database** on `dev-mainagl` — was it removed from the Availability Group, taken offline, or dropped?

No write permissions, no DDL permissions, and no `sysadmin` access is requested. This is strictly read-only.

### SQL Reference

```sql
-- Master (both listeners)
USE [master];
CREATE LOGIN [INTERMEXWIRE\jogarcia] FROM WINDOWS;
CREATE USER [INTERMEXWIRE\jogarcia] FOR LOGIN [INTERMEXWIRE\jogarcia];
GRANT SELECT ON sys.databases TO [INTERMEXWIRE\jogarcia];

-- Each user database (repeat per database)
USE [<DatabaseName>];
CREATE USER [INTERMEXWIRE\jogarcia] FOR LOGIN [INTERMEXWIRE\jogarcia];
ALTER ROLE [db_datareader] ADD MEMBER [INTERMEXWIRE\jogarcia];
GRANT VIEW DEFINITION TO [INTERMEXWIRE\jogarcia];
```

Please let me know if you need any additional context.

Thanks,
Jonathan Garcia
