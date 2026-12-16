package main

import (
	"context"
	"database/sql"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	_ "github.com/microsoft/go-mssqldb"
	_ "time/tzdata"

	"taraz/demo/internal/core/sqlserver"
	"taraz/demo/internal/funds"
	"taraz/demo/internal/httpapi"
	"taraz/demo/internal/iam"
	"taraz/demo/internal/notify"
	"taraz/demo/internal/org"
	"taraz/demo/internal/price"
	"taraz/demo/internal/read"
)

func env(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}

func connectDB() (*sql.DB, error) {
	dsn := os.Getenv("SQLSERVER_DSN")
	if dsn == "" {
		secret, err := os.ReadFile(env("SQLSERVER_PASSWORD_FILE", "/run/secrets/db_app_password"))
		if err != nil || len(strings.TrimSpace(string(secret))) == 0 {
			return nil, errors.New("database application password is unavailable")
		}
		options := url.Values{
			"database":               {env("SQLSERVER_DATABASE", "TarazDemo")},
			"encrypt":                {"true"},
			"TrustServerCertificate": {env("SQLSERVER_TRUST_CERTIFICATE", "false")},
			"app name":               {"Taraz Go API"},
		}
		address := url.URL{
			Scheme: "sqlserver", Host: env("SQLSERVER_ADDRESS", "db:1433"),
			User:     url.UserPassword(env("SQLSERVER_USER", "taraz_app"), strings.TrimSpace(string(secret))),
			RawQuery: options.Encode(),
		}
		dsn = address.String()
	}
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
	db, err := connectDB()
	if err != nil {
		return err
	}
	defer db.Close()
	tehran, err := time.LoadLocation("Asia/Tehran")
	if err != nil {
		return err
	}
	password := os.Getenv("DEMO_OPERATOR_PASSWORD")
	if password == "" {
		secret, err := os.ReadFile("/run/secrets/demo_operator_password")
		if err != nil || len(strings.TrimSpace(string(secret))) == 0 {
			return errors.New("demo operator password is unavailable")
		}
		password = strings.TrimSpace(string(secret))
	}
	handler := httpapi.New(httpapi.Dependencies{
		Organizations: org.New(db),
		Sessions:      iam.NewDemoSessions(env("DEMO_OPERATOR_EMAIL", "demo@taraz.test"), password),
		Keys:          iam.NewKeys(db),
		Funds:         funds.New(db),
		Read:          read.New(db, tehran, env("CHROMIUM_BINARY", "/usr/bin/chromium-headless-shell")),
		UpdateModel:   price.New(db).UpdateModel,
		MarkAlertRead: notify.New(db).MarkRead,
		Ready:         func(ctx context.Context) error { return sqlserver.Ready(ctx, db) },
		Zone:          tehran,
		SecureCookies: os.Getenv("TARAZ_HTTPS") == "true",
	})
	server := &http.Server{
		Addr: ":8080", Handler: handler, ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout: 15 * time.Second, WriteTimeout: 75 * time.Second, IdleTimeout: 75 * time.Second,
		MaxHeaderBytes: 16 << 10,
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go func() {
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
	}()
	slog.Info("Taraz API listening", "address", server.Addr)
	if err := server.ListenAndServe(); !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	return nil
}

func main() {
	if len(os.Args) == 2 && os.Args[1] == "healthcheck" {
		client := &http.Client{Timeout: 4 * time.Second}
		if response, err := client.Get("http://127.0.0.1:8080/healthz"); err == nil {
			response.Body.Close()
			if response.StatusCode == http.StatusOK {
				return
			}
		}
		os.Exit(1)
	}
	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
