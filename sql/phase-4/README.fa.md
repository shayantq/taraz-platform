# فاز ۴ · تحلیل مصرف و نگهداری دیتابیس

این فاز گزارش‌های مصرف و هزینه، ایندکس‌ها، انتقال لاگ به آرشیو، snapshot خطاها و آزمون بازیابی را اضافه می‌کند. فایل‌ها برای اجرای دستی در SSMS روی کانتینر SQL Server آماده‌اند. به `127.0.0.1,14333` وصل شو، هر فایل را در تب تازه باز کن و با `F5` کل فایل را اجرا کن. اگر قبلاً فایل را باز کرده‌ای، نسخهٔ فعلی آن را از دیسک باز کن. [راهنمای اتصال SSMS](../../README.fa.md)

## ترتیب اجرا و تست دستی

| تسک | فایل‌ها به ترتیب | نتیجهٔ مورد انتظار |
|---|---|---|
| **۰. تأیید فاز ۳** | [00-check-phase-3.sql](00-check-phase-3.sql) | دیتابیس `TarazDemo` و همهٔ سطرهای `Result = PASS`. این مرحله جدول‌ها، رویه‌های مالی، تریگرها و ساعت UTC را بررسی می‌کند. |
| **۱. گزارش‌ها** | [01-reporting.sql](01-reporting.sql) و بعد [تست گزارش‌ها](tests/01-check-reporting.sql) | ده ردیف `PASS` برای گزارش پروژه، سلامت مدل، گردش اعتبار، رتبه و سهم مدل، تشخیص جهش و کلید راکد. |
| **۲. ایندکس‌ها** | [02-indexes.sql](02-indexes.sql)، [تست چهار ایندکس](tests/02-check-indexes.sql) و [مقایسهٔ طرح اجرا](tests/02-compare-index-plans.sql) | متادیتای هر چهار ایندکس `PASS` شود. آزمایش مقایسه هم برای هر دو کوئری `PASS` بدهد. |
| **۳. آرشیو** | [03-archive.sql](03-archive.sql) و بعد [تست آرشیو](tests/03-check-archive.sql) | به‌ترتیب `MovedCount = 1, 1, 0` و سپس `Replayed = 1` و نتیجهٔ `PASS`. |
| **۴. snapshot فصلی خطاها** | [04-quarterly-error-snapshot.sql](04-quarterly-error-snapshot.sql) و [تست snapshot](tests/04-check-error-snapshot.sql) | بار اول `CREATED`، بار دوم `EXISTS` و در تست `PASS` برای محدودهٔ تاریخ، وضعیت خطا و شناسه‌های یکتا. |
| **۵. بکاپ و بازیابی** | [05-backup-restore-rehearsal.sql](05-backup-restore-rehearsal.sql) | دو خروجی `PASS` برای نبود شارژ شاهد بعد از FULL و مشاهدهٔ آن بعد از DIFFERENTIAL. مبلغ کیف پول و شارژ ماهانه هر دو `37.50` و شمار سند شاهد `1` است. |

اگر در تسکی خطا دیدی، شماره و متن خطا را از تب **Messages** بردار و همان تسک را بررسی کن. اعداد گزارش با داده‌های SQL Server تغییر می‌کنند. تست‌های کنترل‌شده مقادیر مرجع ثابت دارند.

## تسک ۱ · گزارش‌ها و محدودهٔ تاریخ

- `dbo.vw_UsageHistory` لاگ فعال و سرد را با `UNION ALL` ارائه می‌کند. `IsArchived` محل نگهداری ردیف را نشان می‌دهد.
- `dbo.vw_OrgHierarchySpend` هزینهٔ مستقیم سازمان و هزینهٔ تلفیقی با فرزندان را جدا نشان می‌دهد. ماه جاری میلادی بر اساس ساعت تهران است.
- `dbo.vw_ModelHealthSummary` تعداد درخواست، تعداد خطا، نرخ خطا و متوسط تأخیر را از کل تاریخچه محاسبه می‌کند. مدلی که هنوز هیچ درخواستی ندارد با `NoData` دیده می‌شود.
- `dbo.vw_MonthlyCreditFlow` شارژ و برداشت را جداگانه به تفکیک سازمان و ماه جمع می‌زند.

همهٔ بازه‌های ورودی گزارش به‌صورت `[شروع، پایان)` و با زمان UTC هستند. `fn_GetProjectSpendRanks` برای هر سازمان رتبه می‌دهد و `fn_GetModelCostShares` سهم و رتبهٔ مدل‌ها را با Window Function محاسبه می‌کند. برای سهم مدل، `OrgID = NULL` دامنهٔ کل سامانه است. `fn_FindSpendSpikes` مبلغ امروز را با روزهای دارای سابقه در ۳۰ روز کامل قبلی تهران با `ALL` می‌سنجد. تساوی جهش محسوب نمی‌شود. `fn_FindIdleKeys` نبود درخواست در ۳۰ روز را با `NOT EXISTS` بررسی می‌کند و برای کلید تازه علامت بررسی را جدا می‌دهد.

