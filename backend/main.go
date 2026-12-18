package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sync"
	"syscall"
	"time"

	_ "github.com/microsoft/go-mssqldb"
	_ "time/tzdata"

	"taraz/demo/internal/access"
	"taraz/demo/internal/audit"
	"taraz/demo/internal/core/sqlserver"
	"taraz/demo/internal/funds"
	"taraz/demo/internal/httpapi"
	"taraz/demo/internal/iam"
	"taraz/demo/internal/notify"
	"taraz/demo/internal/org"
	"taraz/demo/internal/price"
	"taraz/demo/internal/read"
)

func connectDB(dsn string) (*sql.DB, error) {
	db, err := sql.Open("sqlserver", dsn)
	if err != nil {
		return nil, errors.New("invalid SQL Server connection settings")
	}
	db.SetMaxOpenConns(10)
	db.SetMaxIdleConns(5)
	db.SetConnMaxLifetime(30 * time.Minute)
	return db, nil
}

func run() error {
	settings, err := loadConfig()
	if err != nil {
		return err
	}
	db, err := connectDB(settings.DSN)
	if err != nil {
		return err
	}
	defer db.Close()
	tehran, err := time.LoadLocation("Asia/Tehran")
	if err != nil {
		return err
	}
	identity := iam.NewIdentity(db)
	bootstrap, cancel := context.WithTimeout(context.Background(), startupTimeout)
	err = identity.ConfigureOperator(bootstrap, settings.OperatorEmail, settings.OperatorPassword, settings.OperatorEnabled)
	cancel()
	if err != nil {
		return fmt.Errorf("platform identity bootstrap failed: %T", err)
	}
	worker := sqlserver.Worker{DB: db}
	organizations, keys := org.New(db), iam.NewKeys(db)
	ledger := funds.New(db)
	handler := httpapi.New(httpapi.Dependencies{
		Organizations:   organizations,
		Tenants:         organizations,
		Sessions:        identity,
		Identity:        identity,
		Keys:            keys,
		CheckGatewayKey: keys.CheckGateway,
		SetGatewayGrant: access.New(db).SetGatewayGrant,
		Audit:           audit.New(db),
		Funds:           ledger,
		DemoFinance:     ledger.Demo,
		Read:            read.New(db, tehran, settings.Chromium),
		UpdateModel:     price.New(db).UpdateModel,
		MarkAlertRead:   notify.New(db).MarkRead,
		Ready:           func(ctx context.Context) error { return sqlserver.Ready(ctx, db) },
		Metrics:         worker.WriteMetrics,
		Zone:            tehran,
		SecureCookies:   settings.SecureCookies,
	})
	server := &http.Server{
		Addr: listenAddress, Handler: handler, ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 15 * time.Second, WriteTimeout: 75 * time.Second, IdleTimeout: 75 * time.Second,
		MaxHeaderBytes: 16 << 10,
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	var background sync.WaitGroup
	for _, task := range []func(context.Context){identity.CleanExpired, worker.Run, worker.Recover} {
		background.Go(func() { task(ctx) })
	}
	result := make(chan error, 1)
	go func() { result <- server.ListenAndServe() }()
	slog.Info("Taraz API listening", "address", server.Addr)
	select {
	case err := <-result:
		stop()
		background.Wait()
		return err
	case <-ctx.Done():
		shutdown, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
		defer cancel()
		err := server.Shutdown(shutdown)
		if err != nil {
			_ = server.Close()
		}
		background.Wait()
		if err != nil {
			return errors.New("HTTP shutdown deadline exceeded")
		}
		return nil
	}
}

func localProbe(command string) error {
	path := "/readyz"
	if command == "metrics" {
		path = "/metrics"
	}
	client := &http.Client{Timeout: 4 * time.Second}
	response, err := client.Get("http://127.0.0.1" + listenAddress + path)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return errors.New("local probe failed")
	}
	if command == "metrics" {
		_, err = io.Copy(os.Stdout, response.Body)
	}
	return err
}

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)))
	if len(os.Args) == 2 && (os.Args[1] == "healthcheck" || os.Args[1] == "metrics") {
		if err := localProbe(os.Args[1]); err != nil {
			os.Exit(1)
		}
		return
	}
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
