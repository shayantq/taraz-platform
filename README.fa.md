# تراز NextGen · راه‌اندازی و آزمون محلی

این راهنما اجرای محلی کنسول، زیربنای مستأجری و هستهٔ مالی آزمایشی V2 را پوشش می‌دهد. شبیه‌ساز قبلی و گزارش Excel/PDF برای دمو باقی مانده‌اند. برداشت واقعی غیرفعال است. [معماری و قراردادهای فاز صفر](docs/NEXTGEN-PHASE-0.fa.md)

```mermaid
flowchart LR
    Browser["پنل React و Vite"] --> Web["Nginx"]
    Web -->|"/api/v1 و /api/v2"| Go["API با Go"]
    Go -->|"نشست، مجوز و رزرو/تسویهٔ آزمایشی"| Procedures["رویه‌های SQL Server"]
    Go -->|"گزارش و خروجی"| Reports["نماها و توابع گزارش"]
    Procedures --> Events["Outbox تراکنشی"]
    Events --> Worker["پردازش و بازیابی"]
```

نسخه‌های جاری پروژه شامل SQL Server 2022 CU27 (`16.0.4295.3`)، Go `1.26.12`، Node 22، React `19.3.1`، Vite `7.3.8` و TypeScript `5.9.3` هستند. [شواهد فاز صفر](PHASE_0_TRACKER.md)

## اجرای تازه برای دمو

در PowerShell از ریشهٔ پروژه، با Docker Desktop روشن و context `desktop-linux` اجرا کن.

```powershell
.\scripts\Test-Demo.ps1 -PrepareOnly
```

