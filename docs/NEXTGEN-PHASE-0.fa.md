# معماری و قراردادهای تراز · پایان فاز صفر

**دامنهٔ انتشار** — زیربنای Gateway و هستهٔ مالی V2 برای دموی محلی. فازهای ۰٫۷ و ۰٫۸ در همین دامنه پذیرفته شدند و ۰٫۹ آزمون و سخت‌سازی محلی را تکمیل کرد. برداشت واقعی، اتصال ارائه‌دهنده و آمادگی تجاری هنوز تأیید نشده‌اند. [شواهد و تصمیم‌های مالک](../PHASE_0_TRACKER.md)

## ۱. معماری اجرا و مالکیت

تراز یک مونولیت ماژولار در Go است. React/TypeScript از قرارداد HTTP استفاده می‌کند و `main.go` وابستگی‌های ماژول‌ها و workerها را متصل می‌کند. کنترل‌های مالی و مجوز منبع در SQL Server اعمال می‌شوند. مسیر قدیمی `/api/v1` برای دمو حفظ شده و `/api/v2` زیربنای مستأجری و مالی را عرضه می‌کند.

```mermaid
flowchart TD
  Browser["مرورگر · کنسول فارسی RTL / LTR"] --> Web["Nginx · فایل‌های Vite و پروکسی API"]
  Web --> Http["آداپتر HTTP · نشست، دامنه، اعتبارسنجی، Trace"]
  Http --> Org["سازمان، هویت و مجوز"]
  Http --> Use["قراردادهای مالی، مدل و سنجش"]
  Http --> Read["گزارش و ممیزی"]
  Org --> DB[("SQL Server · مرجع داده و تراکنش")]
  Use --> DB
  Read --> DB
  DB --> Outbox["رویداد پایدار در تراکنش"]
  Outbox --> Worker["worker · دریافت اجاره، پردازش و تکرار محدود"]
  Worker --> Projection["نمای مشتق‌شدهٔ هزینهٔ تسویه‌شده"]
  Projection --> DB
  Recovery["worker بازیابی · زمان‌بندی مشترک در SQL"] --> DB
  Http --> Export["خروجی Excel و PDF دمو"]
```

قراردادهای Go در `backend/internal/httpapi/ports.go` و اتصال آن‌ها در `backend/main.go` هستند. `backend/modules_test.go` وابستگی مجاز بسته‌ها را بررسی می‌کند. بسته‌های دامنه از HTTP مستقل‌اند. SQL از مالکیت schema و رویهٔ مجاز برای تغییر داده استفاده می‌کند. تراکنش مالی محلی به مالکیت چند ماژول SQL متصل است و جداکردن سرویس مالی مستقل به بازطراحی این مرز نیاز دارد.

| ماژول | مالکیت و وضعیت فعلی |
| --- | --- |
| `core` | شناسه، اعتبارسنجی، Trace، اتصال و سلامت SQL و اجرای worker. `backend/internal/core` و `core.DemoContract`/`core.PlatformContract` |
| `org` | مستأجر، انتساب صریح سازمان، تیم و قرارداد پروژه. `internal/org` و `org.*` |
| `iam` | کاربر، عضویت، نشست SQL، نقش و کلید دارای Scope. `internal/iam` و `iam.*` |
| `access` | اشتراک Gateway، پرچم‌ها و مجوز عملیات جاری. `internal/access` و `access.*` |
| `audit` | ثبت رخدادهای هویت، دسترسی و عملیات حساس. `internal/audit` و `audit.SecurityEvents` |
| `models` | کاتالوگ مدل در `models.Catalog` روی دادهٔ فعلی `dbo.AIModels`. آداپتر ارائه‌دهنده در آینده |
| `price` | نرخ ورودی/خروجی، تاریخچهٔ دمو و تعرفهٔ نسخه‌دار V2. `internal/price` و `price.*` |
| `meter` | اعتبارسنجی مقادیر، سقف واحد و مدرک مصرف آزمایشی. `internal/meter` و `meter.*` |
| `funds` | حساب سازمان، سقف، رزرو، رسید و دفتر دوطرفهٔ V2. `internal/funds` و `funds.*` |
| `recon` | تطبیق مالی و ارجاع اختلاف در `recon.*`. اجرای تطبیق از API مالی |
| `read` | نماها، گزارش‌های دمو، خروجی و projection هزینه. `internal/read` و `read.*` |
| `notify` | هشدار سهمیهٔ دمو و علامت‌گذاری مجاز. `internal/notify` و `notify.*` |
| `ops` | schema زیرساختی تحویل outbox، inbox، بازپخش مجاز و زمان‌بندی بازیابی |
| `policy`، `route`، `run` | مرزهای طراحی‌شده برای سیاست، مسیریابی و اجرای واقعی AI. پیاده‌سازی محصول کامل در مراحل بعد |

