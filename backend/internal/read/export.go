package read

import (
	"bytes"
	"context"
	"database/sql"
	_ "embed"
	"errors"
	"fmt"
	"html/template"
	"math/big"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/xuri/excelize/v2"

	"taraz/demo/internal/core"
)

const (
	xlsxContentType = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
	pdfContentType  = "application/pdf"
	maxPDFRows      = 1500
	maxXLSXRows     = 20000
)

type usageReport struct {
	Organization string
	Project      string
	Period       string
	Filters      string
	GeneratedAt  string
	Rows         []UsageRow
	Total        string
	Requests     int
	Failed       int
	Tokens       int64
	Zone         *time.Location
}

func decimalInt(value string) *big.Int {
	whole, fraction, _ := strings.Cut(value, ".")
	if len(fraction) < 2 {
		fraction += strings.Repeat("0", 2-len(fraction))
	}
	result, ok := new(big.Int).SetString(whole+fraction, 10)
	if !ok {
		return new(big.Int)
	}
	return result
}

func amountString(cents *big.Int) string {
	sign := ""
	if cents.Sign() < 0 {
		sign = "-"
	}
	value := new(big.Int).Abs(cents).String()
	if len(value) < 3 {
		value = strings.Repeat("0", 3-len(value)) + value
	}
	return sign + value[:len(value)-2] + "." + value[len(value)-2:]
}

func addAmounts(left, right string) string {
	return amountString(new(big.Int).Add(decimalInt(left), decimalInt(right)))
}

func positiveDifference(left, right string) string {
	difference := new(big.Int).Sub(decimalInt(left), decimalInt(right))
	if difference.Sign() < 0 {
		return "0.00"
	}
	return amountString(difference)
}

func persianText(value any) string {
	const fa = "۰۱۲۳۴۵۶۷۸۹"
	digits := []rune(fa)
	return strings.Map(func(char rune) rune {
		if char >= '0' && char <= '9' {
			return digits[char-'0']
		}
		if char == '.' {
			return '٫'
		}
		return char
	}, fmt.Sprint(value))
}

func groupNumber(value any) string {
	whole, fraction, hasFraction := strings.Cut(fmt.Sprint(value), ".")
	var result strings.Builder
	for i, char := range whole {
		if i > 0 && (len(whole)-i)%3 == 0 {
			result.WriteRune('٬')
		}
		result.WriteRune(char)
	}
	if hasFraction {
		result.WriteByte('.')
		result.WriteString(fraction)
	}
	return persianText(result.String())
}

func localTimestamp(value time.Time, zone *time.Location) string {
	return persianText(value.In(zone).Format("2006/01/02  15:04"))
}

func rowTimestamp(value string, zone *time.Location) string {
	t, err := time.Parse(time.RFC3339Nano, value)
	if err != nil {
		return value
	}
	return localTimestamp(t, zone)
}

func buildUsageReport(filter Filter, rows []UsageRow, zone *time.Location) usageReport {
	report := usageReport{Organization: "همهٔ سازمان‌ها", Project: "همهٔ پروژه‌ها", Rows: rows,
		GeneratedAt: localTimestamp(time.Now(), zone), Requests: len(rows), Zone: zone}
	if filter.org != 0 {
		report.Organization = rows[0].OrgName
	}
	if filter.project != 0 {
		report.Project = rows[0].ProjectName
	}
	if filter.from.IsZero() {
		report.Period = "همهٔ تاریخچه تا " + localTimestamp(filter.to, zone)
	} else {
		report.Period = "از " + localTimestamp(filter.from, zone) + " تا " + localTimestamp(filter.to, zone)
	}
	var filters []string
	if filter.status != 0 {
		filters = append(filters, "وضعیت "+persianText(filter.status))
	}
	if filter.source == "archive" {
		filters = append(filters, "آرشیو")
	} else if filter.source == "active" {
		filters = append(filters, "فعال")
	}
	if filter.query != "" {
		filters = append(filters, "جست‌وجو «"+filter.query+"»")
	}
	if filter.request != "" {
		filters = append(filters, "درخواست "+filter.request)
	}
	report.Filters = strings.Join(filters, " · ")
	total := new(big.Int)
	for _, row := range rows {
		report.Tokens += int64(row.Input) + int64(row.Output)
		total.Add(total, decimalInt(row.Charged))
		if row.Status != 200 {
			report.Failed++
		}
	}
	report.Total = amountString(total)
	return report
}

var (
	ErrEmptyExport = errors.New("empty export")
	ErrPDFBusy     = errors.New("PDF busy")
)

type ExportLimitError struct{ Limit int }

func (e ExportLimitError) Error() string { return "export row limit exceeded" }

func (e ExportLimitError) FormattedLimit() string { return groupNumber(e.Limit) }