اسکریپت نشانی پنل، اتصال SSMS و دستور خاموش‌کردن همان محیط را چاپ می‌کند. هر اجرا دیتابیس `TarazDemo` را روی Volume خودش نصب می‌کند. اگر پورت‌های پیش‌فرض اشغال هستند، با `-WebPort` و `-SqlPort` مقادیر آزاد بده. [صفحهٔ ورود محیط ارائه](http://127.0.0.1:18087/login) · [راهنمای دفاع و آزمون کامل](sql/phase-7/README.fa.md)

در دیتابیس تازهٔ نمونه، با ایمیل `demo@taraz.test` و رمز محلی از فایل `.secrets/demo-operator.txt` وارد شو. در شبیه‌ساز v1 سناریوی «مثال آوند · ۱٬۵۰۰ و ۲۵۰ توکن» را یک بار اجرا کن. برداشت آزمایشی **۲۵۰٫۰۰**، مانده **۴٬۷۵۰** و مصرف **۸۵۰ تومان** است. «مشاهده در تاریخچه» را در تب جدا باز کن و از همان رسید Excel یا PDF بگیر. سپس یک درخواست تازه بفرست تا رد بودجه را ببینی. [کوئری تطبیق رسید قدیمی در SSMS](sql/phase-7/03-trace-request.sql)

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

فایل‌های نصب فازهای ۲، ۳ و ۴ را به ترتیب راهنماهای جدول پایین در SSMS اجرا کن. `api-init` نقش Go، قراردادهای ماژول‌ها و چهار مهاجرت NextGen را به‌ترتیب نصب می‌کند. برای ارتقای دیتابیس دارای داده، ابتدا پشتیبان معتبر و سازگاری مهاجرت را در محیط جدا بررسی کن. پس از تأیید مقصد و تخلیهٔ درخواست‌های در حال اجرا، راه‌اندازی را انجام بده.

```powershell
docker --context desktop-linux compose up -d --build --wait web
docker --context desktop-linux compose ps -a
Invoke-RestMethod http://127.0.0.1:8080/healthz
```

خروجی `GET /healthz` در نشانی وب سلامت Nginx را نشان می‌دهد. وضعیت `db`، `api` و `web` باید `healthy` باشد. `db-init` و `api-init` باید با خروج موفق پایان یابند. برای بررسی آمادگی SQL و متریک‌های API، از داخل همان پروژه اجرا کن.

```powershell
docker --context desktop-linux compose exec -T api /usr/local/bin/taraz-api healthcheck
docker --context desktop-linux compose exec -T api /usr/local/bin/taraz-api metrics
```

[ورود به پنل اصلی](http://127.0.0.1:8080/login)

| تنظیم | کاربرد |
| --- | --- |
| `DEMO_PORT` و `DEMO_SQL_PORT` | پورت وب و SSMS روی localhost. مقدار پیش‌فرض ۸۰۸۰ و ۱۴۳۳۳ است. |
| `DEMO_OPERATOR_EMAIL` | ایمیل ورود اپراتور دمو. مقدار پیش‌فرض `demo@taraz.test` است. |
| `DEMO_OPERATOR_PASSWORD_FILE` | مسیر فایل رمز اپراتور روی میزبان برای Compose و اسکریپت آزمون. مقدار پیش‌فرض `.secrets/demo-operator.txt` است. برای رمز سفارشی، آن را در فایل قرار بده و مسیر فایل را تنظیم کن. |
| `TARAZ_DEMO_OPERATOR_ENABLED` | اپراتور سراسری فقط برای اجرای محلی. Compose دمو آن را فعال می‌کند و باینری مستقل به‌صورت پیش‌فرض آن را غیرفعال نگه می‌دارد. |
| `TARAZ_HTTPS` | فعال‌سازی Secure cookie برای محیطی که واقعاً HTTPS دارد. Compose محلی به‌شکل HTTP کار می‌کند. |
| `.secrets/db-admin.txt` و `.secrets/db-app.txt` | رمزهای محلی که اسکریپت راه‌اندازی می‌سازد. Go با حساب محدود `taraz_app` متصل می‌شود. |

راز اپراتور در API کانتینر از `/run/secrets/demo_operator_password` خوانده می‌شود و Compose فقط مسیر فایل را به API می‌دهد. برای اجرای مستقل Go، `SQLSERVER_DSN_FILE` یا تنظیمات اتصال و `SQLSERVER_PASSWORD_FILE` موجودند. `SQLSERVER_DSN` برای سازگاری اجرای مستقل نیز پشتیبانی می‌شود. فایل راز و خروجی خصوصی آزمون‌ها در مخزن قرار نمی‌گیرند.

## آزمایش نقش و مالی V2

در یک محیط تازهٔ دمو، ابتدا اپراتور یک سازمان و پروژهٔ نمونه با اعتبار مصنوعی آماده می‌کند. سپس با قراردادهای `/api/v2/platform` مستأجر را ایجاد، سازمان را منتسب، کاربر و عضویت را ثبت و اشتراک Gateway را فعال می‌کند. کاربر توسعه‌دهنده پس از ورود و انتخاب سازمان، کلید با Scope مشخص می‌سازد. آزمون دسترسی از کنسول و شبیه‌سازی مالی با API `/api/v2/financial/simulations` انجام می‌شود. مدیر برای فرمان مالی باید مجوز صریح آزمایشی داشته باشد. [قرارداد دقیق HTTP، مالی و مجوز](docs/NEXTGEN-PHASE-0.fa.md#۳-قرارداد-دسترسی-و-http)

## آزمون و راهنمای مرحله‌ها

در API v1، `POST /sessions` ورود، `GET /dashboard/snapshot` پنل و `POST /simulator/requests` پردازش آزمایشی قبلی را انجام می‌دهند. قراردادهای v2 به دامنهٔ سازمان و هستهٔ مالی جدید مربوط‌اند. مبلغ‌ها و شناسه‌های بزرگ در قرارداد HTTP رشته‌اند. [مسیرهای Go](backend/internal/httpapi/http.go) · [آداپتر React](frontend/src/api/http.ts)

تست کامل از صفر را با `.\scripts\Test-Demo.ps1` اجرا کن. لاگ‌ها پس از جمع‌شدن محیط آزمون در `artifacts/phase-7/` باقی می‌مانند. ساخت Docker هم تست‌های Go و رابط را طبق Dockerfile اجرا می‌کند. برای اجرای مستقل تست واحد رابط و دادهٔ Mock در Docker از مرحلهٔ build استفاده کن.

برای بررسی مخصوص ورود فایل‌محور و metadata کانتینر، `.\scripts\Test-Demo.ps1 -LoginOnly` را اجرا کن. تست‌های SQL مالی و زیرساخت V2 حالت‌های جداگانهٔ `financial` و `infrastructure` در `docker/sql/phase7-verify.sh` دارند. برای هر حالت از یک اجرای تازهٔ `-PrepareOnly` و نام پروژهٔ دقیق چاپ‌شده استفاده کن. پیش از smoke زیرساخت، API همان پروژه را متوقف کن تا worker دادهٔ آزمون را پیش از بررسی مصرف نکند.

```powershell
# نام دقیق پروژهٔ ایزوله که Test-Demo چاپ کرده است
$project = '<taraz-phase7-...>'
$runner = (Resolve-Path .\docker\sql\phase7-verify.sh).Path
docker --context desktop-linux compose -p $project stop api
docker --context desktop-linux compose -p $project run --rm --no-deps -T --entrypoint /bin/bash `
  -e "TARAZ_VERIFY_PROJECT=$project" -v "${runner}:/verify/phase7-verify.sh:ro" `
  api-init /verify/phase7-verify.sh financial
```

برای آزمون زیرساخت در پروژهٔ تازهٔ مستقل، مقدار آخر `financial` را با `infrastructure` جایگزین کن. پس از پایان و ذخیرهٔ شواهد، دستور جمع‌کردن همان پروژهٔ موقت که اسکریپت چاپ کرده را استفاده کن. تأییدهای ۰٫۹ و سناریوهای باز در [Tracker](PHASE_0_TRACKER.md) ثبت شده‌اند.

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
| صفر NextGen | [معماری، مالی V2، نام‌فضاهای SQL، API، امنیت و بازیابی](docs/NEXTGEN-PHASE-0.fa.md) |

[فهرست اسکریپت‌های SQL](sql/README.fa.md)
