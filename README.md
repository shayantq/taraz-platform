<div align="center">

<img src="docs/social-preview.png" alt="تراز، زیرساخت سنجش مصرف و صورت‌حساب هوش مصنوعی" width="100%">

[![آزمون‌ها](https://github.com/shayantq/taraz-platform/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/shayantq/taraz-platform/actions/workflows/ci.yml)
[![تحلیل امنیت](https://github.com/shayantq/taraz-platform/actions/workflows/codeql.yml/badge.svg?branch=main)](https://github.com/shayantq/taraz-platform/actions/workflows/codeql.yml)
[![پوشش Go در خط مبنا](https://img.shields.io/badge/Go%20coverage%20%7C%20baseline-26.7%25-7664cf)](https://github.com/shayantq/taraz-platform/actions/workflows/ci.yml)
[![Go](https://img.shields.io/badge/Go-1.25-00ADD8?logo=go&logoColor=white)](backend/go.mod)
[![React](https://img.shields.io/badge/React-19-149ECA?logo=react&logoColor=white)](frontend/package.json)
[![SQL Server](https://img.shields.io/badge/SQL_Server-2022-A91D22)](compose.yaml)

</div>

# تراز | Taraz Platform

تراز مصرف APIهای هوش مصنوعی را به پروژه و سازمان نسبت می‌دهد، سقف مصرف را می‌سنجد و نتیجهٔ پردازش را به رسید و دفتر مالی قابل ردیابی تبدیل می‌کند.

**وضعیت توسعه** · خط مبنای نسخهٔ دمو با اپراتور واحد، مصرف شبیه‌سازی‌شده و اجرای محلی. پوشش محلی آزمون واحد Go در این خط مبنا ۲۶٫۷٪ است. پوشش هر اجرای CI در خلاصه و فایل `backend-coverage` همان اجرا ثبت می‌شود.

## معماری

```mermaid
flowchart LR
  UI["پنل React و TypeScript"] --> WEB["Nginx"]
  WEB -->|"/api/v1"| API["سرویس Go"]
  API -->|SQL پارامتری| SQL["SQL Server"]
  SQL --> TX["سهمیه، برداشت اتمیک و رسید"]
  SQL --> READ["تاریخچه، نماها و توابع گزارش"]
  API --> EXP["Excel و PDF"]
```

| پیاده‌شده | مسیر توسعهٔ محصول |
| --- | --- |
| سازمان، پروژه و سقف بودجه، صدور و چرخش کلید | کاربران و نقش‌ها و تفکیک دسترسی سازمان‌ها |
| نرخ جداگانهٔ توکن ورودی و خروجی، برداشت اتمیک و بازپخش رسید | اتصال ارائه‌دهنده، رزرو و تسویه بر اساس مصرف واقعی |
| دفتر اعتبار، هشدار، گزارش، آرشیو و تمرین بازیابی | پرداخت و تجربهٔ چت روی درگاه مصرف |

## شروع سریع

Docker با کانتینر لینوکس و PowerShell لازم است. از ریشهٔ مخزن اجرا کنید.

```powershell
./scripts/Test-Demo.ps1 -PrepareOnly
```

نشانی پنل و SQL در انتهای اجرا چاپ می‌شود. در تنظیم پیش‌فرض پنل روی `http://127.0.0.1:18087/login` است. ایمیل اپراتور `demo@taraz.test` و رمز اختصاصی از فایل محلی `.secrets/demo-operator.txt` خوانده می‌شود. گزینه‌های اختیاری اجرا در [قالب محیط](.env.example) آمده‌اند.

برای اجرای آزمون کامل روی دیتابیس جدا و ثبت خروجی در `artifacts/phase-7/`، دستور `./scripts/Test-Demo.ps1` را اجرا کنید. [راهنمای محلی](README.fa.md)

| مسیر | مسئولیت |
| --- | --- |
| `frontend/` | پنل فارسی و آزمون‌های React |
| `backend/` | API، نشست و خروجی گزارش |
| `sql/` | اسکیمای SQL، تراکنش‌ها و آزمون‌های دیتابیس |
| `docker/` و `scripts/` | اجرای محلی و بازتولید آزمون |
| `.github/` | گردش بازبینی، کنترل کیفیت و آماده‌سازی انتشار |

[مشارکت](CONTRIBUTING.md) · [گزارش امنیتی](SECURITY.md) · [مجوز اختصاصی](LICENSE)