type ExportFile struct {
	Name, ContentType string
	Content           []byte
}

func SupportsExport(format string) bool { return format == "xlsx" || format == "pdf" }

func (s *Store) Export(ctx context.Context, format string, filter Filter) (ExportFile, error) {
	limit, contentType := maxXLSXRows, xlsxContentType
	switch format {
	case "xlsx":
	case "pdf":
		limit, contentType = maxPDFRows, pdfContentType
	default:
		return ExportFile{}, sql.ErrNoRows
	}
	if filter.cursorID != 0 {
		return ExportFile{}, core.ErrInvalidInput
	}
	rows, err := s.Usage(ctx, filter, limit+1)
	if err != nil {
		return ExportFile{}, err
	}
	if len(rows) == 0 {
		return ExportFile{}, ErrEmptyExport
	}
	if len(rows) > limit {
		return ExportFile{}, ExportLimitError{Limit: limit}
	}
	report := buildUsageReport(filter, rows, s.zone)
	var data []byte
	if format == "xlsx" {
		data, err = renderWorkbook(report)
	} else {
		data, err = s.renderer.render(ctx, report)
	}
	if err != nil {
		return ExportFile{}, err
	}
	filename := "taraz-usage-" + time.Now().In(s.zone).Format("2006-01-02") + "." + format
	return ExportFile{Name: filename, ContentType: contentType, Content: data}, nil
}

var workbookHeaders = []string{
	"شناسهٔ درخواست", "زمان UTC", "سازمان", "پروژه", "مدل", "پیشوند کلید", "وضعیت", "توکن ورودی", "توکن خروجی",
	"نرخ ورودی / ۱٬۰۰۰ توکن", "نرخ خروجی / ۱٬۰۰۰ توکن", "هزینهٔ محاسبه‌شده", "برداشت", "پاسخ (میلی‌ثانیه)", "نگهداری",
}

// Excel retains 15 significant digits. Larger exact amounts remain text rather than being rounded.
func excelAmount(value string) any {
	digits := strings.TrimLeft(strings.ReplaceAll(value, ".", ""), "0")
	if len(digits) <= 15 {
		if number, err := strconv.ParseFloat(value, 64); err == nil {
			return number
		}
	}
	return value
}

