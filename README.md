<div align="center">

<img src="docs/social-preview.png" alt="تراز، زیرساخت سنجش مصرف و صورت‌حساب هوش مصنوعی" width="100%">

[![آزمون‌های main](https://github.com/shayantq/taraz-platform/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/shayantq/taraz-platform/actions/workflows/ci.yml)
[![تحلیل امنیت main](https://github.com/shayantq/taraz-platform/actions/workflows/codeql.yml/badge.svg?branch=main)](https://github.com/shayantq/taraz-platform/actions/workflows/codeql.yml)
[![Go](https://img.shields.io/badge/Go-1.26-00ADD8?logo=go&logoColor=white)](backend/go.mod)
[![React](https://img.shields.io/badge/React-19-149ECA?logo=react&logoColor=white)](frontend/package.json)
[![SQL Server](https://img.shields.io/badge/SQL_Server-2022-A91D22)](compose.yaml)

</div>

# تراز | Taraz NextGen

تراز زیرساخت مدیریت دسترسی، سهمیه، سنجش مصرف و صورت‌حساب سرویس‌های هوش مصنوعی است. AI Gateway محصول اول در مسیر توسعه است. هستهٔ مالی SQL Server هزینه، رزرو، رسید و دفتر دوطرفهٔ هر سازمان را در تراکنش‌های کنترل‌شده ثبت می‌کند.

**وضعیت فاز صفر** — زیربنای پلتفرم و هستهٔ مالی V2 در دامنهٔ دموی محلی پیاده‌سازی و آزموده شده‌اند. پردازش ارائه‌دهنده و برداشت واقعی غیرفعال‌اند. آمادگی عرضهٔ تجاری هنوز تأیید نشده است. نشان‌های CI مربوط به شاخهٔ `main` هستند.

## معماری فعلی

```mermaid
flowchart LR
  UI["کنسول React / TypeScript"] --> Web["Nginx"]
  Web --> API["Go · آداپتر HTTP v1 و v2"]
  API --> Identity["هویت، سازمان، مجوز و محصول"]
  API --> Finance["مالی V2، تعرفه و سنجش مصرف"]
  API --> Reports["گزارش و خروجی Excel / PDF"]
  Identity --> SQL[("SQL Server 2022")]
  Finance --> SQL
  Reports --> SQL
  SQL --> Outbox["صف رویداد تراکنشی"]
  Outbox --> Worker["worker و بازیابی زمان‌بندی‌شده"]
  Worker --> SQL
```

| قابلیت موجود در فاز صفر | مسیر توسعهٔ محصول |
| --- | --- |
| کاربران، نشست پایدار، مستأجر، تیم، RBAC، کلیدهای دارای Scope و اشتراک Gateway | اتصال امن ارائه‌دهنده، مسیریابی و fallback |
| رزرو، تسویه، آزادسازی، استرداد آزمایشی، تعرفهٔ نسخه‌دار، تطبیق و مدیریت نتیجهٔ نامشخص | سیاست مالی تجاری، پرداخت و مصرف معتبر ارائه‌دهنده |
| ثبت ممیزی، صف SQL، retry محدود، worker، سلامت و متریک | بهره‌برداری تجاری، کنترل‌های عملیاتی و آزمون ظرفیت |
| کنسول فارسی RTL، تم روشن و تاریک، گزارش دمو و Excel/PDF | تجربهٔ کامل Gateway و توسعهٔ محصولات مستقل |

[معماری فنی، دیتابیس، قراردادهای API، امنیت و بازیابی](docs/NEXTGEN-PHASE-0.fa.md) · [Tracker و وضعیت پذیرش](PHASE_0_TRACKER.md)

## شروع سریع

با Docker و PowerShell از ریشهٔ مخزن اجرا کنید.

```powershell
./scripts/Test-Demo.ps1 -PrepareOnly
```

این دستور دیتابیس و محیط مستقل دمو را می‌سازد. نشانی وب و SQL در انتهای اجرا چاپ می‌شود. در تنظیم پیش‌فرض پنل روی `http://127.0.0.1:18087/login` قرار دارد. ایمیل اپراتور `demo@taraz.test` است و رمز از فایل محلی `.secrets/demo-operator.txt` خوانده می‌شود. برای تست کامل محلی `./scripts/Test-Demo.ps1` را اجرا کنید. [راهنمای راه‌اندازی و آزمون](README.fa.md)

| مسیر | مسئولیت |
| --- | --- |
| `frontend/` | کنسول، صفحات ماژولی، قرارداد دسترسی و آزمون React |
| `backend/` | سرویس Go، آداپتر HTTP، ماژول‌ها و workerها |
| `sql/phase-*` | قرارداد سازگار دمو، مدل داده و رویه‌های قبلی |
| `sql/nextgen/` | مهاجرت‌های افزایشی، زیربنای هویت، هستهٔ مالی و زیرساخت |
| `docs/` و `PHASE_0_TRACKER.md` | معماری، قراردادها، پذیرش و محدودیت‌ها |
| `.github/` | کنترل کیفیت، بازبینی و آماده‌سازی انتشار |

[تاریخچهٔ تغییرات](CHANGELOG.md) · [مشارکت](CONTRIBUTING.md) · [گزارش امنیتی](SECURITY.md) · [مجوز اختصاصی](LICENSE)