از نظر محصول، `gateway` تنها محصول دارای entitlement و مسیر آزمایشی فعلی است. AI FinOps، Observability، Smart Router، Monetization، Agent Control، Workspace، Governance & Security و Enterprise Control Plane در نقشهٔ توسعه قرار دارند. جداسازی مستقل تجاری این محصولات بخشی از طراحی است.

در فرانت، `src/app` پوسته و مسیرها، `src/features/<module>` صفحه‌ها، `src/api` قرارداد و آداپتر، و `src/shared/ui` اجزا و توکن‌های طراحی را نگه می‌دارند. منو و کش داده به شناسهٔ کاربر، مستأجر، سازمان، نقش و مجوز متصل‌اند. صفحات مالی فعلی کنسول همچنان از مسیرهای گزارش/دموی v1 استفاده می‌کنند. API مالی V2 مسیر مستقلی برای آزمون مالی دارد و اتصال کامل تجربهٔ Gateway به آن در کار بعدی است.

## ۲. SQL Server و مرز داده

| گروه | داده و روابط کلیدی |
| --- | --- |
| سازگاری دمو (`dbo`) | Organizations → Projects → APIKeys → UsageLogs/ColdArchive. AIModels و PricingAuditLogs برای نرخ؛ CreditTransactions، RequestReceipts و QuotaAlerts برای دفتر و هشدار دمو |
| `org` و `iam` | `Tenants` و `TenantOrganizations` مالکیت یکتای سازمان را مدل می‌کنند. `OrganizationMembers` نقش مستقل هر کاربر در هر سازمان را دارد. `Teams` و `TeamMembers` به همان سازمان محدودند. `Users`، `Sessions` و `LoginAttempts` هویت و نشست را نگه می‌دارند |
| `access` و `audit` | `Products`، `Entitlements`، `FeatureFlags` و `RolePermissions` برای مجوز؛ `GatewayKeys` متادیتای Scope کلید را به مستأجر/سازمان متصل می‌کند. `SecurityEvents` رویداد امنیتی را ثبت می‌کند |
| `funds` و `price` | `Payers` به انتساب مستأجر/سازمان وابسته است. `ProjectCaps` سقف، `Operations` قصد یکتا و رزرو، `Tariffs` و `UnitRates` نسخهٔ نرخ و `Receipts` نتیجهٔ قطعی را نگه می‌دارند. `Journals` و `Lines` دفتر دوطرفه و `Actions` فرمان‌های مالی را ثبت می‌کنند |
| `meter` و `recon` | `Bounds` سقف مصرف هر عملیات؛ `Evidence` شناسهٔ مدرک/تلاش؛ `Quantities` مقدار واحد؛ `Exceptions` تعارض یا نتیجهٔ ارجاع‌شده |
| `ops` و `read` | `funds.Outbox` رویداد اتمیک با تغییر مالی، `ops.Inbox` یکتایی مصرف‌کننده، `read.SettledCosts` projection تسویه، `ops.OutboxReplays` سابقهٔ بازپخش و `ops.RecoverySchedule` اجارهٔ بازیابی |

