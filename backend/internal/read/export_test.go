package read

import (
	"bytes"
	"strings"
	"testing"
	"time"

	"github.com/xuri/excelize/v2"
)

func TestWorkbookAndPrintSummary(t *testing.T) {
	rows := []UsageRow{{
		RequestID: "88d1c2aa-f93e-4c5c-ae92-e14cd72a7881", OrgName: "تیم آوند", ProjectName: "<پشتیبانی>",
		ModelCode: "gpt-demo-mini", Input: 1500, Output: 250, InputRate: "100.0000", OutputRate: "400.0000",
		Calculated: "250.0000", Charged: "250.00", Status: 200, RequestedAt: "2026-11-28T10:20:00Z",
	}}
	report := buildUsageReport(Filter{org: 1, to: time.Now()}, rows, time.UTC)
	if report.Total != "250.00" || report.Tokens != 1750 {
		t.Fatalf("unexpected totals: %s, %d", report.Total, report.Tokens)
	}
	payload, err := renderWorkbook(report)
	if err != nil {
		t.Fatal(err)
	}
	workbook, err := excelize.OpenReader(bytes.NewReader(payload))
	if err != nil {
		t.Fatal(err)
	}
	defer workbook.Close()
	sheet := "تاریخچه مصرف"
	if value, err := workbook.GetCellValue(sheet, "M7"); err != nil || value != "250.00" {
		t.Errorf("charge = %q, error %v", value, err)
	}
	if value, err := workbook.GetCellValue(sheet, "A7"); err != nil || value != rows[0].RequestID {
		t.Errorf("request ID = %q, error %v", value, err)
	}
	var output bytes.Buffer
	if err := reportTemplate.Execute(&output, report); err != nil {
		t.Fatal(err)
	}
	if html := output.String(); !strings.Contains(html, "۲۵۰٫۰۰") || !strings.Contains(html, "&lt;پشتیبانی&gt;") ||
		!strings.Contains(html, `dir="rtl"`) {
		t.Fatal("printed report is missing the exact total, escaping or direction")
	}
}
