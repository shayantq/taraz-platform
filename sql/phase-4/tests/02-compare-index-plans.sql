-- Open the XML results in SSMS to see the actual plans and rows read.
-- Both passes use the same temporary rows and predicates.
USE [TarazDemo];
GO

SET NOCOUNT ON;
SET IMPLICIT_TRANSACTIONS OFF;

IF DB_NAME() <> N'TarazDemo'
    THROW 51000, 'Connect to TarazDemo before running this script.', 1;

DROP TABLE IF EXISTS #Phase4IndexProbe;

CREATE TABLE #Phase4IndexProbe (
    UsageLogID bigint NOT NULL PRIMARY KEY,
    KeyID int NOT NULL,
    RequestedAt datetime2(3) NOT NULL,
    ChargedCost decimal(18, 2) NOT NULL,
    ModelID int NOT NULL,
    StatusCode smallint NOT NULL,
    LatencyMs int NOT NULL
);

DECLARE @OriginUtc datetime2(3) = '2026-10-01T00:00:00';

WITH Digits (Digit) AS (
    SELECT digit FROM (VALUES (0), (1), (2), (3), (4), (5), (6), (7), (8), (9)) AS digits (digit)
),
Numbers AS (
    SELECT a.Digit + 10 * b.Digit + 100 * c.Digit + 1000 * d.Digit + 10000 * e.Digit AS Value
    FROM Digits AS a CROSS JOIN Digits AS b CROSS JOIN Digits AS c
    CROSS JOIN Digits AS d CROSS JOIN Digits AS e
)
INSERT #Phase4IndexProbe (UsageLogID, KeyID, RequestedAt, ChargedCost, ModelID, StatusCode, LatencyMs)
SELECT Value + 1, Value % 500 + 1, DATEADD(minute, Value, @OriginUtc),
       CASE WHEN Value % 53 = 0 THEN 0 ELSE 1 + Value % 19 END,
       (Value / 19) % 25 + 1, CASE WHEN Value % 53 = 0 THEN 500 ELSE 200 END,
       40 + Value % 460
FROM Numbers;

DECLARE @FromUtc datetime2(3) = DATEADD(day, 30, @OriginUtc);
DECLARE @ToUtc datetime2(3) = DATEADD(day, 37, @OriginUtc);
DECLARE @BeforeKeyRows bigint, @AfterKeyRows bigint, @BeforeErrorRows bigint, @AfterErrorRows bigint;
DECLARE @BeforeCharge decimal(38, 2), @AfterCharge decimal(38, 2), @BeforeLatency bigint, @AfterLatency bigint;

SET STATISTICS IO ON;
SET STATISTICS XML ON;
PRINT 'BEFORE - key and time range';
SELECT @BeforeKeyRows = COUNT_BIG(*), @BeforeCharge = SUM(ChargedCost)
FROM #Phase4IndexProbe WHERE KeyID = 42 AND RequestedAt >= @FromUtc AND RequestedAt < @ToUtc
OPTION (RECOMPILE);

PRINT 'BEFORE - model and error status';
SELECT @BeforeErrorRows = COUNT_BIG(*), @BeforeLatency = SUM(CONVERT(bigint, LatencyMs))
FROM #Phase4IndexProbe WHERE ModelID = 3 AND StatusCode >= 400
OPTION (RECOMPILE);
SET STATISTICS XML OFF;
SET STATISTICS IO OFF;

CREATE NONCLUSTERED INDEX IX_Probe_KeyID_RequestedAt
    ON #Phase4IndexProbe (KeyID, RequestedAt) INCLUDE (ChargedCost);
CREATE NONCLUSTERED INDEX IX_Probe_ModelID_StatusCode
    ON #Phase4IndexProbe (ModelID, StatusCode) INCLUDE (LatencyMs);

SET STATISTICS IO ON;
SET STATISTICS XML ON;
PRINT 'AFTER - key and time range';
SELECT @AfterKeyRows = COUNT_BIG(*), @AfterCharge = SUM(ChargedCost)
FROM #Phase4IndexProbe WHERE KeyID = 42 AND RequestedAt >= @FromUtc AND RequestedAt < @ToUtc
OPTION (RECOMPILE);

PRINT 'AFTER - model and error status';
SELECT @AfterErrorRows = COUNT_BIG(*), @AfterLatency = SUM(CONVERT(bigint, LatencyMs))
FROM #Phase4IndexProbe WHERE ModelID = 3 AND StatusCode >= 400
OPTION (RECOMPILE);
SET STATISTICS XML OFF;
SET STATISTICS IO OFF;

IF @BeforeKeyRows = 0 OR @BeforeKeyRows <> @AfterKeyRows OR @BeforeCharge <> @AfterCharge
    OR @BeforeErrorRows = 0 OR @BeforeErrorRows <> @AfterErrorRows OR @BeforeLatency <> @AfterLatency
    THROW 52036, 'The index probe returned an empty result or changed the aggregates.', 1;

SELECT 'Key and time range' AS Probe, @BeforeKeyRows AS BeforeRows, @AfterKeyRows AS AfterRows,
    'PASS' AS Result
UNION ALL
SELECT 'Model and error status', @BeforeErrorRows, @AfterErrorRows,
    'PASS';

DROP TABLE #Phase4IndexProbe;