```mermaid
flowchart LR
  Tenant["مستأجر"] -->|"انتساب یکتا"| Org["سازمان و کیف پول"]
  User["کاربر"] --> Member["عضویت و نقش صریح"]
  Org --> Member
  Member --> Team["عضویت تیم"]
  Org --> Project["پروژه و سقف"]
  Project --> Key["کلید مجاز Gateway"]
  Org --> Payer["funds.Payers · ماندهٔ ثبت‌شده"]
  Key --> Operation["funds.Operations · رزرو و قصد"]
  Payer --> Operation
  Tariff["price.Tariffs / UnitRates · نسخهٔ قیمت"] --> Operation
  Operation --> Evidence["meter.Bounds / Evidence / Quantities"]
  Evidence --> Receipt["funds.Receipts · نتیجهٔ قطعی"]
  Receipt --> Journal["funds.Journals / Lines · دو طرف سند"]
  Payer --> Journal
  Operation --> Outbox["funds.Outbox"]
  Journal --> Outbox
  Outbox --> Inbox["ops.Inbox / read.SettledCosts"]
```

مهاجرت‌ها افزایشی هستند. `api-init` به ترتیب قراردادهای فاز ۳، نقش فاز ۶ و `sql/nextgen/01-module-contracts.sql`، `02-platform-foundation.sql`، `03-financial-core.sql` و `04-infrastructure.sql` را نصب می‌کند. جدول‌های قبلی و قرارداد دمو باقی می‌مانند. هستهٔ V2 برای سازمان منتسب در اولین عملیات، snapshot مانده و سقف قدیمی را به سند افتتاحیهٔ مستقل می‌برد. همگام‌سازی خودکار ماندهٔ V2 با `dbo.Organizations` وجود ندارد. انتساب سازمان قدیمی با تخلیهٔ عملیات دمو و بررسی مانده انجام شود. برای ارتقا از نسخهٔ قبلی، پشتیبان معتبر و آزمون بازیابی روی کپی داده لازم است. [ترتیب نصب](../docker/sql/initialize-api.sh)

## ۳. قرارداد دسترسی و HTTP

نشست از `POST /api/v1/sessions` با ایمیل و رمز، و کوکی HttpOnly با ۴ ساعت اعتبار صادر می‌شود. `GET /api/v1/sessions/current` دامنه و مجوز فعلی را برمی‌گرداند و `DELETE` همان مسیر نشست را ابطال می‌کند. در درخواست‌های مستأجر، کوکی نشست همراه `X-Taraz-Organization` شامل شناسهٔ سازمان جاری فرستاده می‌شود. سرور عضویت را از نشست معتبر SQL استخراج می‌کند. مقدار Header برای اثبات انتخاب سازگار است. تغییر سازمان نشست را می‌چرخاند.

| مسیر | کاربرد |
| --- | --- |
| `GET /api/v2/session/scopes`، `POST /api/v2/session/scope` | سازمان‌های عضویت کاربر؛ تغییر دامنه با `{ "organizationId": "<id>" }` |
| `POST /api/v2/platform/users`، `/platform/tenants` | اپراتور راه‌اندازی، ایجاد کاربر با `email,name,password` و مستأجر با `name` |
| `POST /api/v2/platform/tenants/{tenantId}/organizations` | انتساب صریح سازمان با `organizationId` |
| `POST /api/v2/platform/tenants/{tenantId}/gateway` | اشتراک با `enabled,keysEnabled,invokeEnabled,validUntil` |
| `POST /api/v2/platform/organizations/{orgId}/members` | انتساب نقش توسط اپراتور با `email,role,active` |
| `GET /api/v2/organization/access`، `POST /api/v2/organization/members`، `/organization/teams`، `/organization/teams/{teamId}/members` | مدیریت محدود سازمان جاری و اعضا/تیم؛ نقش مدیر لازم است |
| `GET /api/v2/organization/audit` | ممیزی محدود سازمان جاری |
| `POST /api/v1/projects/{projectId}/keys`، `POST /api/v1/keys/{keyId}/rotate` یا `/revoke` | صدور، چرخش و ابطال کلید؛ کلید کامل فقط در پاسخ صدور/چرخش |
| `POST /api/v2/gateway/access-check` | آزمون مجوز با Bearer key و JSON دارای `scope`؛ تماس بیرونی یا ثبت مصرف ندارد |
| `/api/v1/dashboard/*`، `/api/v1/organizations/*`، `/api/v1/projects/*`، `/api/v1/models/*`، `/api/v1/reports/*` | دادهٔ کنسول و گزارش‌های محدودشده؛ عملیات اپراتور دمو و گزارش‌های سراسری جدا هستند |

