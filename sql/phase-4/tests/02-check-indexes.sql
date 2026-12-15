-- Inspect the four indexes installed on the project tables.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to TarazDemo before running this script.', 1;

DECLARE @Results TABLE (
    IndexName sysname, KeyColumns nvarchar(128) NULL, IncludedColumns nvarchar(128) NULL, Result varchar(4)
);

INSERT @Results
SELECT expected.IndexName, keys.ActualColumns, included.ActualColumns,
    CASE WHEN ix.type = 2 AND ix.is_unique = expected.IsUnique AND ix.is_disabled = 0 AND ix.has_filter = 0
              AND keys.ActualColumns = expected.KeyColumns
              AND (expected.IncludeColumn IS NULL OR included.ActualColumns = expected.IncludeColumn)
         THEN 'PASS' ELSE 'FAIL' END
FROM (VALUES
    (N'dbo.APIKeys', N'UX_APIKeys_KeyHash', 1, N'KeyHash', NULL),
    (N'dbo.AIModels', N'UX_AIModels_ModelCode', 1, N'ModelCode', NULL),
    (N'dbo.UsageLogs', N'IX_UsageLogs_KeyID_RequestedAt', 0, N'KeyID, RequestedAt', N'ChargedCost'),
    (N'dbo.UsageLogs', N'IX_UsageLogs_ModelID_StatusCode', 0, N'ModelID, StatusCode', N'LatencyMs')
) AS expected (TableName, IndexName, IsUnique, KeyColumns, IncludeColumn)
LEFT JOIN sys.indexes AS ix ON ix.object_id = OBJECT_ID(expected.TableName) AND ix.name = expected.IndexName
OUTER APPLY (
    SELECT STRING_AGG(col.name, N', ') WITHIN GROUP (ORDER BY ic.key_ordinal) AS ActualColumns
    FROM sys.index_columns AS ic
    INNER JOIN sys.columns AS col ON col.object_id = ic.object_id AND col.column_id = ic.column_id
    WHERE ic.object_id = ix.object_id AND ic.index_id = ix.index_id AND ic.key_ordinal > 0
) AS keys
OUTER APPLY (
    SELECT STRING_AGG(col.name, N', ') WITHIN GROUP (ORDER BY ic.index_column_id) AS ActualColumns
    FROM sys.index_columns AS ic
    INNER JOIN sys.columns AS col ON col.object_id = ic.object_id AND col.column_id = ic.column_id
    WHERE ic.object_id = ix.object_id AND ic.index_id = ix.index_id AND ic.is_included_column = 1
) AS included;

SELECT IndexName, KeyColumns, IncludedColumns, Result FROM @Results ORDER BY IndexName;

IF EXISTS (SELECT 1 FROM @Results WHERE Result <> 'PASS')
    THROW 52002, 'At least one expected index is missing, disabled, filtered, or defined differently.', 1;
