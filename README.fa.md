# تراز · دموی مدیریت مصرف هوش مصنوعی

تراز مصرف APIهای هوش مصنوعی را برای سازمان و پروژه اندازه می‌گیرد. اپراتور کلید صادر می‌کند، تعرفهٔ ورودی و خروجی را تعیین می‌کند و با شبیه‌ساز، ثبت مصرف و برداشت اعتبار را می‌بیند. گزارش فیلترشدهٔ تاریخچه از پنل به‌صورت Excel و PDF قابل دریافت است.

```mermaid
flowchart LR
    Browser["پنل React و Vite"] --> Web["Nginx"]
    Web -->|"/api/v1"| Go["API با Go"]
    Go -->|"ثبت و برداشت"| Procedures["رویه‌های SQL Server"]
    Go -->|"گزارش و خروجی"| Reports["View و TVF"]
```

نسخه‌های آزمون Docker شامل SQL Server 2022 CU27 (`16.0.4295.3`)، Go `1.25.14`، Node `22.23.5`، React `19.3.1`، Vite `7.3.8` و TypeScript `5.9.3` هستند. [نتایج فاز ۷](sql/phase-7/results.fa.md)

## اجرای تازه برای دمو

در PowerShell از ریشهٔ پروژه، با Docker Desktop روشن و context `desktop-linux` اجرا کن.

```powershell
.\scripts\Test-Demo.ps1 -PrepareOnly
```

اسکریپت نشانی پنل، اتصال SSMS و دستور خاموش‌کردن همان محیط را چاپ می‌کند. هر اجرا دیتابیس `TarazDemo` را روی Volume خودش نصب می‌کند. اگر پورت‌های پیش‌فرض اشغال هستند، با `-WebPort` و `-SqlPort` مقادیر آزاد بده. [صفحهٔ ورود محیط ارائه](http://127.0.0.1:18087/login) · [راهنمای دفاع و آزمون کامل](sql/phase-7/README.fa.md)

برای مرور سه‌دقیقه‌ای، با ایمیل آزمایشی و رمز محلی از فایل `.secrets/demo-operator.txt` وارد شو. در «شبیه‌ساز درخواست» سناریوی «مثال آوند · ۱٬۵۰۰ و ۲۵۰ توکن» را یک بار اجرا کن. برداشت **۲۵۰٫۰۰**، مانده **۴٬۷۵۰** و مصرف **۸۵۰ تومان** است. «مشاهده در تاریخچه» را در تب جدا باز کن و از همان رسید Excel یا PDF بگیر. سپس در تب شبیه‌ساز یک درخواست تازه بفرست تا رد بودجه را ببینی. [کوئری تطبیق رسید در SSMS](sql/phase-7/03-trace-request.sql)

## اجرای اصلی و نصب دستی در SSMS

برای نصب دستی، ابتدا فقط SQL Server و دیتابیس را آماده کن.

```powershell
.\scripts\Initialize-Demo.ps1
docker --context desktop-linux compose up -d --wait db
docker --context desktop-linux compose run --rm --no-deps -T db-init
```

در SSMS با **SQL Server Authentication** به `127.0.0.1,14333` وصل شو. در محیط محلی از کاربر `sa`، رمز `.secrets/db-admin.txt` و گزینهٔ **Trust server certificate** استفاده کن. برای تأیید مقصد، در تب Query دستور زیر را اجرا کن. نام دیتابیس باید `TarazDemo` و پیشوند نسخه `16.` باشد.

```sql
USE [TarazDemo];
SELECT DB_NAME() AS DatabaseName, SERVERPROPERTY('ProductVersion') AS ProductVersion;
```

فایل‌های نصب فازهای ۲، ۳ و ۴ را به ترتیب راهنماهای جدول پایین در SSMS اجرا کن. سپس این دستور را بزن تا نقش محدود Go به‌صورت خودکار نصب شود و وب و API بالا بیایند. اگر دیتابیس اصلی آماده است از همین مرحله ادامه بده.

```powershell
docker --context desktop-linux compose up -d --build --wait web
docker --context desktop-linux compose ps -a
Invoke-RestMethod http://127.0.0.1:8080/healthz
```

خروجی سلامت `ok` است و وضعیت `db`، `api` و `web` باید `healthy` باشد. در مرحلهٔ اول اجرای SQL، `db-init` موفق می‌شود. هنگام اجرای وب، `api-init` باید با `Exited (0)` پایان یابد. [ورود به پنل اصلی](http://127.0.0.1:8080/login)

| تنظیم | کاربرد |
| --- | --- |
| `DEMO_PORT` و `DEMO_SQL_PORT` | پورت وب و SSMS روی localhost. مقدار پیش‌فرض ۸۰۸۰ و ۱۴۳۳۳ است. |
| `DEMO_OPERATOR_EMAIL` و `DEMO_OPERATOR_PASSWORD` | در صورت تنظیم پیش از اجرای Compose، برای ورود از همین مقادیر در فرم استفاده کن. |
| `.secrets/db-admin.txt` و `.secrets/db-app.txt` | رمزهای محلی که اسکریپت راه‌اندازی می‌سازد. Go با حساب محدود `taraz_app` متصل می‌شود. |

## آزمون و راهنمای مرحله‌ها

در API زیر پیشوند `/api/v1`، از `POST /sessions` برای ورود، `GET /dashboard/snapshot` برای خواندن پنل و `POST /simulator/requests` برای پردازش استفاده می‌شود. مبلغ‌ها و شناسه‌ها در قرارداد HTTP رشته‌اند تا دقت اعشار و شناسه‌های بزرگ حفظ شود. [مسیرهای Go](backend/http.go) · [آداپتر React](frontend/src/api/http.ts)

تست کامل از صفر را با `.\scripts\Test-Demo.ps1` اجرا کن. لاگ‌ها پس از جمع‌شدن محیط آزمون در `artifacts/phase-7/` باقی می‌مانند. ساخت Docker هم تست‌های Go و رابط را طبق Dockerfile اجرا می‌کند. برای اجرای مستقل تست واحد رابط و دادهٔ Mock در Docker از مرحلهٔ build استفاده کن.

```powershell
docker --context desktop-linux build --target build -t taraz/dashboard-test ./frontend
docker --context desktop-linux run --rm taraz/dashboard-test npm test
```

| فاز | راهنما |
| --- | --- |
| ۲ | مدل داده، ERD، نصب و دادهٔ نمونه. [فاز ۲](sql/phase-2/README.fa.md) |
| ۳ | توابع مالی، تریگرها و اثبات هم‌زمانی در دو نشست. [فاز ۳](sql/phase-3/README.fa.md) |
| ۴ | گزارش، ایندکس، آرشیو، snapshot و بازیابی. [فاز ۴](sql/phase-4/README.fa.md) |
| ۵ | مسیرهای پنل React و سناریوهای رابط. [فاز ۵](frontend/README.fa.md) |
| ۶ | دسترسی Go، مسیرهای API و تست دستی Excel و PDF. [فاز ۶](sql/phase-6/README.fa.md) |
| ۷ | اجرای تمیز، آزمون بار و مراحل دفاع. [فاز ۷](sql/phase-7/README.fa.md) |

[فهرست اسکریپت‌های SQL](sql/README.fa.md)