کد دقیق مسیرها و payload در [`http.go`](../backend/internal/httpapi/http.go)، [`platform.go`](../backend/internal/httpapi/platform.go) و [`financial.go`](../backend/internal/httpapi/financial.go) موجود است. خطاها ساختار `error.code`، `message`، `retryable` و در صورت وجود `requestId` و `traceId` دارند. HTTP 401 برای نشست یا کلید نامعتبر، 403 برای مجوز، 404 برای منبع ناموجود در مسیر مجاز، 409 برای تعارض، 429 برای محدودیت نرخ و 503 برای عدم دسترسی سرویس استفاده می‌شود.

### قرارداد مالی V2 (فقط شبیه‌سازی)

تمام مسیرها زیر `/api/v2/financial` هستند. JSON مبلغ و شناسه‌های بزرگ را به‌صورت رشته برمی‌گرداند. فرمان‌های نوشتن به `Idempotency-Key` از نوع UUID نیاز دارند. از یک شناسه برای همان قصد استفاده کنید.

| روش و مسیر | ورودی و مجوز |
| --- | --- |
| `POST /simulations` | توسعه‌دهندهٔ مجاز Gateway، کوکی، سازمان، Bearer کلید دارای `gateway:invoke` و UUID. بدنه `modelCode,promptTokens,completionTokens,scenario` |
| `GET /operations/{requestId}` | مالک عملیات با نقش توسعه‌دهنده یا مسئول مالی همان سازمان. بدون نیاز به کلید خام |
| `GET /reconciliation` | مسئول مالی همان سازمان. پاسخ `asOf,held,posted,issues,referrals` |
| `POST /changes/cap` | مدیر دارای مجوز صریح مالی و UUID. `amount` رشتهٔ اعشاری، `projectId` اختیاری برای سقف پروژه؛ بدون آن سقف سازمان |
| `POST /changes/refund` | مدیر دارای مجوز صریح `refund`. `requestId,amount`؛ ثبت اعتبار جبرانی آزمایشی برای تسویهٔ مجاز |
| `POST /changes/propose` و `/changes/approve` | مدیر دارای مجوز صریح مربوط. `requestId,amount` و برای تأیید `referenceId` شناسهٔ فرمان پیشنهاد. عامل تأیید مستقل از پیشنهاددهنده است |

نمونهٔ بدنهٔ شبیه‌سازی با مدل نمونه. شناسهٔ درخواست در Header قرار می‌گیرد.

```json
{
  "modelCode": "gpt-demo-mini",
  "promptTokens": 1500,
  "completionTokens": 250,
  "scenario": "success"
}
```

سناریوهای ثابت `success`، `partial`، `failure`، `held`، `unknown` و `overage` هستند. تعداد توکن ورودی و خروجی هرکدام از صفر تا یک میلیون اعتبارسنجی می‌شوند. پاسخ عملیات شامل `requestId,state,projectId,tariffVersion,periodStart,currency,reserved,replayed` و پس از قطعیت، `charged,balanceAfter,refunded,reason,recordedAt` است. در حالت در انتظار `Held/Dispatching/Unknown/Review`، HTTP 202 و `Location` مسیر بازیابی صادر می‌شود. در حالت نهایی `Settled/Released` پاسخ 200 است. فرمان‌های مالی نتیجهٔ `commandId,replayed` می‌دهند. UUID و قصد متفاوت برای همان سازمان به تعارض منجر می‌شود. گزارش مالی V2 جایگزین مستقیم دفتر/گزارش قدیمی نشده است.

