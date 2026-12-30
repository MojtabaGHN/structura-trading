# ادامه پروژه Structura Trading

## تحویل شرکت، ۳۱ دسامبر ۲۰۲۶

آخرین وضعیت چارت آیفون، تست‌ها و کار باقی‌ماندهٔ AI Studio در [ابتدای فایل تحویل اصلی](../HANDOFF.md) ثبت شده است. مطالب تاریخ‌های قبلی در ادامه سابقهٔ پروژه هستند.

> برای ادامه در شرکت در ۳۰ دسامبر ۲۰۲۶، [وضعیت جدید MT5 و ویتاورس](../HANDOFF.md) و [خلاصهٔ چت](CHAT_SUMMARY.md) را مبنا قرار دهید. توضیحات LBank در ادامه تاریخی هستند.

## باز کردن پروژه در مک دیگر

- مخزن: https://github.com/MojtabaGHN/structura-trading ، شاخه `main`.
- اگر پروژه قبلاً دریافت شده: در ریشه آن `git pull --ff-only origin main` را اجرا کنید. اگر آدرس قدیمی است، اول `git remote set-url origin https://github.com/MojtabaGHN/structura-trading.git` را اجرا کنید.
- اگر پروژه وجود ندارد: `git clone https://github.com/MojtabaGHN/structura-trading.git`.
- پروژه Xcode: `ios/mobite x code app iphone.xcodeproj`. نسخه فعلی اپ در `CHANGELOG.md` و `CHAT_SUMMARY.md` ثبت شده است.
- برای ادامه کار در گفت‌وگو یا Xcode بنویسید: «فایل `ios/HANDOFF.md` و `ios/CHAT_SUMMARY.md` را بخوان و ادامه بده».

## وضعیت و رفتار فعلی

- **خلاصه آخرین گفت‌وگو:** جزئیات کامل تغییرات، تصمیمات فنی، بهینه‌سازی‌ها و ارتقای LBank V3 در بخش ۱۲ فایل `ios/CHAT_SUMMARY.md` ذخیره شده است.
- **بیلد و تست‌ها:**
  - بیلد Xcode (`BuildProject` + `GetBuildLog`) روی آخرین کد با **۰ خطا و ۰ هشدار** موفق بوده است.
  - تست‌های سرور ژورنال (`node --test ForwardServer/*.test.mjs`) با **۳۰/۳۰ پاس** تأیید شده‌اند.
- **به‌روزرسانی اخیر اپلیکیشن iOS (بخش ۱۲ در `CHAT_SUMMARY.md`):**
  - **بهبود سرعت و تم Crystal Light (`MyApp.swift`, `MarketDataService.swift`, `MarketTheme.swift`, `ContentView.swift`):** لود هم‌زمان کش قیمت‌ها در شروع اپ، پینگ دوره‌ای و دریافت دسته‌ای ۲۴ساعته بایننس، حذف تأخیرهای مصنوعی `350ms`/`700ms` هنگام اجرا، کش‌کردن وضعیت کلیدهای LBank در `LBankExecutionStore.hasConfiguredKeys` (حذف فراخوانی Keychain از `body`) و افزودن ظاهر **کریستال (`crystal`)**.
  - **واچ‌لیست (`Watchlist`) و نوار پایین:** تغییر عنوان صفحه/تب به `Watchlist`، تمیزسازی منوی `...` و افزودن جست‌وجوی کامل نمادها در `BottomTickerSymbolPickerSheet` + ارتقای شیت هشدار قیمت محلی (`PriceAlertStore.swift` با ارقام فارسی/عربی و دکمه تأیید کیبورد).
  - **چارت زنده و تعامل روی چارت (`LiveChartView.swift`, `MarketCandleChartView.swift`, `SymbolDetailViewModel.swift`):** پیش‌فرض باز شدن چارت روی تایم‌فریم روزانه **`1D`**، اصلاح درگ افقی چپ‌به‌راست بدون تداخل با `ScrollView` و محور قیمت، افزودن گزینه بازار **«همه»** (`ChartMarketCategory.all`)، و **درگ مستقیم خط `⇅ TP` روی چارت** با آپدیت زنده R:R، مارجین و سود هدف در `SignalDetailSheet`، `NativeChartsView` و `LBankTradeCard`.
  - **سیگنال‌ها، LBank V3 و فوروارد تست (`SymbolDetailScreen.swift`, `LBankFuturesClient.swift`, `TradeJournal.swift`):** رفع باگ `sig.isBuy`، نرمال‌سازی نماد/اعداد و نمایش علت خطای اتصال LBank، و افزودن دکمه **ریست فوروارد تست** (`TradeStore.resetAll`) با دیالوگ تأیید و گزینه پاک‌سازی سوابق LBank.
- **جابه‌جایی عمودی و افقی روی خود چارت‌ها (مثل TradingView):**
  - در [`CandleChartCanvas`](mobite%20x%20code%20app%20iphone/LiveChartView.swift) قابلیت جابه‌جایی عمودی (`priceOffset`) همراه با جابه‌جایی افقی (`scrollBack`) روی خود کندل‌ها با `.highPriorityGesture` برای تمام چارت‌ها فعال شده است: **تب چارت زنده**، **چارت جزئیات سیگنال**، **چارت مقایسه و جفت بیت‌کوینی/دلاری** (`PairedSignalChartSheet`) و **چارت فوروارد تست** (`ForwardTradeChartView`). دابل‌تپ روی چارت یا دکمهٔ بازنشانی هر دو محور را برمی‌گرداند.
- **بخش گواه فوق‌فشرده و اعداد زنده روی تب‌های فیلتر:**
  - کامپوننت مشترک `WitnessCompactBar` جایگزین باکس‌های پرمتن گواه در هر دو صفحهٔ `SignalDetailSheet` و `TelegramAlertDetailSheet` شده و نشانگرهای کارت لیست (`SignalCardRow`) در یک ردیف جمع شده‌اند.
  - نوار ۵ تب فیلتر (`در انتظار`، `تأیید شده`، `رد شده`، `همه`، `تلگرام`) در `SignalsListView` عدد زندهٔ هر بخش را کنار عنوانش نمایش می‌دهد.
- **ژورنال آنلاین بدون اشغال حافظه آیفون (Auto-Pruned Frozen Analysis):**
  - تحلیل سبک JSON در لحظه تأیید معامله به Supabase ارسال و تا زمانی که معامله `open` است (حداکثر ۱۴ روز) نگه داشته می‌شود و پس از بسته شدن معامله خودکار پاک می‌گردد (`cloud-journal.mjs`).

## سرویس‌ها و بررسی قبل از ادامه

- **آدرس عمومی Structura (AI Studio):** https://remix-remix-structura-6724.ai.studio — **توجه:** AI Studio روی کد `server.ts` داخل فضای ابری خودش اجرا می‌شود و به فایل `server.ts` محلی مک متصل نیست؛ تغییرات AI Studio فقط پس از **Publish** روی سرور عمومی فعال می‌شوند.
- **ژورنال آنلاین (Supabase):** تابع `forward-journal` در `ios/ForwardServer/` و `ios/supabase/functions/forward-journal/`. اطلاعات دسترسی را هرگز در گفتگو یا Git ثبت نکنید.
- **وضعیت LBank V3:** منتظر نهایی‌شدن ارتقای حساب به موتور V3 و ساخت API Key جدید V3 روی IP ثابت (جزئیات در بخش ۱۱ `CHAT_SUMMARY.md`).
- برای بهترین سرعت اجرا روی گوشی، هنگام نصب از Xcode حالت **Release** و کابل USB توصیه می‌شود.
