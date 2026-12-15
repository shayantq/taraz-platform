# فاز ۲ · مدل داده و اجرای دستی در SSMS

این فاز شامل ERD، جدول‌ها، قیدها، دادهٔ نمونه و تست پذیرش است. همهٔ فایل‌های این پوشه برای اجرای دستی آماده‌اند. در SSMS به `127.0.0.1,14333` و دیتابیس `TarazDemo` وصل شو. برای هر فایل از `Ctrl + O` استفاده کن، اتصال تب را بررسی کن و با `F5` کل فایل را اجرا کن. تنظیمات اتصال و محل رمز در [راهنمای فاز اول](../../README.fa.md) آمده است.

اگر می‌خواهی هر جدول را خودت تایپ کنی، اول ستون‌ها و قیدهای همان تسک را از ERD و توضیحات پایین مرور کن. بعد اسکریپت آماده را برای مقایسه با کد خودت باز کن. هر دو مسیر به چک‌لیست یکسان ختم می‌شوند.

## ترتیب اجرا و تست هر تسک

| تسک | فایل | چیزی که بعد از اجرای دستی باید ببینی |
|---|---|---|
| **۱. تأیید مقصد و ساعت** | [00-check-environment.sql](00-check-environment.sql) | `DatabaseName = TarazDemo`، `HostPlatform = Linux`، نسخهٔ `16.x`، اختلاف ساعت سرور با UTC برابر `0` و یک ردیف `Iran Standard Time`. |
| **۲. جدول‌های پایه** | [01-core-schema.sql](01-core-schema.sql) | در خروجی `CoreTable` چهار نام `Organizations`، `Projects`، `APIKeys` و `AIModels` را ببین. |
| **۳. جدول‌های عملیاتی** | [02-usage-schema.sql](02-usage-schema.sql) | در خروجی `OperationalTable` شش نام، شامل لاگ، آرشیو، رسید، گردش مالی، هشدار و ممیزی تعرفه را ببین. شمار کل جدول‌های پروژه ۱۰ است. |
| **۴. دادهٔ نمونه** | [03-demo-data.sql](03-demo-data.sql) | `Demo fixture inserted`، مقدار `FixtureRequests = 240` و پنج ماندهٔ کیف پول. سطر آوند باید `5000.00` تومان داشته باشد. در اجرای دوم، `Demo fixture already present` انتظار می‌رود. |
| **۵. پذیرش داده و قیدها** | [04-verify-data.sql](04-verify-data.sql) و [05-test-constraints.sql](05-test-constraints.sql) | در هر دو خروجی ستون `Result` باید برای همهٔ ردیف‌ها `PASS` باشد. فایل ۰۵ را در تب تازه اجرا کن. |

پس از هر تسک، در Object Explorer مسیر `Databases > TarazDemo > Tables` را Refresh کن. اگر خطا دیدی، شماره و متن خطا را از تب **Messages** بردار تا همان مرحله را بررسی کنیم.

## ERD

```mermaid
erDiagram
    Organizations o|--o{ Organizations : parent
    Organizations ||--o{ Projects : owns
    Projects ||--o{ APIKeys : issues
    APIKeys ||--o{ UsageLogs : scopes
    AIModels ||--o{ UsageLogs : prices
    APIKeys ||--o{ UsageLogs_ColdArchive : scopes
    AIModels ||--o{ UsageLogs_ColdArchive : prices
    APIKeys ||--o{ RequestReceipts : identifies
    Organizations ||--o{ CreditTransactions : owns
    RequestReceipts o|--o| CreditTransactions : deduction
    Organizations ||--o{ QuotaAlerts : receives
    Projects o|--o{ QuotaAlerts : scopes
    CreditTransactions o|--o| QuotaAlerts : suspension
    AIModels ||--o{ PricingAuditLogs : audits
```

## نکات نوشتن جدول‌ها

### تسک ۲ · چهار جدول پایه

- **Organizations** با `OrgID` شروع می‌شود. `ParentOrgID` اختیاری است و به همان جدول اشاره می‌کند. سپس ایمیل یکتا، کیف پول غیرمنفی و بودجهٔ اختیاری را اضافه کن. حالت `Suspended` دلیل تعلیق می‌خواهد.
- **Projects** مالک سازمانی و سقف ماهانهٔ مثبت دارد. نام پروژه داخل همان سازمان یکتاست. پیش‌فرض پروژه فعال است.
- **APIKeys** به پروژه وصل است. `KeyPrefix` برای نمایش است و `KeyHash` یک SHA-256 هگز ۶۴کاراکتری با حروف کوچک است. یکتایی هش با `UX_APIKeys_KeyHash` اعمال می‌شود.
- **AIModels** نرخ ورودی و خروجی جداگانه دارد. نرخ صفر معتبر است. یکتایی مدل با `UX_AIModels_ModelCode` اعمال می‌شود.