## ۴. سیاست مالی آزمایشی و جریان ثبت

واحد ثبت فعلی `TOMAN` با دو رقم اعشار و نرخ نسخه‌دار چهار رقم اعشار به‌ازای هزار توکن است. دوره، ماه میلادی به وقت تهران در لحظهٔ پذیرش است. رزرو با گردکردن رو به بالا تا دو رقم اعشار محاسبه می‌شود، تسویه بر اساس مدرک قطعی مصرف و `ROUND(...,2)` است. نرخ ثبت‌شدهٔ نسخه در زمان پذیرش برای همان عملیات ثابت می‌ماند. سیاست ارز و گردکردن تجاری در Q1 باز است.

ماندهٔ قابل‌مصرف از `Posted - SUM(Held)` محاسبه می‌شود. سقف ماهانه سازمان و پروژه جمع هزینهٔ قطعی و رزروهای فعال مربوط به همان دوره را در نظر می‌گیرد. تغییر سقف پایین‌تر از تعهد موجود رد می‌شود. `sp_getapplock` قفل تراکنشی حساب سازمان را اعمال می‌کند و روال‌های اصلی با تراکنش سریال‌پذیر و قیدهای یکتا رقابت را کنترل می‌کنند.

```mermaid
stateDiagram-v2
  state "رزرو اتمیک" as Held
  state "ثبت حق اجرا" as Dispatching
  state "نتیجهٔ نامشخص؛ حفظ رزرو" as Unknown
  state "ارجاع اختلاف" as Review
  state "تسویه و رسید" as Settled
  state "آزادسازی و رسید صفر" as Released
  [*] --> Held: مجوز، قیمت، سهمیه و اعتبار
  Held --> Dispatching: ثبت تلاش
  Held --> Released: انقضای ارسال‌نشده
  Dispatching --> Settled: مصرف قطعی یا جزئی
  Dispatching --> Released: اثبات عدم مصرف
  Dispatching --> Unknown: نبود نتیجهٔ قطعی
  Dispatching --> Review: مدرک ناسازگار
  Unknown --> Settled: مدرک معتبر دیررس
  Unknown --> Released: مدرک عدم مصرف یا تأیید اصلاح
  Unknown --> Review: تناقض مدرک
  Review --> Released: تصویب اصلاح بدون مصرف
  Settled --> [*]
  Released --> [*]
```

ثبت رزرو، تلاش، مدرک و نتیجه در واحدهای تراکنشی مشخص انجام می‌شود. یک رزرو فعال قدرت خرج‌کردن را کم می‌کند. تسویه سند دو سطری `Wallet` و `Revenue` با جمع صفر و رسید یکتا ثبت می‌کند. افتتاحیه در طرف مقابل `Clearing` و استرداد به سند اصلی ارجاع دارد. استرداد بیش از مبلغ قطعی یا با فرمان تکراری متعارض رد می‌شود. استرداد همان دوره سهمیه را برمی‌گرداند و استرداد دورهٔ دیگر فقط اعتبار جبرانی است. رسید و ماندهٔ تاریخی آن برای پیگیری ثابت می‌ماند. تطبیق، ماندهٔ میانی دفتر، دوطرفه بودن سند، هزینه از نرخ نسخه، رزرو، مدرک، استرداد و سقف را بررسی می‌کند.

پذیرش درخواست `funds.RunDemo` به UUID و اثرانگشت قصد در سازمان متصل است. بازپخش همسان نتیجه را می‌خواند؛ فرمان‌های اصلاحی نیز شناسهٔ مستقل دارند. در صورت قطع پاسخ، ابتدا مسیر بازیابی را با UUID اصلی بررسی کنید. بازیابی نتیجهٔ نامشخص با ارسال مجدد کور یا ایجاد UUID تازه انجام نمی‌شود. نقش مجاز `TarazDemoAdapter` تنها برای مدرک شبیه‌سازی دیررس افزوده شده و مسیر HTTP ثبت آزاد مدرک وجود ندارد.

