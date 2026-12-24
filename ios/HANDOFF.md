# ادامه پروژه Structura Trading

## باز کردن پروژه در مک دیگر

- مخزن: https://github.com/MojtabaGHN/structura-trading ، شاخه `main`.
- اگر پروژه قبلاً دریافت شده: در ریشه آن `git pull --ff-only origin main` را اجرا کنید. اگر آدرس قدیمی است، اول `git remote set-url origin https://github.com/MojtabaGHN/structura-trading.git` را اجرا کنید.
- اگر پروژه وجود ندارد: `git clone https://github.com/MojtabaGHN/structura-trading.git`.
- پروژه Xcode: `ios/mobite x code app iphone.xcodeproj`. نسخه فعلی اپ در `CHANGELOG.md` و `CHAT_SUMMARY.md` ثبت شده است.
- برای ادامه کار در گفت‌وگو یا Xcode بنویسید: «فایل `ios/HANDOFF.md` و `ios/CHAT_SUMMARY.md` را بخوان و ادامه بده».

## وضعیت و رفتار فعلی

- **خلاصه آخرین گفت‌وگو:** جزئیات کامل تغییرات اخیر، تصمیمات فنی و وضعیت بورس ایران در فایل `ios/CHAT_SUMMARY.md` ذخیره شده است.
- **بیلد و تست‌ها:**
  - بیلد Xcode (`BuildProject`) روی آخرین کد با **۰ خطا و ۰ هشدار** موفق بوده است.
  - تست‌های سرور ژورنال (`node --test ForwardServer/*.test.mjs`) با **۳۰/۳۰ پاس** تأیید شده‌اند.
- **جابه‌جایی عمودی و افقی روی خود چارت‌ها (مثل TradingView):**
  - در [`CandleChartCanvas`](mobite%20x%20code%20app%20iphone/LiveChartView.swift) قابلیت جابه‌جایی عمودی (`priceOffset`) همراه با جابه‌جایی افقی (`scrollBack`) روی خود کندل‌ها با `.highPriorityGesture` برای تمام چارت‌ها فعال شده است: **تب چارت زنده**، **چارت جزئیات سیگنال**، **چارت مقایسه و جفت بیت‌کوینی/دلاری** (`PairedSignalChartSheet`) و **چارت فوروارد تست** (`ForwardTradeChartView`). دابل‌تپ روی چارت یا دکمهٔ بازنشانی هر دو محور را برمی‌گرداند.
- **بخش گواه فوق‌فشرده و اعداد زنده روی تب‌های فیلتر:**
  - کامپوننت مشترک `WitnessCompactBar` جایگزین باکس‌های پرمتن گواه در هر دو صفحهٔ `SignalDetailSheet` و `TelegramAlertDetailSheet` شده و نشانگرهای کارت لیست (`SignalCardRow`) در یک ردیف جمع شده‌اند.
  - نوار ۵ تب فیلتر (`اعلان‌ها`، `در انتظار`، `تأیید شده`، `رد شده`، `همه`) در `SignalsListView` اکنون عدد زندهٔ هر بخش را کنار عنوانش نمایش می‌دهد و به‌صورت خودکار به‌روز می‌شود.
- **ژورنال آنلاین بدون اشغال حافظه آیفون (Auto-Pruned Frozen Analysis):**
  - به جای ذخیره دائمی فایل یا تصویر روی آیفون، تحلیل سبک JSON (~۵ تا ۱۲ KB، بدون PNG) در لحظه تأیید معامله به Supabase ارسال و فقط تا زمانی که معامله `open` است (حداکثر ۱۴ روز) نگه داشته می‌شود.
  - لیست معاملات (`GET /api/forward/trades`) سبک باقی می‌ماند (`stripFrozenAnalysis`) و تحلیل فریز شده فقط هنگام باز کردن معامله باز از `GET /api/forward/analysis?signalId=...` دریافت می‌شود.
  - به محض ثبت نتیجه (`target` یا `stop`) یا گذشت ۱۴ روز، تحلیل فریز شده به‌صورت خودکار از رکورد Supabase پاک می‌شود (`cloud-journal.mjs`).
  - در iOS کش فقط در حافظه RAM است (`FrozenMemoryCache` با سقف ۱۲ مورد) و پوشه‌های کش قدیمی (`FrozenAnalysis` و `TradeOutcomeCandles`) یک‌بار هنگام اجرا از حافظه آیفون پاک می‌شوند؛ همچنین بخش `تصویر تحلیل سرور` در معاملات بسته‌شده یا سیگنال‌های منقضی‌شده (`404`) خودکار مخفی می‌شود.
