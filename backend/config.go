package main

import (
	"errors"
	"net/url"
	"os"
	"strings"
	"time"
)

type config struct {
	DSN, OperatorEmail, OperatorPassword, Chromium string
	OperatorEnabled, SecureCookies                 bool
}

const (
	listenAddress   = ":8080"
	startupTimeout  = 15 * time.Second
	shutdownTimeout = 60 * time.Second
)

func env(key, fallback string) string {
	if value := os.Getenv(key); value != "" {
		return value
	}
	return fallback
}

func secretFile(path string) (string, error) {
	data, err := os.ReadFile(path)
	if err != nil || len(strings.TrimSpace(string(data))) == 0 {
		return "", errors.New("secret file missing, unreadable or empty")
	}
	return strings.TrimSpace(string(data)), nil
}

func loadConfig() (config, error) {
	result := config{
		DSN:             os.Getenv("SQLSERVER_DSN"),
		OperatorEmail:   env("DEMO_OPERATOR_EMAIL", "demo@taraz.test"),
		OperatorEnabled: os.Getenv("TARAZ_DEMO_OPERATOR_ENABLED") == "true",
		Chromium:        env("CHROMIUM_BINARY", "/usr/bin/chromium-headless-shell"),
		SecureCookies:   os.Getenv("TARAZ_HTTPS") == "true",
	}
	if path := os.Getenv("SQLSERVER_DSN_FILE"); path != "" {
		if result.DSN != "" {
			return config{}, errors.New("configure only one SQL Server DSN source")
		}
		var err error
		result.DSN, err = secretFile(path)
		if err != nil {
			return config{}, errors.New("database DSN file unavailable")
		}
	}
	if result.DSN == "" {
		password, err := secretFile(env("SQLSERVER_PASSWORD_FILE", "/run/secrets/db_app_password"))
		if err != nil {
			return config{}, errors.New("database application password unavailable")
		}
		options := url.Values{
			"database":               {env("SQLSERVER_DATABASE", "TarazDemo")},
			"encrypt":                {"true"},
			"TrustServerCertificate": {env("SQLSERVER_TRUST_CERTIFICATE", "false")},
			"app name":               {"Taraz Go API"},
		}
		address := url.URL{
			Scheme: "sqlserver", Host: env("SQLSERVER_ADDRESS", "db:1433"),
			User: url.UserPassword(env("SQLSERVER_USER", "taraz_app"), password), RawQuery: options.Encode(),
		}
		result.DSN = address.String()
	}
	if result.OperatorEnabled {
		path := os.Getenv("DEMO_OPERATOR_PASSWORD_FILE")
		if path == "" {
			result.OperatorPassword = os.Getenv("DEMO_OPERATOR_PASSWORD")
			path = "/run/secrets/demo_operator_password"
		}
		if result.OperatorPassword == "" {
			var err error
			result.OperatorPassword, err = secretFile(path)
			if err != nil {
				return config{}, errors.New("demo operator password unavailable")
			}
		}
	}
	return result, nil
}
