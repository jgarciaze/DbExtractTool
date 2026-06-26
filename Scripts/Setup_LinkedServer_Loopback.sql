-- ============================================================
-- Setup_LinkedServer_Loopback.sql
-- Creates a loopback linked server on the current instance.
-- The linked server points to @@SERVERNAME (itself), enabling
-- 4-part [SERVER].[DB].[schema].[object] references to resolve
-- against databases deployed on this same instance.
--
-- Usage (sqlcmd):
--   sqlcmd -S <instance> -U sa -P <password>
--          -v LS_NAME="SQLMAIN" LS_PASSWORD="sa_password"
--          -i Setup_LinkedServer_Loopback.sql
--
-- Usage (multiple servers):
--   Run once per linked server name referenced in the codebase.
-- ============================================================
USE [master];
GO

IF EXISTS (SELECT 1 FROM sys.servers WHERE name = N'$(LS_NAME)' AND is_linked = 1)
BEGIN
    EXEC sp_dropserver @server = N'$(LS_NAME)', @droplogins = 'droplogins';
    PRINT 'Dropped existing linked server [$(LS_NAME)]';
END
GO

EXEC sp_addlinkedserver
    @server     = N'$(LS_NAME)',
    @srvproduct = N'',
    @provider   = N'MSOLEDBSQL19',
    @datasrc    = @@SERVERNAME,
    @provstr    = N'TrustServerCertificate=yes;';
GO

EXEC sp_addlinkedsrvlogin
    @rmtsrvname  = N'$(LS_NAME)',
    @useself     = 'FALSE',
    @locallogin  = NULL,
    @rmtuser     = N'sa',
    @rmtpassword = N'$(LS_PASSWORD)';
GO

EXEC sp_serveroption N'$(LS_NAME)', 'rpc',                 'true';
EXEC sp_serveroption N'$(LS_NAME)', 'rpc out',             'true';
EXEC sp_serveroption N'$(LS_NAME)', 'query timeout',       '30';
EXEC sp_serveroption N'$(LS_NAME)', 'collation compatible','true';
-- lazy schema validation defers remote column validation to runtime.
-- Silently ignored on editions that do not support it.
BEGIN TRY
    EXEC sp_serveroption N'$(LS_NAME)', 'lazy schema validation', 'true';
END TRY BEGIN CATCH END CATCH
GO

-- Verify
SELECT name, data_source, provider, is_linked
FROM sys.servers
WHERE name = N'$(LS_NAME)';

PRINT 'Linked server [$(LS_NAME)] -> ' + @@SERVERNAME + ' created successfully.';
GO