**تست دستی تکمیلی.** `dbo.APIKeys > Columns` را باز کن و نوع `char(64)` را ببین. در `Indexes` دنبال `UX_APIKeys_KeyHash` بگرد. روی `dbo.Projects` هم بازهٔ معتبر را با قید `CK_Projects_BudgetPositive` تطبیق بده. [مستندات CREATE TABLE](https://learn.microsoft.com/en-us/sql/t-sql/statements/create-table-transact-sql?view=sql-server-ver16)

### تسک ۳ · لاگ، مالی و ممیزی

- **UsageLogs** شناسهٔ `BIGINT IDENTITY`، شناسهٔ درخواست، مدل و کلید، توکن‌ها، نرخ‌های زمان درخواست، وضعیت، تأخیر و زمان UTC را دارد. `CalculatedCost` چهار رقم اعشار و `ChargedCost` دو رقم اعشار دارد.
- **UsageLogs_ColdArchive** شناسهٔ همان لاگ را نگه می‌دارد و زمان آرشیو دارد. **RequestReceipts** با `(KeyID, RequestID)` یکتا است و شناسهٔ لاگ اولیه و اعداد همان پاسخ را حفظ می‌کند.
- **CreditTransactions** برداشت را با مبلغ منفی و شارژ را با مبلغ مثبت ثبت می‌کند. سند برداشت به رسید پایدار وصل است. یک ایندکس یکتای فیلترشده تنها یک سند برداشت برای هر درخواست پذیرفته‌شده مجاز می‌داند.
- **QuotaAlerts** مالکیت سازمان و پروژه را با FK ترکیبی کنترل می‌کند. یکتایی هشدارهای دوره‌ای با ایندکس فیلترشده اعمال می‌شود. **PricingAuditLogs** نرخ‌های قدیم و جدید هر مدل را ثبت می‌کند.

**تست دستی تکمیلی.** در `dbo.CreditTransactions > Keys`، رابطهٔ `FK_CreditTransactions_RequestReceipts` را بررسی کن. `dbo.UsageLogs_ColdArchive > Columns` را باز کن و وجود `UsageLogID` و `ArchivedAt` را ببین. منطق ثبت هشدار، کسر اعتبار و انتقال آرشیو در فازهای ۳ و ۴ روی همین جدول‌ها نوشته می‌شود. [ایندکس‌های فیلترشده در SQL Server](https://learn.microsoft.com/en-us/sql/relational-databases/indexes/create-filtered-indexes)

### تسک ۴ · معنی دادهٔ نمونه

فایل نمونه **۵ سازمان و تیم، ۱۰ پروژه، ۵ مدل، ۱۴ کلید و ۲۴۰ لاگ** می‌سازد. از لاگ‌ها **۱۵** ردیف قدیمی‌تر از ۹۰ روز و **۲۳** پاسخ ناموفق هستند. برای ۲۱۷ درخواست موفق، سند برداشت وجود دارد. با احتساب پنج شارژ افتتاحیه، گردش مالی **۲۲۲ ردیف** دارد. کلیدهای نمونه برای سناریوهای فعال، باطل، منقضی، نزدیک انقضا و راکد ساخته می‌شوند.

آوند یک پروژه به نام «چت پشتیبانی» با سقف **۱٬۰۰۰ تومان** و مصرف ثبت‌شدهٔ **۶۰۰ تومان** دارد. ماندهٔ آغاز آزمون آوند **۵٬۰۰۰ تومان** است. بعداً یک درخواست ۲۵۰ تومانی روی همین سناریو می‌تواند مصرف را به ۸۵۰ و مانده را به ۴٬۷۵۰ برساند.

### تسک ۵ · معیار قبولی

`04-verify-data.sql` تعداد رکوردها، رابطهٔ لاگ و رسید، معادلهٔ مانده و نمونه‌های جهش و تساوی را بررسی می‌کند. در فایل `05-test-constraints.sql`، **۹ آزمون** پیش‌فرض‌ها و رد دادهٔ نامعتبر را بررسی می‌کنند. مواردی مثل ماندهٔ منفی و توکن منفی باید خطای `547` بدهند و مدل و هش تکراری باید خطای `2601` بدهند. کد مورد انتظار و کد مشاهده‌شده در خروجی کنار هم دیده می‌شوند. تراکنش این فایل با `ROLLBACK` پایان می‌یابد. شناسه‌های `IDENTITY` ممکن است به‌خاطر درج آزمایشی فاصله پیدا کنند.

برای آخرین بررسی، فایل ۰۴ را یک بار بعد از فایل ۰۵ هم اجرا کن. همهٔ ردیف‌های گزارش باید دوباره `PASS` باشند.