## ۵. امنیت و کنترل محصول

- نشست تصادفی با digest در SQL ذخیره می‌شود. Argon2id برای رمز عبور، هش SHA-256 برای کلیدهای تصادفی و نشست، و کنترل محدودیت تلاش ورود در سطح حساب/مبدأ استفاده می‌شوند. کلید خام بعد از صدور/چرخش دوباره از API قابل دریافت نیست. کوکی SameSite Strict/HttpOnly است؛ تنظیم Secure با `TARAZ_HTTPS=true` فعال می‌شود.
- عضویت صریح هر سازمان تعیین‌کنندهٔ دامنه است. والد دسترسی خودکار به فرزند ندارد. مدیر مدیریت اعضا/تیم و کلید، توسعه‌دهنده کلید و آزمون Gateway، مالی خواندن دفتر و تطبیق، و مشاهده‌گر خواندن مجاز دارد. برای فرمان مالی V2 مدیر باید grant صریح `funds.Permissions` داشته باشد که تنها توسط مالک دیتابیس دمو تنظیم می‌شود.
- entitlement فعال و feature flag مجوز صدور/اجرای Gateway را محدود می‌کنند. Scope کلید `gateway:invoke` یا `models:read` است. ابطال کلید حتی در شرایط غیرفعال بودن اشتراک برای نقش مجاز ممکن است.
- SQL عضویت جاری، مالکیت و مجوز را دوباره بررسی می‌کند. نقش `TarazAppRole` بر روی قراردادهای رویه‌ای و نماهای موردنیاز دسترسی دارد؛ اجرای مستقیم چند رویهٔ قدیمی مالی و نوشتن مستقیم پروژه/مدل/هشدار حذف شده‌اند. `TarazDemoAdapter` و `TarazOutboxReplay` نقش‌های جداگانه‌اند. اپراتور سراسری فقط برای اجرای محلی و راه‌اندازی موجود است و مسیرهای تغییر دادهٔ دمو برای سازمان منتسب محدود شده‌اند.
- Compose راز اپراتور را با فایل mount شده در کانتینر می‌خواند؛ رمز خام اپراتور در metadata متغیر محیط API قرار نمی‌گیرد. تنظیمات SQL با فایل رمز یا DSN قابل خواندن است. از ثبت رمز، Authorization، کوکی، فایل راز و خروجی خصوصی آزمون در Git و لاگ خودداری شود. [راهنمای گزارش امنیتی](../SECURITY.md)

## ۶. زیرساخت، سلامت و بازیابی

`backend/config.go` تنظیمات را یکجا بار می‌کند. Compose محلی web و SQL را فقط روی loopback منتشر می‌کند و API داخلی است. TLS معتبر، سیاست اسرار سازمانی و تفکیک credential‌ تجاری باید در محیط عرضه تکمیل شوند.

| بررسی | قرارداد عملیاتی |
| --- | --- |
| `GET /livez` روی API | زنده بودن فرایند، مستقل از SQL |
| `GET /readyz` یا `/healthz` روی API | آمادگی SQL و وجود قراردادها، 503 در عدم آمادگی. `/healthz` روی Nginx صرفاً سلامت وب را نشان می‌دهد |
| `GET /metrics` روی API | فقط peer محلی داخل کانتینر. شمارندهٔ وضعیت HTTP و وضعیت SQL، صف، عمر رویداد، Unknown، رزرو منقضی، خطاهای تطبیق و تأخیر projection |
| `X-Trace-ID` | شناسهٔ تولیدشده در سرور در HTTP؛ ارتباط رویداد مالی و لاگ JSON با همان Trace |

در Compose از `docker compose exec -T api /usr/local/bin/taraz-api healthcheck` و `docker compose exec -T api /usr/local/bin/taraz-api metrics` برای بررسی داخلی استفاده کنید. در محیط تست جدا، نام پروژه و فایل Compose همان اجرا را وارد کنید. بازهٔ graceful shutdown در Go تا ۶۰ ثانیه و `stop_grace_period` کانتینر ۶۵ ثانیه است. لاگ کانتینر چرخش محدود دارد.