برای دیدن گزارش پروژهٔ نمونه، بعد از نصب کوئری زیر را اجرا کن.

```sql
USE [TarazDemo];
GO
DECLARE @ProjectID int = (
    SELECT p.ProjectID
    FROM dbo.Projects AS p
    INNER JOIN dbo.Organizations AS o ON o.OrgID = p.OrgID
    WHERE o.Email = N'phase2-avand@taraz.test' AND p.ProjectName = N'چت پشتیبانی'
);
SELECT *
FROM dbo.fn_GetProjectUsageReport(@ProjectID, '2026-01-01T00:00:00', SYSUTCDATETIME());
```

اگر زنجیرهٔ سازمان‌ها از پیش‌فرض ۱۰۰ سطح SQL Server بیشتر شد، در گزارش مدیریتی از `OPTION (MAXRECURSION 0)` روی SELECT بیرونی استفاده کن. مسیر اجداد در نما برای توقف روی تکرار یک شناسه بررسی می‌شود. [مستندات CTE بازگشتی](https://learn.microsoft.com/en-us/sql/t-sql/queries/recursive-common-table-expression-transact-sql)

## تسک ۲ · اندازه‌گیری ایندکس در SSMS

دو ایندکس یکتای `KeyHash` و `ModelCode` در فاز ۲ نصب شده‌اند. دو ایندکس این فاز ترتیب کلید و تاریخ را برای گزارش مصرف، و ترتیب مدل و کد وضعیت را برای بررسی خطا پوشش می‌دهند. ستون‌های `ChargedCost` و `LatencyMs` برای پوشش کوئری‌های نمونه به ایندکس مرتبط اضافه شده‌اند.

فایل مقایسه را در SSMS اجرا کن. اسکریپت هر دو کوئری را روی ۱۰۰٬۰۰۰ ردیف موقت یکسان، قبل و بعد از ساخت ایندکس، اجرا می‌کند. در **Results** باید برای کوئری کلید و تاریخ **۲۰ ردیف** و برای مدل و خطا **۷۵ ردیف** در هر دو ستون قبل و بعد ببینی. در **Messages**، `logical reads` را زیر برچسب‌های BEFORE و AFTER یادداشت کن. در **Results**، طرح XML را باز کن و نوع Scan یا Seek، نام ایندکس و تعداد ردیف‌های خوانده‌شده را بررسی کن. [طراحی ایندکس SQL Server](https://learn.microsoft.com/en-us/sql/relational-databases/sql-server-index-design-guide) · [STATISTICS IO](https://learn.microsoft.com/en-us/sql/t-sql/statements/set-statistics-io-transact-sql)

## تسک ۳ · انتقال دسته‌ای به آرشیو

رویهٔ `sp_ArchiveOldUsageLogs` هر بار حداکثر ۱٬۰۰۰ ردیف قدیمی‌تر از ۹۰ روز را منتقل می‌کند. درج در آرشیو با `NOT EXISTS` انجام می‌شود. قبل از حذف ردیف فعال، رویه و تریگر فاز ۳ یکسان بودن نسخهٔ سرد را بررسی می‌کنند. رویه در یک تراکنش و با هویت محدود `ArchiveExecutor` اجرا می‌شود. نقش `UsageArchiveOperator` مجوز اجرای رویه را دارد.

تست از یک کلید مجزا استفاده می‌کند و بعد از انتقال، **۳ درخواست، ۳۰ تومان هزینه، ۴ سند مالی و ماندهٔ ۷۰ تومانی** را تطبیق می‌دهد. ردیف‌های این آزمون با ایمیل `phase4-archive-…@taraz.test` قابل شناسایی‌اند. برای انتقال واقعی ردیف‌های واجد شرایط پروژه، پس از قبولی تست روی `TarazDemo` دستور زیر را دستی اجرا کن. اگر `MovedCount` مثبت بود، برای دستهٔ بعد دوباره اجرا کن. `MovedCount = 0` یعنی ردیف واجدشرایط دیگری برای این اجرا پیدا نشده است.

```sql
USE [TarazDemo];
GO
EXEC dbo.sp_ArchiveOldUsageLogs @BatchSize = 500;
```

در خطای پیش‌نیاز `52035`، جدول **Results** اسم آبجکت و مسیر نصب را کنار `MISSING` نشان می‌دهد. فایل نصب همان ردیف را در اتصال `tcp:127.0.0.1,14333` اجرا کن. فایل نصب آرشیو در پایان وجود `dbo.sp_ArchiveOldUsageLogs` را با `PASS` بررسی می‌کند.

در نسخهٔ اصلاح‌شدهٔ تست، پس از رد عمدی ردیف ناسازگار توسط تریگر، اول `ROLLBACK` و بعد `REVERT` اجرا می‌شود. اگر تب SSMS هنوز روی خطای `3930` نسخهٔ قبلی است، فایل تست را در یک اتصال تازه باز کن.

اگر در پیش‌نیازهای تست هر سه آبجکت `MISSING` هستند، ستون `DatabaseUser` را بررسی کن. در تبی که با هویت محدود `ArchiveExecutor` مانده، این آبجکت‌ها دیده نمی‌شوند. برای بررسی، در **Connect > Database Engine** اتصال تازه‌ای با `sa` به `tcp:127.0.0.1,14333` باز کن و روی `TarazDemo` مقدار `SELECT USER_NAME()` را بخوان. باید `dbo` باشد. [دسترسی به متادیتا در SQL Server](https://learn.microsoft.com/en-us/sql/relational-databases/security/metadata-visibility-configuration)

تطبیق گزارش در تست، پیش و پس از commit انتقال انجام می‌شود. گزارش چندخواندنی که هم‌زمان با نگهداری اجرا می‌شود، برای دیدن یک تصویر سازگار به سطح جداسازی مناسب نیاز دارد. [قفل‌گذاری و Snapshot Isolation](https://learn.microsoft.com/en-us/sql/relational-databases/sql-server-transaction-locking-and-row-versioning-guide)

## تسک ۴ · snapshot خطاها

فایل ۰۴ خطاهای `StatusCode >= 400` سه‌ماههٔ چهارم ۲۰۲۶ را با `SELECT INTO` از تاریخچه به یک جدول تحلیلی ثابت می‌برد. فصل بر اساس ساعت تهران محاسبه می‌شود. جدول، داده‌های موجود در زمان نخستین ساخت را ثبت می‌کند. برای تست دستی در Object Explorer روی **Tables** گزینهٔ Refresh را بزن و جدول `dbo.UsageErrorSnapshot_2026Q4` را پیدا کن. سپس فایل را دوباره اجرا کن و تعداد ردیف را با خروجی نخست مقایسه کن. [SELECT INTO](https://learn.microsoft.com/en-us/sql/t-sql/queries/select-into-clause-transact-sql)

## تسک ۵ · زنجیرهٔ بکاپ و بازیابی

فایل ۰۵ بکاپ کامل پایه می‌گیرد، یک شارژ آزمایشی ۳۷٫۵۰ تومانی ثبت می‌کند و سپس بکاپ تفاضلی می‌گیرد. فایل‌ها با نام یکتا در `/var/opt/mssql/data` داخل volume SQL Server قرار می‌گیرند. بازیابی روی دیتابیس مستقل و فایل‌های جدا انجام می‌شود. نام دیتابیس و دو مسیر بکاپ از خروجی SSMS قابل برداشتن‌اند.

بعد از مشاهدهٔ نتیجه، در Object Explorer روی **Databases** گزینهٔ Refresh را بزن. دیتابیس بازیابی‌شده با پیشوند `TarazDemo_P4_` دیده می‌شود. مسیرهای `.bak` در محیط لینوکسی کانتینرند. برای یک نسخهٔ پشتیبان مستقل از volume، فایل‌ها را از کانتینر به فضای جدا منتقل کن. [بکاپ تفاضلی](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/differential-backups-sql-server) · [بازیابی با مسیر فایل‌های جدا](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/restore-a-database-to-a-new-location-sql-server)

## نتیجهٔ اجرای تست روی Docker

در اجرای ۲۷ نوامبر ۲۰۲۶، پیش‌نیازها، هر ۱۰ تست گزارش‌ها، هر چهار ایندکس و تست آرشیو `PASS` شدند. تست آرشیو دو انتقال یک‌ردیفی و یک تلاش بدون انتقال داشت. مبلغ کل ۳۰ تومان، شمار سندهای مالی ۴ و ماندهٔ ۷۰ تومانی آزمون تطبیق داشتند. رسید درخواست قدیمی با `Replayed = 1` بازخوانی شد.

در آزمایش ۱۰۰ هزار ردیفی، `logical reads` برای کوئری کلید و تاریخ از ۵۸۵ به ۳ و برای مدل و وضعیت از ۵۸۵ به ۲ رسید. تعداد و مقادیر خروجی قبل و بعد تطبیق داشتند.
