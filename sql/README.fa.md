# راهنمای اسکریپت‌های SQL پروژه

اسکریپت‌های دمو در `sql/phase-N` و مهاجرت‌های افزایشی NextGen در `sql/nextgen` نگهداری می‌شوند. راهنمای هر فاز ترتیب نصب، آزمون و نتیجهٔ مورد انتظار در SSMS را مشخص می‌کند. فازهای ۲ تا ۴ روی `TarazDemo` اجرا می‌شوند. `api-init` رویه‌های کلید، دسترسی Go، قراردادهای ماژول‌ها و مهاجرت‌های NextGen را به ترتیب نصب می‌کند.

| فاز | محتوا |
|---|---|
| **۲. مدل داده** | [ERD، ساخت جدول‌ها، دادهٔ نمونه و تست قیدها](phase-2/README.fa.md) |
| **۳. هستهٔ مالی و کلید** | [توابع، تریگرها، رویه‌ها و تست‌های دستی](phase-3/README.fa.md) |
| **۴. تحلیل و نگهداری** | [گزارش‌ها، ایندکس‌ها، آرشیو، snapshot و بازیابی](phase-4/README.fa.md) |
| **۶. اتصال برنامه** | [حساب محدود Go، راه‌اندازی Docker و تست دستی Excel و PDF](phase-6/README.fa.md) |
| **۷. آزمون نهایی و دفاع** | [محیط تمیز، تطبیق SQL، سنجش بار و مراحل ارائه](phase-7/README.fa.md) |

## NextGen · ترتیب مهاجرت و مالکیت

| فایل | مسئولیت |
| --- | --- |
| [`01-module-contracts.sql`](nextgen/01-module-contracts.sql) | قراردادهای ماژول و سازگاری `dbo` |
| [`02-platform-foundation.sql`](nextgen/02-platform-foundation.sql) | مستأجر، عضویت، نشست SQL، RBAC، کلید و مجوز محصول |
| [`03-financial-core.sql`](nextgen/03-financial-core.sql) | قیمت نسخه‌دار، عملیات، رزرو، رسید، دفتر دوطرفه و تطبیق آزمایشی |
| [`04-infrastructure.sql`](nextgen/04-infrastructure.sql) | outbox، inbox، worker و زمان‌بندی بازیابی |
| [`tests/`](nextgen/tests/) | تست قرارداد، دسترسی، مالی و زیرساخت در دیتابیس جدا |

[معماری و مدل داده](../docs/NEXTGEN-PHASE-0.fa.md) · [راهنمای اجرای محلی و آزمون](../README.fa.md)
