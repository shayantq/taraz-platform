IF DB_ID(N'TarazDemo') IS NULL
BEGIN
    EXEC (N'CREATE DATABASE [TarazDemo]');
END;
GO

USE [TarazDemo];
GO

SELECT DB_NAME() AS DatabaseName;
GO
