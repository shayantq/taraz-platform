package sqlserver

import (
	"context"
	"database/sql"
	"errors"
)

func Ready(ctx context.Context, db *sql.DB) error {
	var ready int
	if err := db.QueryRowContext(ctx,
		`SELECT CASE WHEN ContractVersion = 1 AND (SELECT ContractVersion FROM core.PlatformContract)=1 AND NOT EXISTS (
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
				(N'funds.RunDemo', N'P'),
				(N'funds.ReadDemo', N'P'),
				(N'funds.ChangeDemo', N'P'),
				(N'ops.RunFinancialRecovery', N'P'),
				(N'ops.ClaimOutbox', N'P'),
				(N'ops.DeliverOutbox', N'P'),
				(N'ops.FailOutbox', N'P'),
				(N'ops.ReadMetrics', N'P'),
				(N'recon.CheckDemo', N'P'),
				(N'iam.ConfigureOperator', N'P'),
				(N'iam.FindCredentials', N'P'),
				(N'iam.TakeLoginAttempt', N'P'),
				(N'iam.StartSession', N'P'),
				(N'iam.LookupSession', N'P'),
				(N'iam.EndSession', N'P'),
				(N'iam.SwitchSessionScope', N'P'),
				(N'iam.ListScopes', N'P'),
				(N'iam.MutateGatewayKey', N'P'),
				(N'iam.CheckGatewayKey', N'P'),
				(N'iam.GatewayKeyMetadata', N'V'),
				(N'[access].PermissionsFor', N'IF'),
				(N'[access].SetGatewayGrant', N'P'),
				(N'audit.WriteSecurityEvent', N'P'),
				(N'core.PlatformContract', N'V')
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
