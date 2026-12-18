package main

import (
	"go/parser"
	"go/token"
	"io/fs"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
)

func TestModuleDependencies(t *testing.T) {
	// Domain modules may use infrastructure ports in core. Only the HTTP
	// adapter and the composition root assemble unrelated use cases.
	allowed := map[string]map[string]bool{
		"core":   {},
		"org":    {"core": true},
		"iam":    {"core": true, "org": true},
		"access": {"core": true, "iam": true},
		"audit":  {"core": true},
		"meter":  {"core": true},
		"price":  {"core": true},
		"funds":  {"core": true, "meter": true, "price": true},
		"notify": {"core": true},
		"read":   {"core": true, "access": true},
	}
	const prefix = "taraz/demo/internal/"
	err := filepath.WalkDir("internal", func(path string, entry fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if entry.IsDir() || filepath.Ext(path) != ".go" {
			return nil
		}
		parts := strings.Split(filepath.ToSlash(path), "/")
		from := parts[1]
		if from == "httpapi" {
			return nil
		}
		if _, ok := allowed[from]; !ok {
			t.Errorf("%s has no declared module boundary", from)
			return nil
		}
		parsed, err := parser.ParseFile(token.NewFileSet(), path, nil, parser.ImportsOnly)
		if err != nil {
			return err
		}
		for _, spec := range parsed.Imports {
			target, err := strconv.Unquote(spec.Path.Value)
			if err != nil {
				return err
			}
			target, local := strings.CutPrefix(target, prefix)
			if !local {
				continue
			}
			to, _, _ := strings.Cut(target, "/")
			if from != to && !allowed[from][to] {
				t.Errorf("%s imports %s outside the module contract", path, target)
			}
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
}
