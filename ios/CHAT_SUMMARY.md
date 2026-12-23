# خلاصه کامل چت و تصمیمات فنی — Structura Trading

> [!NOTE]
> این فایل خلاصهٔ کامل پیشرفت، تصمیمات معماری، تست‌ها و گام‌های بعدی این گفت‌وگو است تا همراه با کد اپ در GitHub نگهداری شود. هیچ کلید یا توکن محرمانه‌ای در این فایل ثبت نشده است.

## ۱. وضعیت فعلی سرویس‌ها و معماری
- **کد اپ آیفون:** `ios/mobite x code app iphone/` — بیلد Xcode در آخرین بررسی با **۰ خطا و ۰ هشدار** موفق بود.
- **تست‌های سمت سرور ژورنال (`ForwardServer`):** اجرای `/opt/homebrew/bin/node --test ForwardServer/*.test.mjs` با **۳۰/۳۰ تست پاس** موفق بود.
- **سرور تحلیل و کندل (AI Studio):** `https://remix-remix-structura-6724.ai.studio`
  - **نکته مهم معماری:** پروژه **AI Studio** روی فضای ابری خودش فایل `server.ts` مستقل خودش را اجرا می‌کند و به فایل `server.ts` محلیِ داخل مک شما متصل نیست. هر تغییری در AI Studio فقط پس از زدن دکمه **Publish** روی دامنه عمومی فعال می‌شود.
- **سرور ژورنال فوروارد تست و اعلان‌ها (Supabase):** `https://mjrubxmysidzcmbvawys.supabase.co/functions/v1/forward-journal`
  - کد و تست‌های مربوطه در `ios/ForwardServer/cloud-journal.mjs`، `ios/ForwardServer/trade-evaluator.mjs` و `ios/supabase/functions/forward-journal/index.ts` نگهداری می‌شوند.
  - **نکته مهم دیپلوی:** پس از تغییرات جدید در `cloud-journal.mjs` و `trade-evaluator.mjs`، لازم است Edge Function با دستور `supabase functions deploy forward-journal --project-ref mjrubxmysidzcmbvawys --no-verify-jwt` روی Supabase دیپلوی شود.

## ۲. کارهای انجام‌شده در این گفت‌وگو

### الف) تب «اعلان‌ها»، گواه فوق‌فشرده، شمارندهٔ زندهٔ فیلترها و چارت جفت‌سیگنال
- اضافه شدن بخش **اعلان‌ها** در صفحه سیگنال‌ها (`ContentView.swift`) و اندپوینت `GET /api/forward/alerts` در `cloud-journal.mjs`.
- طراحی کامپوننت مشترک و فوق‌فشردهٔ `WitnessCompactBar` (فقط دو چیپ کوتاه در یک ردیف) برای جایگزینی باکس‌های پرمتن گواه در هر دو صفحهٔ `SignalDetailSheet` و `TelegramAlertDetailSheet`، و جمع‌کردن نشانگرهای گواه داخل کارت لیست (`SignalCardRow`) در یک ردیف.
- جایگزینی کنترل فیلتر بالای لیست با ۵ تب هم‌ردیف همراه با **عدد ریز و زندهٔ تعداد** روبه‌روی هر فیلتر (`اعلان‌ها`، `در انتظار`، `تأیید شده`، `رد شده`، `همه`) با شمارش خودکار روی جست‌وجو، فیلتر بازار، تصمیم‌ها و همگام‌سازی ۳۰ ثانیه‌ای اعلان‌ها.
- بهبود `PairedSignalChartSheet` برای پذیرش هندسه `waiting_ote` در صورت ارسال از سرور، افزودن نوار انتخاب تایم‌فریم با نقطه سبز سیگنال‌های فعال و برچسب دقیق وضعیت `pendingOte`.

### ب) جابه‌جایی عمودی و افقی روی خود کندل‌ها (TradingView-Style 2D Pan) در همهٔ چارت‌ها
- در `LiveChartView.swift` (`CandleChartCanvas`): اضافه شدن `priceOffset`، استفاده از `.highPriorityGesture` و حذف مسدودکنندهٔ درگ عمودی (`drawingContext != nil`) تا کشیدن انگشت روی خود کندل‌ها به بالا و پایین (هم‌زمان با چپ و راست) در **تمامی چارت‌ها** (تب چارت زنده، چارت سیگنال، چارت مقایسه و جفت بیت‌کوینی/دلاری و چارت فوروارد تست) دقیق و ۱:۱ کار کند. دابل‌تپ روی چارت یا دکمهٔ بازنشانی نمای محور قیمت و زمان را به حالت استاندارد برمی‌گرداند.

### ج) پشتیبانی از بورس ایران (`iran_stocks`) — ۱۰ نماد روی تایم‌فریم `1d`
- **سمت iOS (کامل و بیلدشده):**
  - تشخیص خودکار `isIranStock`، گروه بازار `بورس ایران` (`MarketGroup.iranStocks`) و باکس فیلتر تعاملی در خلاصه بازار (`ContentView.swift`).
  - فرمت قیمت ریالی بدون اعشار اضافه با جداکننده هزارگان (`TradeJournal.swift`، `ContentView.swift`، `LiveChartView.swift`).
  - نمایش راست‌به‌چپ نام نماد فارسی و استفاده از فونت سیستم خوانا برای عنوان نمادهای غیرانگلیسی در هدر چارت (`SignalAnalysis.swift`).
  - افزودن منوی سریع **«بورس ایران»** در تب چارت با تنظیم خودکار تایم‌فریم `1d` و پشتیبانی از جست‌وجوی نماد فارسی (`LiveChartView.swift`).
  - پشتیبانی کامل معاملات روزانه در چارت فوروارد تست (`ForwardTradeChartView.swift`): حذف درخواست کندل ۵ دقیقه‌ای برای نمادهای بورس ایران و بررسی/نمایش نتیجه مستقیم روی کندل `1d`.
