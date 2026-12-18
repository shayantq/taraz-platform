package sqlserver

import (
	"context"
	"fmt"
	"io"
)

type gauges struct {
	pending, dead, queueAge, lastDelivery int64
	unknown, unknownAge, expiredHolds     int64
	exceptions, lastRecovery, reportLag   int64
}

func (w Worker) WriteMetrics(ctx context.Context, out io.Writer) error {
	var values gauges
	err := w.DB.QueryRowContext(ctx, "EXEC ops.ReadMetrics").Scan(
		&values.pending, &values.dead, &values.queueAge, &values.lastDelivery,
		&values.unknown, &values.unknownAge, &values.expiredHolds,
		&values.exceptions, &values.lastRecovery, &values.reportLag,
	)
	if err != nil {
		return err
	}
	gauge := func(name string, v int64) { fmt.Fprintf(out, "# TYPE taraz_%s gauge\ntaraz_%s %d\n", name, name, v) }
	gauge("outbox_pending", values.pending)
	gauge("outbox_dead", values.dead)
	gauge("outbox_oldest_undelivered_seconds", values.queueAge)
	gauge("outbox_last_delivery_age_seconds", values.lastDelivery)
	gauge("financial_unknown", values.unknown)
	gauge("financial_oldest_unknown_seconds", values.unknownAge)
	gauge("financial_expired_unsent_holds", values.expiredHolds)
	gauge("financial_recorded_exceptions", values.exceptions)
	gauge("financial_recovery_age_seconds", values.lastRecovery)
	gauge("settled_cost_projection_lag_seconds", values.reportLag)
	stats := w.DB.Stats()
	fmt.Fprintf(out, "# TYPE taraz_sql_pool_wait_total counter\ntaraz_sql_pool_wait_total %d\n", stats.WaitCount)
	fmt.Fprintf(out, "# TYPE taraz_sql_pool_wait_seconds_total counter\ntaraz_sql_pool_wait_seconds_total %f\n", stats.WaitDuration.Seconds())
	gauge("sql_pool_connections_in_use", int64(stats.InUse))
	return nil
}