**Outbox و پردازش:** SQL رویداد را در همان تراکنش عملیات می‌نویسد. worker هر ثانیه حداکثر ۱۶ رویداد را تلاش می‌کند. صف ترتیب هر عملیات و جریان فرمان‌های هر پرداخت‌کننده را با `SequenceNo` نگه می‌دارد. lease بیست‌ثانیه‌ای و `DeliveryVersion` پردازش worker قدیمی را محدود می‌کنند. مصرف رویداد با `ops.Inbox` و ثبت `read.SettledCosts` در یک تراکنش انجام می‌شود. پس از حداکثر پنج تلاش ناموفق یا منقضی، رویداد `DeadAt` می‌گیرد. بازپخش dead event با `ops.ReplayOutbox` صرفاً برای نقش مجاز با شناسهٔ درخواست پیگیری و Trace ثبت می‌شود. ترتیب جریان مانع عبور رویداد بعدی از رویداد تأییدنشده است. projection فعلی هزینهٔ ثبت‌شده در تسویه است؛ دفتر مرجع خالص استردادهاست.

**بازیابی:** worker مالی دوره‌ای `ops.RunFinancialRecovery` را از طریق اجارهٔ مشترک اجرا می‌کند. `Held` ارسال‌نشده پس از ۱۵ دقیقه آزاد می‌شود. `Dispatching` بدون نتیجه پس از یک دقیقه به `Unknown` می‌رود. `Unknown` پس از ۲۴ ساعت بدون نتیجه ارجاع و در `recon.Exceptions` ثبت می‌شود؛ رزرو تا نتیجهٔ معتبر یا تصمیم مجاز حفظ می‌شود. این زمان‌ها سیاست دموی محلی‌اند.

| رخداد | اقدام اپراتور مجاز |
| --- | --- |
| قطع SQL | لایهٔ API باید readiness ناموفق و متریک SQL صفر نشان دهد. وضعیت DB و اتصال را بررسی و سپس readiness و متریک را دوباره بخوانید؛ بعد از برگشت، صف و تطبیق بررسی شوند |
| نتیجهٔ درخواست نامعلوم | بازیابی از `GET /api/v2/financial/operations/{requestId}` با همان سازمان و UUID؛ در Unknown/Review به رکورد مدرک و ارجاع مراجعه شود |
| رویداد dead | در نقش مجاز علت خطا، ترتیب stream و سابقهٔ inbox را بررسی کنید. پس از رفع علت، `ops.ReplayOutbox` با شناسهٔ رویداد، ticket و Trace مجاز اجرا شود و `DeliveredAt` و projection بررسی شوند |
| مغایرت مالی | فرمان مالی تازه را برای دامنهٔ درگیر متوقف کنید، خروجی reconciliation و شناسه‌های سند/رسید را بررسی و اصلاح را فقط از مسیر مجاز با تأیید مستقل انجام دهید |
| بازگشت نسخه | تصاویر قبلی و نسخهٔ schema سازگار را در محیط جدا آزمایش کنید. بازگردانی دادهٔ مالی از پشتیبان، پس از تحلیل آثار و تطبیق انجام شود |

## ۷. اجرای محلی و شواهد پذیرش

راهنمای اجرای تازه، ارتقای دمو، تنظیمات راز و آزمون در [README فارسی](../README.fa.md) است. `sql/nextgen/tests/` و اسکریپت‌های HTTP قراردادهای SQL و HTTP را بازتولید می‌کنند. از دیتابیس ایزولهٔ `Test-Demo.ps1` برای آزمون‌هایی که داده ایجاد می‌کنند استفاده کنید.