- **پشتیبانی کامل از بورس ایران (`iran_stocks`) روی تایم‌فریم `1d`:**
  - سمت سرور ژورنال و ارزیاب (`cloud-journal.mjs` و `trade-evaluator.mjs`): پذیرش نمادهای فارسی (`فولاد` و ...)، تشخیص خودکار بازه `1d`، نادیده گرفتن شکاف‌های تعطیلات پنج‌شنبه و جمعه و تحمل قدیمی بودن کندل تا ۷ روز.
  - سمت iOS (`ForwardTradeChartView.swift`، `TradeJournal.swift`، `ContentView.swift`، `LiveChartView.swift`، `SignalAnalysis.swift`): بررسی نتیجه مستقیم روی کندل روزانه `1d` بدون درخواست کندل ۵ دقیقه‌ای، فرمت ریالی، دسته‌بندی «بورس ایران» و منوی سریع چارت.
  - **وضعیت فعلی AI Studio برای بورس ایران:** سرور AI Studio تغییر داده شده ولی در تست زنده اندپوینت `/api/klines?symbol=فولاد&interval=1d&limit=5` پیام `BrsApi HTTP 402` برمی‌گرداند (نیاز به بررسی اشتراک/سهمیه پنل `BrsApi.ir` برای `BRSAPI_KEY`)؛ بنابراین فعلاً در فید زنده `iran: 0` است.
- **اقدام لازم برای فعال‌سازی تغییرات جدید روی Supabase:**
  - اجرای دستور دیپلوی روی مک دارای دسترسی Supabase CLI (یا از داشبورد Supabase):
    `supabase functions deploy forward-journal --project-ref mjrubxmysidzcmbvawys --no-verify-jwt`

- **بازطراحی واچ‌لیست با ماژول `StructuraMarket/` (سبک TradingView):**
  - تب واچ‌لیست حالا `MarketWatchlistTab` (در `StructuraMarket/Views/Watchlist/`) را نمایش می‌دهد؛ ماژول جدید شامل مدل‌ها، `MarketDataService` (ادغام تیک‌ها با نرخ ~۱۲ فریم بر ثانیه و سلول‌های قیمت مستقل برای هر نماد)، `RESTMarketDataProvider` روی `/api/klines`، `BinanceWebSocketProvider` (اتصال مجدد خودکار) و `MockReplayMarketProvider` برای تست آفلاین است.
  - چارت تعاملی `MarketCandleChartView` با پن/پینچ/کراس‌هیر، اسکلت‌بارگذاری، نوار بازهٔ زمانی (1D…All)، دکمهٔ «معامله» و تب‌های فارسی «نمای کلی/اخبار/دیدگاه‌ها/ایده‌ها».
  - بنر تبلیغاتی و دکمهٔ Upgrade حذف شدند؛ جابه‌جایی با نگه‌داشتن (Drag & Drop) درون بخش‌های MARKET/BUY/NOBITEX با ذخیرهٔ ترتیب در `UserDefaults` فعال است؛ شیت افزودن نماد تب «تمام» و نماد دلخواه دارد.
  - صفحهٔ جزئیات/چارت راست‌به‌چپ و فارسی است (تیکر و قیمت‌ها LTR باقی مانده‌اند).
  - تاریخچهٔ کندل‌ها برای YTD/1Y/5Y/All کامل دریافت می‌شود (حذف `limit` در درخواست `/api/klines`).
- **رفع ژست‌های چارت در `CandleChartCanvas` (LiveChartView.swift):**
  - پن افقی پیوسته و ۱:۱ (پد کسری `Double` در `ChartLayout.pad`)، سقف اسکرول بدون کش‌آمدگی، زوم پینچ/محور زمان با جهت درست (باز کردن انگشت = زوم‌اوت)، و قفل شدن اسکرول بیرونی صفحهٔ جزئیات سیگنال هنگام تعامل با چارت (`onInteractionChange` → `scrollDisabled`).
- **جزئیات کامل این تغییرات در بخش ۴ فایل `ios/CHAT_SUMMARY.md` ثبت شده است.**

## سرویس‌ها و بررسی قبل از ادامه

- **آدرس عمومی Structura (AI Studio):** https://remix-remix-structura-6724.ai.studio — **توجه:** AI Studio روی کد `server.ts` داخل فضای ابری خودش اجرا می‌شود و به فایل `server.ts` محلی مک متصل نیست؛ تغییرات AI Studio فقط پس از **Publish** روی سرور عمومی فعال می‌شوند.
- **ژورنال آنلاین (Supabase):** تابع `forward-journal` در `ios/ForwardServer/` و `ios/supabase/functions/forward-journal/`. اطلاعات دسترسی را هرگز در گفتگو یا Git ثبت نکنید.
- برای بهترین سرعت اجرا روی گوشی، هنگام نصب از Xcode حالت **Release** و کابل USB توصیه می‌شود.
