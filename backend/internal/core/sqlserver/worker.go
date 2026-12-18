package sqlserver

import (
	"context"
	"database/sql"
	"errors"
	"log/slog"
	"time"
)

type Worker struct {
	DB *sql.DB
}

func (w Worker) Run(ctx context.Context) {
	w.loop(ctx, time.Second, func(ctx context.Context) {
		for range 16 {
			if ctx.Err() != nil || !w.deliver(ctx) {
				return
			}
		}
	})
}

func (w Worker) Recover(ctx context.Context) {
	w.loop(ctx, 15*time.Second, func(ctx context.Context) {
		work, cancel := context.WithTimeout(ctx, 10*time.Second)
		defer cancel()
		if _, err := w.DB.ExecContext(work, "EXEC ops.RunFinancialRecovery"); err != nil && ctx.Err() == nil {
			slog.Warn("financial recovery failed")
		}
	})
}

func (w Worker) loop(ctx context.Context, interval time.Duration, work func(context.Context)) {
	timer := time.NewTicker(interval)
	defer timer.Stop()
	for ctx.Err() == nil {
		work(ctx)
		select {
		case <-ctx.Done():
			return
		case <-timer.C:
		}
	}
}

func (w Worker) deliver(ctx context.Context) bool {
	work, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	var id, version int64
	var trace string
	err := w.DB.QueryRowContext(work, "EXEC ops.ClaimOutbox").Scan(&id, &version, &trace)
	if errors.Is(err, sql.ErrNoRows) {
		return false
	}
	if err != nil {
		if ctx.Err() == nil {
			slog.Warn("outbox claim failed")
		}
		return false
	}
	_, err = w.DB.ExecContext(work, "EXEC ops.DeliverOutbox @id,@version", sql.Named("id", id), sql.Named("version", version))
	if err == nil {
		return true
	}
	if ctx.Err() != nil {
		return false
	}
	slog.Warn("outbox delivery failed", "event_id", id, "trace_id", trace)
	// A fresh deadline lets the worker record a timed-out delivery. SQL fences stale leases.
	failed, finish := context.WithTimeout(ctx, 2*time.Second)
	defer finish()
	if _, err = w.DB.ExecContext(failed, "EXEC ops.FailOutbox @id,@version", sql.Named("id", id), sql.Named("version", version)); err != nil && ctx.Err() == nil {
		slog.Warn("outbox failure update failed", "event_id", id, "trace_id", trace)
	}
	return false
}