| شواهد فاز ۰٫۹ · ۱۸ دسامبر ۲۰۲۶ | نتیجهٔ گزارش‌شده |
| --- | --- |
| `scripts/Test-Demo.ps1` پس از اصلاح رازِ اپراتور | رگرسیون HTTP و SQL، آزمون بار و تطبیق پس از بار موفق؛ در لاگ تطبیق دمو ۲۰ سازمان نمونه، ۰ اختلاف کیف پول، ۰ اختلاف لاگ و ۰ تکرار ثبت شد |
| `sql/nextgen/tests/03-financial-fixture.sql` تا `05-check-financial.sql` و `06-infrastructure-smoke.sql` | آزمون مالی و زیرساخت ایزوله، کنترل grant مستقیم، رقابت و صف موفق (طبق Tracker) |
| آزمون‌های مستقل ۰٫۹ | جداسازی، مجوز رسید، رزرو/تسویه/آزادسازی/استرداد هم‌زمان، Unknown، قطع SQL پیش و پس از رزرو، بازگشت worker/outbox بدون اثر تکراری موفق (طبق Tracker) |
| `scripts/Test-Demo.ps1 -LoginOnly` با راز پیش‌فرض و فایل صریح | ورود موفق و فقدان متغیر `DEMO_OPERATOR_PASSWORD` در metadata کانتینر API، طبق شواهد ۰٫۹ |

شواهد محلی در `artifacts/phase-7/` نگهداری می‌شوند و عمداً در مخزن قرار نمی‌گیرند. نمونهٔ اجرای کامل `taraz-phase7-0ea7a2e9165f`، آزمون‌های قطع و بازیابی در اجرای `taraz-phase7-de176747637d` و ورود فایل‌محور در `taraz-phase7-bbaa60efdd7f` و `taraz-phase7-48a2daa2b51d` ثبت شده‌اند. پذیرش و موانع با Tracker تطبیق داده شده‌اند. [اسکریپت آزمون](../scripts/Test-Demo.ps1) · [Tracker](../PHASE_0_TRACKER.md)

## ۸. محدودیت‌های باقی‌مانده

- پنجرهٔ دقیق میان commit رسید و رسیدن پاسخ HTTP به مشتری جداگانه آزموده نشده است. بازیابی پس از قطع SQL در نقاط ثبت رزرو آزموده شده است. مدرک مصرف واقعی، برداشت پول، استعلام ارائه‌دهنده، streaming، پرداخت، و SLA تجاری تأیید نشده‌اند.
- سیاست مبلغ و ارز، مالکیت پرداخت، بازیابی بعد از ابطال/تعلیق و زمان نگهداری، برش قطعی گزارش، حجم هدف و RPO/RTO، محاسبهٔ شکست/مصرف واقعی و اقامت محتوا مطابق Q1 تا Q6 برای عرضه باز هستند. تصمیم Q2 دربارهٔ عضویت و جداسازی و ترتیب Gateway تأیید شده است.
- حساب SQL مشترک و اپراتور سراسری دمو به تفکیک تجاری نیاز دارند. محدودیت مبدأ ورود پشت nginx ممکن است بین کاربران مشترک باشد. ثبت‌نام عمومی، بازیابی رمز و MFA در دامنهٔ فعلی نیستند. TLS معتبر، ایزوله‌کردن PDF، پشتیبان‌گیری و بازیابی عملیاتی تجاری، آزمون بار واقعی و سیاست نگهداری هنوز لازم‌اند.
- گزارش‌ها و UI فعلی بخشی از محاسبات دمو را در مرورگر انجام می‌دهند. یکپارچه‌سازی کامل مالی V2 با گزارش و کنسول، صفحه‌بندی سمت سرور و رفع یافته‌های تاریخی مبلغ/فرم که در Tracker باز مانده‌اند، در مراحل بعد قرار دارند. وضعیت پذیرش بازطراحی بصری کامل جدا از پذیرش مالی ۰٫۹ است.
- نتایج فوق مربوط به آزمون محلی هستند. وضعیت CI راه دور و بازبینی PR شاخهٔ انتشار جداگانه پس از Push بررسی می‌شوند.
