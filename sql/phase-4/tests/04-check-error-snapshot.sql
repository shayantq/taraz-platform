-- Run after the snapshot. A frozen snapshot may omit errors added later.
USE [TarazDemo];
GO

SET NOCOUNT ON;

IF DB_NAME() <> N'TarazDemo' OR OBJECT_ID(N'dbo.UsageErrorSnapshot_2026Q4', N'U') IS NULL
    OR OBJECT_ID(N'dbo.vw_UsageHistory', N'V') IS NULL
    THROW 51142, 'Create the Q4 2026 snapshot on TarazDemo first.', 1;

DECLARE @QuarterUtc datetime2(3) = '2026-09-30T20:30:00.000';
DECLARE @NextQuarterUtc datetime2(3) = '2026-12-31T20:30:00.000';

IF EXISTS (
    SELECT 1
    FROM dbo.UsageErrorSnapshot_2026Q4
    WHERE StatusCode < 400 OR RequestedAt < @QuarterUtc OR RequestedAt >= @NextQuarterUtc
)
    THROW 51143, 'Snapshot contains a row outside the expected error or date range.', 1;

IF EXISTS (
    SELECT UsageLogID
    FROM dbo.UsageErrorSnapshot_2026Q4
    GROUP BY UsageLogID
    HAVING COUNT_BIG(*) > 1
)
    THROW 51144, 'Snapshot contains duplicate usage IDs.', 1;

IF EXISTS (
    SELECT UsageLogID, KeyID, ModelID, RequestID, RequestedAt, StatusCode, LatencyMs, PromptTokens, CompletionTokens
    FROM dbo.UsageErrorSnapshot_2026Q4
    EXCEPT
    SELECT UsageLogID, KeyID, ModelID, RequestID, RequestedAt, StatusCode, LatencyMs, PromptTokens, CompletionTokens
    FROM dbo.vw_UsageHistory
    WHERE StatusCode >= 400 AND RequestedAt >= @QuarterUtc AND RequestedAt < @NextQuarterUtc
)
    THROW 51145, 'A captured error does not match its history row.', 1;

SELECT 'PASS' AS Result, COUNT_BIG(*) AS SnapshotRowCount,
       MIN(RequestedAt) AS EarliestErrorUtc, MAX(RequestedAt) AS LatestErrorUtc
FROM dbo.UsageErrorSnapshot_2026Q4;