- **سمت ژورنال و ارزیاب (`ForwardServer`):**
  - پذیرش نمادهای فارسی (`isValidSymbol` / `isIranStockSymbol`) در `cloud-journal.mjs` و تنظیم خودکار تایم‌فریم ارزیابی `1d` با تلرانس ۷ روزه.
  - افزودن شاخه اختصاصی `trade.interval === '1d'` در `trade-evaluator.mjs` برای رد کردن شکاف روزهای تعطیل بورس (پنج‌شنبه/جمعه) و تطابق با ساعت باز شدن کندل تهران (`+03:30`).
- **وضعیت فعلی AI Studio (پشتیبانی سمت سرور تحلیل):**
  - تست زنده نشان داد AI Studio اندپوینت بورس ایران را پابلیش کرده، اما درخواست `/api/klines?symbol=فولاد&interval=1d&limit=5` با خطای `502` و پیام `BrsApi HTTP 402` مواجه می‌شود (سرویس `BrsApi.ir` کد `402 Payment Required` برمی‌گرداند؛ یعنی وضعیت اشتراک/سهمیه پنل `BrsApi.ir` برای `BRSAPI_KEY` باید بررسی شود).

### د) بهینه‌سازی سرعت، مصرف شبکه و صفر بودن اشغال حافظه آیفون
- **بارگذاری تنبل تصویر سرور (`chart.png`):** دانلود خودکار تصویر PNG سرور هنگام باز کردن `SignalDetailSheet` حذف شد؛ تصویر سرور فقط هنگام زدن دکمه **«تصویر سرور»** در `FullscreenChartSheet` دریافت می‌شود.
- **پیش‌بارگذاری و یکی‌سازی درخواست‌ها:** پیش‌بارگذاری کندل و تحلیل ۴ سیگنال بالای لیست و جلوگیری از تکرار درخواست‌های هم‌زمان (`in-flight deduplication`).
- **کاهش ۹۹٪ حجم استعلام قیمت هنگام تأیید معامله:** استفاده از `limit=5` در `TradePriceService.latestPrice` (فقط ۵ کندل آخر) و کش کردن `persianDateStyle` و `marketCounts`.
- **تحلیل فریز شده با پاک‌سازی خودکار در سرور و صفر اشغال دیسک روی آیفون:**
  - هنگام تأیید معامله (`TradeStore.register` / `ForwardServerClient.create`)، نسخهٔ سبک‌سازی‌شدهٔ `SignalAnalysisResponse` (`trimmedForForwardSnapshot`) فقط به Supabase فرستاده می‌شود.
  - `GET /api/forward/trades` همچنان بدون `frozenAnalysis` ارسال می‌شود تا شروع اپ و همگام‌سازی ۳۰ ثانیه‌ای سریع بمانند (`stripFrozenAnalysis`).
  - هنگام باز کردن معامله باز در `ForwardTradeChartView`، اگر تحلیل در RAM نباشد از `GET /api/forward/analysis?signalId=...` گرفته می‌شود.
  - به محض رسیدن معامله به `target` یا `stop` (یا انقضای ۱۴ روز)، `cloud-journal.mjs` فیلد `frozenAnalysis` را خودکار از دیتابیس Supabase پاک می‌کند.
  - روی آیفون هیچ فایل تحلیل یا کندل نتیجه‌ای روی دیسک ذخیره نمی‌شود (`FrozenMemoryCache` فقط در RAM با سقف ۱۲ مورد)، و پوشه‌های کش قدیمی (`FrozenAnalysis` و `TradeOutcomeCandles`) هنگام اجرا حذف می‌شوند.
  - بخش `تصویر تحلیل سرور` در `ForwardTradeChartView` فقط برای معاملات باز به‌صورت تنبل باز می‌شود و در صورت خروج سیگنال از لیست فعال سرور (`404`) خودکار مخفی می‌گردد.

## ۳. گام‌های بعدی
1. **دیپلوی Supabase Edge Function:** اجرای دستور زیر روی مک دارای `supabase` CLI یا آپدیت کد در داشبورد Supabase تا قابلیت `frozenAnalysis`، پاک‌سازی خودکار روی TP/SL و پشتیبانی `1d` بورس ایران روی سرور ژورنال فعال شوند:
   `supabase functions deploy forward-journal --project-ref mjrubxmysidzcmbvawys --no-verify-jwt`
2. **بررسی پنل `BrsApi.ir` برای خطای `HTTP 402`:** بررسی وضعیت پلن/اعتبار کلید `BRSAPI_KEY` در پنل `BrsApi.ir` و سپس تست مجدد `/api/klines?symbol=فولاد&interval=1d&limit=5` و `/api/v1/signals/feed`.
3. **نصب بیلد جدید روی آیفون:** پروژه را در Xcode (پیشنهادی در حالت **Release**) روی گوشی Build & Run کنید تا جابه‌جایی عمودی چارت‌ها، `WitnessCompactBar` و شمارنده‌های فیلتر روی آیفون فعال شوند.
