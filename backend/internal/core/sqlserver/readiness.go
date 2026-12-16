package sqlserver

import (
	"context"
	"database/sql"
	"errors"
)

func Ready(ctx context.Context, db *sql.DB) error {
	var ready int
	if err := db.QueryRowContext(ctx,
		`SELECT CASE WHEN ContractVersion = 1 AND NOT EXISTS (
			SELECT 1
			FROM (VALUES
				(N'org.Organizations', N'V'),
				(N'org.Projects', N'V'),
				(N'iam.KeyMetadata', N'V'),
				(N'models.Catalog', N'V'),
				(N'price.Changes', N'V'),
				(N'funds.Ledger', N'V'),
				(N'funds.UsageReceiptReferences', N'V'),
				(N'notify.Alerts', N'V'),
				(N'meter.UsageHistory', N'V'),
				(N'[read].ModelHealth', N'V'),
				(N'[read].HierarchySpend', N'V'),
				(N'[read].MonthlyCreditFlow', N'V'),
				(N'[read].ProjectUsage', N'IF'),
				(N'[read].ModelCostShares', N'IF'),
				(N'[read].ProjectSpendRanks', N'IF'),
				(N'[read].SpendSpikes', N'IF'),
				(N'[read].IdleKeys', N'IF'),
				(N'org.SaveOrganization', N'P'),
				(N'org.CreateProject', N'P'),
				(N'org.UpdateProject', N'P'),
				(N'iam.IssueKey', N'P'),
				(N'iam.RotateKey', N'P'),
				(N'iam.RevokeKey', N'P'),
				(N'price.UpdateDemoModel', N'P'),
				(N'funds.TopUpDemoWallet', N'P'),
				(N'funds.ApplyDemoUsage', N'P'),
				(N'notify.MarkAlertRead', N'P'),
				(N'[read].ArchiveDemoUsage', N'P'),
				(N'dbo.sp_ProcessAPIRequest', N'P'),
				(N'dbo.sp_SaveTarazOrganization', N'P'),
				(N'dbo.sp_ArchiveOldUsageLogs', N'P')
			) AS required(Name, Kind)
			WHERE OBJECT_ID(required.Name, required.Kind) IS NULL
		) THEN 1 ELSE 0 END
		FROM core.DemoContract`,
	).Scan(&ready); err != nil {
		return err
	}
	if ready != 1 {
		return errors.New("database API contract is missing")
	}
	return nil
}
