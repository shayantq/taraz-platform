package httpapi

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net"
	"net/http"
	"sync/atomic"
	"time"
)

type requestMetrics struct {
	statuses [6]atomic.Uint64
}

func (*api) live(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

// A SQL reconnect can outlast the context deadline. Keep at most one
// outstanding call per probe while callers still receive a timely response.
func boundedProbe(ctx context.Context, slot chan struct{}, probe func(context.Context) error) error {
	select {
	case slot <- struct{}{}:
	case <-ctx.Done():
		return ctx.Err()
	}
	result := make(chan error, 1)
	go func() {
		defer func() { <-slot }()
		result <- probe(ctx)
	}()
	select {
	case err := <-result:
		if err != nil {
			return err
		}
		return ctx.Err()
	case <-ctx.Done():
		return ctx.Err()
	}
}

func (a *api) metrics(w http.ResponseWriter, r *http.Request) {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil || !net.ParseIP(host).IsLoopback() || a.Metrics == nil {
		fail(w, notFound, "")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	var sqlMetrics bytes.Buffer
	metricOK := boundedProbe(ctx, a.metricsSlot, func(ctx context.Context) error {
		return a.Metrics(ctx, &sqlMetrics)
	}) == nil
	w.Header().Set("Content-Type", "text/plain; version=0.0.4; charset=utf-8")
	fmt.Fprintln(w, "# TYPE taraz_http_requests_total counter")
	for status := 1; status < len(a.requestMetrics.statuses); status++ {
		fmt.Fprintf(w, "taraz_http_requests_total{class=\"%dxx\"} %d\n", status, a.requestMetrics.statuses[status].Load())
	}
	fmt.Fprintln(w, "# TYPE taraz_sql_metrics_up gauge")
	if metricOK {
		fmt.Fprintln(w, "taraz_sql_metrics_up 1")
		_, _ = io.Copy(w, &sqlMetrics)
	} else {
		fmt.Fprintln(w, "taraz_sql_metrics_up 0")
	}
}