func renderWorkbook(report usageReport) ([]byte, error) {
	book := excelize.NewFile()
	defer book.Close()
	oldSheet := book.GetSheetName(0)
	sheet := "تاریخچه مصرف"
	if err := book.SetSheetName(oldSheet, sheet); err != nil {
		return nil, err
	}
	rtl, gridLines := true, false
	if err := book.SetSheetView(sheet, 0, &excelize.ViewOptions{RightToLeft: &rtl, ShowGridLines: &gridLines}); err != nil {
		return nil, err
	}
	if err := book.SetPanes(sheet, &excelize.Panes{Freeze: true, YSplit: 6, TopLeftCell: "A7", ActivePane: "bottomLeft"}); err != nil {
		return nil, err
	}
	title, err := book.NewStyle(&excelize.Style{
		Font: &excelize.Font{Bold: true, Size: 17, Color: "FFFFFF"}, Fill: excelize.Fill{Type: "pattern", Pattern: 1, Color: []string{"191C3F"}},
		Alignment: &excelize.Alignment{Horizontal: "right", Vertical: "center", ReadingOrder: 2},
	})
	if err != nil {
		return nil, err
	}
	header, err := book.NewStyle(&excelize.Style{
		Font: &excelize.Font{Bold: true, Color: "FFFFFF"}, Fill: excelize.Fill{Type: "pattern", Pattern: 1, Color: []string{"4837AD"}},
		Alignment: &excelize.Alignment{Horizontal: "center", Vertical: "center", WrapText: true, ReadingOrder: 2},
	})
	if err != nil {
		return nil, err
	}
	metadata, err := book.NewStyle(&excelize.Style{
		Font: &excelize.Font{Size: 11, Color: "293553"}, Fill: excelize.Fill{Type: "pattern", Pattern: 1, Color: []string{"EEF0FA"}},
		Alignment: &excelize.Alignment{Horizontal: "right", Vertical: "center", ReadingOrder: 2, WrapText: true},
	})
	if err != nil {
		return nil, err
	}
	currency, precise := "#,##0.00", "#,##0.0000"
	scale2, err := book.NewStyle(&excelize.Style{CustomNumFmt: &currency})
	if err != nil {
		return nil, err
	}
	scale4, err := book.NewStyle(&excelize.Style{CustomNumFmt: &precise})
	if err != nil {
		return nil, err
	}
	lines := []string{
		"تراز  |  گزارش تاریخچهٔ مصرف",
		report.Organization + "  ·  " + report.Project + "  ·  " + report.Period,
		"برداشت " + groupNumber(report.Total) + " تومان  ·  " + groupNumber(report.Requests) + " درخواست  ·  " + groupNumber(report.Tokens) + " توکن",
		"زمان تهیه به وقت تهران " + report.GeneratedAt + "  ·  واحد مبالغ تومان  ·  زمان ردیف‌ها UTC",
		report.Filters,
	}
	for i, line := range lines {
		n := strconv.Itoa(i + 1)
		style, height := metadata, 23.0
		if i == 0 {
			style, height = title, 37
		}
		if err := book.MergeCell(sheet, "A"+n, "O"+n); err != nil {
			return nil, err
		}
		if err := book.SetCellStr(sheet, "A"+n, line); err != nil {
			return nil, err
		}
		if err := book.SetCellStyle(sheet, "A"+n, "O"+n, style); err != nil {
			return nil, err
		}
		if err := book.SetRowHeight(sheet, i+1, height); err != nil {
			return nil, err
		}
	}
	if err := book.SetSheetRow(sheet, "A6", &workbookHeaders); err != nil {
		return nil, err
	}
	if err := book.SetCellStyle(sheet, "A6", "O6", header); err != nil {
		return nil, err
	}
	if err := book.SetRowHeight(sheet, 6, 29); err != nil {
		return nil, err
	}
	for i, size := range []float64{40, 30, 24, 25, 23, 24, 12, 16, 16, 24, 24, 22, 18, 18, 13} {
		column, _ := excelize.ColumnNumberToName(i + 1)
		if err := book.SetColWidth(sheet, column, column, size); err != nil {
			return nil, err
		}
	}
	for i, item := range report.Rows {
		source := "فعال"
		if item.Archived {
			source = "آرشیو"
		}
		row := []any{item.RequestID, item.RequestedAt, item.OrgName, item.ProjectName, item.ModelCode, item.KeyPrefix,
			item.Status, item.Input, item.Output, excelAmount(item.InputRate), excelAmount(item.OutputRate),
			excelAmount(item.Calculated), excelAmount(item.Charged), item.Latency, source}
		if err := book.SetSheetRow(sheet, "A"+strconv.Itoa(i+7), &row); err != nil {
			return nil, err
		}
	}
	last := strconv.Itoa(len(report.Rows) + 6)
	if err := book.SetCellStyle(sheet, "J7", "L"+last, scale4); err != nil {
		return nil, err
	}
	if err := book.SetCellStyle(sheet, "M7", "M"+last, scale2); err != nil {
		return nil, err
	}
	if err := book.AutoFilter(sheet, "A6:O"+last, nil); err != nil {
		return nil, err
	}
	buffer, err := book.WriteToBuffer()
	if err != nil {
		return nil, err
	}
	return buffer.Bytes(), nil
}

//go:embed usage-report.html
var reportHTML string

var reportTemplate = template.Must(template.New("usage").Funcs(template.FuncMap{
	"number": groupNumber, "date": rowTimestamp,
}).Parse(reportHTML))

type pdfRenderer struct {
	browser string
	slot    chan struct{}
}

func (p *pdfRenderer) render(ctx context.Context, report usageReport) ([]byte, error) {
	select {
	case p.slot <- struct{}{}:
		defer func() { <-p.slot }()
	default:
		return nil, ErrPDFBusy
	}
	ctx, cancel := context.WithTimeout(ctx, 45*time.Second)
	defer cancel()
	dir, err := os.MkdirTemp("", "taraz-report-")
	if err != nil {
		return nil, err
	}
	defer os.RemoveAll(dir)
	htmlPath := filepath.Join(dir, "report.html")
	pdfPath := filepath.Join(dir, "report.pdf")
	var html bytes.Buffer
	if err := reportTemplate.Execute(&html, report); err != nil {
		return nil, err
	}
	if err := os.WriteFile(htmlPath, html.Bytes(), 0600); err != nil {
		return nil, err
	}
	target := url.URL{Scheme: "file", Path: htmlPath}
	command := exec.CommandContext(ctx, p.browser, "--headless", "--no-sandbox", "--disable-dev-shm-usage",
		"--disable-gpu", "--disable-extensions", "--disable-background-networking",
		"--host-resolver-rules=MAP * ~NOTFOUND", "--no-first-run",
		"--user-data-dir="+filepath.Join(dir, "profile"), "--no-pdf-header-footer", "--print-to-pdf="+pdfPath, target.String())
	if err := command.Run(); err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errors.New("PDF renderer failed")
	}
	content, err := os.ReadFile(pdfPath)
	if err != nil || !bytes.HasPrefix(content, []byte("%PDF-")) {
		return nil, errors.New("invalid PDF output")
	}
	return content, nil
}
