# خلاصه کامل چت و تصمیمات فنی — Structura Trading

> [!NOTE]
> این فایل خلاصهٔ کامل پیشرفت، تصمیمات معماری، تست‌ها و گام‌های بعدی این گفت‌وگو است تا همراه با کد اپ در GitHub نگهداری شود. هیچ کلید یا توکن محرمانه‌ای در این فایل ثبت نشده است.

## شب ۲۹ دسامبر ۲۰۲۶ و ادامه در شرکت در ۳۰ دسامبر

**اولویت فردا، ویتاورس (Vittaverse)**

[فهرست نمادها](https://vittaverse.com/en/trading-instruments/) و [پلتفرم MT5](https://vittaverse.com/en/trading-platforms/metatrader5/) را بررسی کنید. [گزارش مقایسه](https://smartfxac.com/broker/list/crypto/) از ۷۸ نماد کریپتو نام می‌برد. تعداد کوین‌های یکتا، امکان ثبت‌نام و احراز هویت از ایران، دسترسی دمو و مجوز EA باید مستقل تأیید شوند. هنوز تست یا واریزی انجام نشده است. پیش از تغییر ربات، با اسکنر مستقل و فقط روی دمو، فهرست نمادها، پسوند، ساعات، اسپرد، کمیسیون، اندازهٔ قرارداد و حداقل لات را با WM مقایسه کنید. بررسی کنید چه تعداد از سیگنال‌های واقعی اپ را با ریسک هدف ۵ دلار پوشش می‌دهد. در اسکن قدیمی WM فقط ۹ کوین دیده شد. ۳۵۵ نماد حساب جدید مربوط به همهٔ بازارهاست.

### وضعیت تست خانگی

- [راهنمای انتقال به شرکت](../HANDOFF.md) را قبل از بیلد بخوانید. اپ، پل محلی و ربات روی WM Markets دمو متصل شدند. نمادهای BTCUSD و ETHUSD با پسوند @ هم پشتیبانی می‌شوند. سقف اسپرد آزمایشی در هر سه بخش به ۰٫۱۵٪ رسید. سقف ریسک هدف ۵۰ دلار است.
- تب چارت، معاملهٔ دستی دمو، لانگ و شورت BTC و ETH، جابه‌جایی SL و TP، پیش‌نمایش و تأیید نهایی دارد. چارت USDT است و سفارش از قیمت USD بروکر استفاده می‌کند.
- خرید دستی آزمایشی BTC به حجم ۰٫۰۱ لات در ۴۷۸۹۳٫۵ اجرا شد. حد ضرر ۴۷۵۳۷٫۴۱ و حد سود ۴۸۳۹۵٫۱۶ نزد بروکر تأیید شدند. هنگام آخرین بررسی موقعیت باز بود. وضعیت فعلی را از MT5 بگیرید.
- برای هدف ۵ دلار، زیان محاسباتی تا استاپ ۳٫۵۶ دلار و سود تا تارگت ۵٫۰۲ دلار بود. ربات با OrderCalcProfit حجم را به گام مجاز پایین گرد می‌کند. اگر حداقل حجم از ریسک بیشتر باشد سفارش رد می‌شود. هزینه‌ها و لغزش می‌توانند نتیجه را تغییر دهند.
- پیشنهاد اجرا‌نشده برای پیش‌نمایش سفارش، نمایش ریسک هدف در کنار ریسک تخمینی، سود احتمالی، حجم و نسبت سود به زیان بر اساس قیمت بروکر است.
- فوروارد تست، گزارش دمو با تفکیک دستی و سیگنال، حجم، ارزش، سود شناور و خالص، هزینه‌ها و دلیل خروج دارد. هشدار خروج نهایی TP و SL از تاریخچهٔ بروکر می‌آید. اپ در حالت فعال با اتصال به مک بررسی می‌کند. تلگرام از مک ارسال می‌شود. پوش دائمی هنگام بسته بودن اپ پیاده نشده است.
- بیلد آیفون و نصب موفق بود. ربات بدون خطا کامپایل شد و ۹ آزمون آفلاین پل گذشت. بارگذاری مجدد ربات گزارش‌گیری، تنظیم تلگرام و آزمون واقعی هشدارها و خروج هنوز باقی است. سرور مک باید بیدار و MT5 متصل باشد. فعلاً VPS نداریم.

## اجرای آموزش هانت — ۲۸ دسامبر ۲۰۲۶، حدود ۱۱:۵۸

- شش فایل وب و سرور پس از بازخوانی ادیتور تأیید و روی آدرس اصلی منتشر شدند. باندل index-B48vP4B-.js شامل برچسب بازگشت به OTE پس از هانت و pairHunt است. پس از اسکن ۷۰۷ جفت، ۶۸ سیگنال و یک returnHunt در صدر هر دو مسیر /api/v1/signals/feed و /api/signals دیده شد (UNI/BTC روزانه). دادهٔ هانت جفت برای ۸ مورد موجود بود. ارسال واقعی تلگرام آزمایش نشد.
- returnHunt از شرط قدرت ورود عادی معاف است و در اولویت بالاتر قرار دارد. هانت مبدأ به‌تنهایی این امتیاز را ندارد. وقتی شکست بدنهٔ همان پیوت و جهت تأیید شود، علامت سایهٔ قبلی از چارت حذف می‌شود. نمونهٔ ۴۳۶۷۵ و ۴۲۵۴۰٫۰۲ در تست بازپخش BTC پوشش داده شد.
- بستهٔ ChartHunts.js دوباره ساخته شد. بیلد، نصب و اجرای آیفون ۱۳ پرو مکس موفق بود. تأیید بصری شبیه‌ساز به دلیل خطای اتصال انجام نشد. ۱۱ تست فید و ۳ تست BTC گذشتند. نسخهٔ انتشار بر مبنای origin/main و پچ قبلی بود. server.ts محلی هنوز تغییرهای قدیمی‌تر اسکنر را دارد. GitHub به‌روزرسانی نشد.

## آموزش تکمیلی هانت — REC-20261228113536-small.mp4

- ۰۰:۰۷ تا ۰۰:۴۰، BTCUSDT سی‌دقیقه‌ای. بالای سقف مهم محل احتمالی حد ضرر فروشندگان و سفارش خرید روی شکست است. سمت کف قرینه است. خود سفارش‌ها از روی کندل قابل اثبات نیستند.
- ۰۰:۵۴ تا ۰۱:۳۰. فیبوی موج اولیه را حفظ کن. ورود اول به OTE بدون هانت با مقایسهٔ قدرت‌ها بررسی می‌شود. اگر بعداً قیمت با سایه از مبدأ موج عبور کرد، برگشت و از سمت مقابل وارد همان OTE شد، این بازگشت پس از هانت است. این رویداد با هانت در مبدأ تشکیل یک موج تازه فرق دارد. طبق آموزش، در سایت و تلگرام اولویت بالا داشته باشد. وضعیت جفت بیت‌کوینی و دلاری جداگانه نمایش داده شود.
- ۰۱:۳۵ تا ۰۲:۲۳ و ۰۲:۴۶ به بعد، BTC و AVAX پنج‌دقیقه‌ای. هر عبور از سطح هانت نیست. شکست و ادامه در سمت جدید را از عبور سایه و برگشت جدا کن. در ۰۲:۲۳ روی BTC خط بلند پایین تأیید و Liq · BOS بالاتر رد شده است. آستانهٔ عددی اضافه برای عمق یا تعداد کندل‌های برگشت از آموزش استخراج نشد.
- در کد، findOteReturn و detectOriginHunt دو رویداد جدا هستند. sortHitsCanonically و ترتیب foundContexts فعلاً زمان تشخیص را مقدم می‌دانند. موارد آموزشی این بخش هنوز تغییر اجرایی یا انتشار تازه ندارند.

## انتشار در حساب مالک — ۲۸ دسامبر ۲۰۲۶

- هر هشت فایل ادیتور ابتدا با origin/main در ab316df یکسان بودند. پچ اعمال شد. در انتشار اول چهار فایل ذخیره نشده بودند. پس از اصلاح و کنترل مجدد با بارگذاری دوباره، انتشار دوم ساعت ۱۱:۳۲:۳۵ در همان آدرس اصلی ثبت شد. پنل Ready است و همچنان پیام unpublished changes نشان می‌دهد.
- باندل عمومی index-BzR5Yhhb.js شامل liq-origin-، برچسب Liq ·، returnHunt و liquiditySweeps فعال است. هش کل باندل با بیلد محلی فرق دارد. فید پس از تکمیل اسکن ۷۰۳ جفت ۷۶ سیگنال برگرداند. تغییرات به GitHub ارسال نشدند. وضعیت مجوز موقت Chrome همچنان نیاز به بررسی دارد.

## بررسی مجدد هانت و انتشار — ۲۸ دسامبر ۲۰۲۶

- با ۱۵۰۰ کندل واقعی BTCUSDT در 30m و balanced، سقف ۵۰۲۹۹ هنگام هانت Minor بود. سایه تا ۵۰۴۱۹٫۲۹ رفت و کلوز ۵۰۱۷۷٫۹۲ بود. پس از شکست نزولی ۴۸۲۰۱٫۰۱، سقف ۵۰۴۱۹٫۲۹ سطح بعدی Major شد. شروع تحلیل فقط با ۱۵۰ کندل آخر برچسب متفاوت Major می‌دهد. منطق موتور تغییر نکرد.
- تست بازپخش ۲۰۰ کندل آخر و مقایسه با بستهٔ جاوااسکریپت آیفون در `node --import tsx --test scripts/test_btc_hunt.ts scripts/test_signal_feed.ts` موفق بود. پچ دسکتاپ روی کپی جداگانهٔ origin/main در ab316df اعمال و بیلد شد. فایل محلی server.ts را مستقیماً جایگزین نسخهٔ ابری نکنید چون تغییرات جدید اسکنر را برمی‌گرداند.
- سایت و فید عمومی HTTP 200 دادند. باندل عمومی index-BI6TJwdD.js فاقد sweptLevel و liq-origin- بود. تب پروژه همچنان فقط Remix داشت و انتشار انجام نشد. خاموش کردن مجوز موقت JavaScript از Apple Events با خطای دسترسی Accessibility سیستم مواجه شد.

## ادامهٔ کار در Workspace — ۲۸ دسامبر ۲۰۲۶

- پنجرهٔ فعال برای اجرا باید `Xcoodok.xcworkspace` باشد. پنجرهٔ `Files.xcfilescontainer` Scheme ندارد. Scheme مشترک `mobite x code app iphone` در Workspace ساخته شد. در این مک تغییرات محلی و staged قبلی وجود دارند. قبل از همگام‌سازی وضعیت Git و اختلاف با origin/main بررسی شود.
- نسخهٔ امضاشده روی iPhone 13 Pro Max نصب و اجرا شد. در چارت زندهٔ بدون تحلیل سرور، موتور محلی JavaScriptCore خطوط هانت را رسم می‌کند. پس از تغییر موتور با `node scripts/build-ios-hunts.mjs` فایل ChartHunts.js دوباره ساخته شود. نمایش روی صفحهٔ گوشی هنوز تأیید بصری نشده است.
- نمونهٔ BTCUSDT در ۳۰ دقیقه با تنظیم balanced و ۱۵۰۰ کندل، مبدأ ۵۰۲۹۹ و هانت ۵۰۴۱۹٫۲۹ دارد. موتور CHoCH m تشخیص داد. کاربر Major انتظار داشت و اختلاف هنوز باز است. قدرت حرکت اصلی ۰٫۹ و قدرت برگشت بعداً ۰٫۷ شد.
- تغییرات محلی شامل بازگشت از سمت مقابل OTE، بررسی موج‌های بزرگ‌تر 4h و 1d برای LTC، نمایش هانت و اصلاح اعلان دیرهنگام TAO است. نسخهٔ وب بیلد شد. ۱۰ تست فید، ۳۴ تست سرور و ۸ بررسی SQL محلی گذشتند. راهنمای ترتیب انتشار SQL و worker در ForwardServer/SIGNAL-CLOUD.md است. تغییرات سرور، Supabase و تلگرام هنوز روی محیط اصلی تأیید نشده‌اند.
- فایل `~/Desktop/Xcoodok-AI-Studio-Hunts.patch.txt` برای هشت فایل وب و سرور آماده و روی نسخهٔ origin/main آن زمان بررسی شده است. پیش از اعمال، اختلاف با ادیتور ابری را بررسی کن. نسخهٔ عمومی `https://remix-remix-structura-6724.ai.studio` است. لینک ادیتور در HANDOFF.md با حساب فعلی فقط Remix نشان داد. برای به‌روزرسانی همان آدرس، تب مالک با Publish یا Update لازم است. کپی جدید نساز. بعد از انتشار، نسخهٔ عمومی و فید را دوباره بررسی کن.
- در این مرحله تغییرات جدید به GitHub ارسال نشده‌اند. اجازهٔ موقت Chrome برای اجرای JavaScript از Apple Events بعد از پایان کار خاموش شود.

## باز کردن پروژه در Xcode روی مک شرکت و سایر مک‌ها

۱. در ریشهٔ مخزن روی شاخهٔ `main` دستور `git pull --ff-only origin main` را اجرا کن. اگر هنوز مخزن را نداری، ابتدا آن را از GitHub کلون کن و وارد پوشهٔ مخزن شو.
۲. همیشه از ریشهٔ مخزن `open Xcoodok.xcworkspace` را اجرا کن تا پروژهٔ آیفون، وب، سرورها و Supabase در یک پنجره در دسترس باشند. نیازی به ساخت دوبارهٔ Workspace نیست.
۳. در نوار بالای Xcode، Scheme با نام `mobite x code app iphone` و آیفون یا شبیه‌ساز مقصد را انتخاب کن و با ⌘R اپ را اجرا کن.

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

## ۴. به‌روزرسانی جدید: بازطراحی TradingView-مانند واچ‌لیست، چارت تعاملی و رفع ژست‌های چارت سیگنال

### الف) ماژول جدید `StructuraMarket/` (لایهٔ واچ‌لیست و چارت سبک TradingView)
- ساختار فایل‌ها:
  - `Models/MarketModels.swift` — مدل‌های `MarketCandle`، `MarketTick`، `MarketQuote`، `MarketSymbol`، `MarketTimeRange` و `MarketFormat`.
  - `Services/MarketDataService.swift` — پروتکل `MarketDataProvider`، پیاده‌سازی زندهٔ `RESTMarketDataProvider` (روی `/api/klines`)، نمونهٔ `BinanceWebSocketProvider` با اتصال مجدد خودکار (backoff نمایی ۱ تا ۳۰ ثانیه)، `MockReplayMarketProvider` برای تست آفلاین/پیش‌نمایش و موتور هم‌زمان‌سازی `MarketDataService` با سلول‌های قیمت مستقل برای هر نماد (`SymbolQuoteCell`) و `ChartStore`.
  - `ViewModels/WatchlistViewModel.swift` — وضعیت واچ‌لیست، تگ‌ها، بخش‌های `MARKET` / `BUY` / `NOBITEX`، افزودن/حذف/سنجاق و جابه‌جایی درون‌بخشی.
  - `ViewModels/SymbolDetailViewModel.swift` — انتخاب بازهٔ زمانی، محاسبهٔ تغییر «کل تاریخچه»، بارگذاری چارت و محتوای `Overview/News/Minds/Ideas`.
  - `Views/Watchlist/` — `MarketWatchlistScreen`، `WatchlistRowView`، `FloatingTickerView`، `MarketWatchlistTab`.
  - `Views/Chart/SymbolDetailScreen.swift` — هدر، بلوک قیمت، چارت، نوار تایم‌فریم، دکمهٔ معامله، تب‌ها و چارت تمام‌صفحه.
  - `Components/` — `MarketCandleChartView` (Canvas تعاملی: پن، پینچ‌زوم، کراس‌هیر با نگه‌داشتن)، `MarketTheme`، `MarketSkeleton`، `MarketSparkline`.
- عملکرد و کارایی:
  - تب‌های تیک در `MarketDataService` ادغام می‌شوند (حداکثر هر ۸۳ میلی‌ثانیه ≈ ۱۲ فریم در ثانیه) و هر نماد فقط سلول قیمت خودش را به‌روز می‌کند؛ بنابراین یک تیک بیت‌کوین کل لیست را دوباره رندر نمی‌کند.
  - `MarketWatchlistRow` خودش ناظر قیمت نیست؛ فقط `PriceCell` درونی `@ObservedObject` است.
  - بارگذاری چارت با لغو تسک قبلی و شناسهٔ درخواست (UUID) انجام می‌شود؛ تغییر سریع نماد هرگز کندل کهنه نشان نمی‌دهد.
  - کش حافظه‌ای OHLCV (۲۴ ورودی × حداکثر ۶۰۰۰ کندل) + کش دیسکی سبک قیمت‌ها و بارگذاری هم‌زمان کش در شروع اپ.
- طراحی و تم:
  - تم روشن با رنگ‌های `#16A34A` (صعودی) و `#DC2626` (نزولی)، دکمهٔ CTA مشکی، چیپ‌های خاکستری نرم و خطوط مویی.
  - فونت SF Pro با `.monospacedDigit()` روی همهٔ قیمت‌ها/درصدها/محورها؛ حذف فونت monospaced.
  - لوگوهای وکتور اختصاصی (`WatchlistAssetLogoView`) برای ارزها، شاخص‌ها، طلا/نقره، جفت‌ارزهای فارکس با پرچم و نمادهای بورس ایران.

### ب) رفع باگ‌های ژست چارت در صفحهٔ جزئیات سیگنال (`CandleChartCanvas` در `LiveChartView.swift`)
- **پن افقی پیوسته ۱:۱**: `ChartLayout.pad` از `Int` به `Double` کسری تغییر کرد و `makeLayout` مقدار `scrollBack` را به تعداد کندل کامل + پد کسری تقسیم می‌کند. کشیدن به راست = کندل‌های قدیمی‌تر، کشیدن به چپ = بازگشت به جدید. بدون پرش و بدون کش‌آمدگی (rubber-band).
- **سقف اسکرول**: `maximumScrollBack` طوری اصلاح شد که عرض برش هرگز کمتر از تعداد کندل نمایان نشود تا `step` در حین درگ تغییر نکند.
- **جهت زوم اصلاح شد**: بازکردن دو انگشت = زوم‌اوت (کندل بیشتر)، جمع‌کردن = زوم‌این (کندل کمتر). محدوده `[15, 1500]` و گرد کردن فقط پس از پایان ژست. درگ محور زمان هم با کشیدن به راست زوم‌اوت می‌کند؛ جهت محور قیمت هم اصلاح شد.
- **حل تداخل با ScrollView**: کالبک `onInteractionChange` از `CandleChartCanvas` → `LiveChartPanel` → `SignalPositionChart` → `SignalDetailSheet` اضافه شد تا هنگام درگ/پینچ/رسم/کراس‌هیر، `scrollDisabled` روی اسکرول بیرونی فعال شود و اسکرول عمودی ژست افقی را ندزد. کراس‌هیر اولویت دارد.
- `SignalAnalysis.swift` هم برای سازگاری با `pad` اعشاری به‌روز شد.

### ج) تغییرات UI واچ‌لیست (بازخورد کارفرما)
- حذف کامل بنر تبلیغاتی «تحلیل‌های حرفه‌ای‌تر / سیگنال‌های زنده، هشدارها و واچ‌لیست نامحدود» و حذف دکمهٔ `Upgrade` از نوار بالا؛ به‌جای آن عنوان لیست فعال نمایش داده می‌شود.
- جابه‌جایی با نگه‌داشتن (Drag & Drop) درون هر بخش (`MARKET`/`BUY`/`NOBITEX`) با `WatchlistRowDropDelegate`؛ منوی زمینه («سنجاق به نوار قیمت»، «حذف از واچ‌لیست») حفظ شد. ترتیب دلخواه و نماد سنجاق‌شده در `UserDefaults` ذخیره می‌شوند.
- تب ترکیبی **«تمام»** در شیت «افزودن به واچ‌لیست» + افزودن نماد دلخواه با تایپ شناسه + بررسی نرمال‌شدهٔ وجود نماد.
- فارسی‌سازی کامل صفحهٔ جزئیات/چارت و RTL: دکمهٔ «معامله»، تب‌های «نمای کلی/اخبار/دیدگاه‌ها/ایده‌ها»، ردیف‌های «نماد/نام/بورس-منبع/واحد»، برچسب‌های «امروز/کل تاریخچه»، متن‌های پیش‌فرض فارسی و زمان نسبی با `fa_IR`. بوم چارت LTR می‌ماند تا محور قیمت سمت راست و دکمهٔ تمام‌صفحه پایین‌راست بماند.

### د) تاریخچهٔ عمیق‌تر کندل‌ها
- برای بازه‌های `YTD` / `1Y` / `5Y` / `All` پارامتر `limit` حذف می‌شود تا سرور کل تاریخچه را برگرداند. تست زنده: `BTCUSDT` روزانه ~۵۶۰۰ کندل تا ۲۰۱۳، `XAUUSD` ~۵۰۰۰، `BTC.D`/`TOTAL` ~۳۴۰۰، `فولاد` ~۳۳۰۰.
- `5Y` به ۵ سال بریده می‌شود، `All` همه را نگه می‌دارد و YTD فیلتر سال جاری را انجام می‌دهد. کش مشترک `symbol|interval|full` بین این بازه‌ها به کار می‌رود.
- نمادهای بورس ایران برای بازه‌های داخل‌روزی به‌جای خطا، به `1d` برمی‌گردند.

### وضعیت بیلد
- `BuildProject` روی آخرین کد با **۰ خطا و ۰ هشدار** موفق شد.
## ۵. به‌روزرسانی جدید: اصلاحات فوروارد تست، چارت زنده، تعامل چارت واچ‌لیست و مقایسهٔ جفت‌ارز

### الف) اصلاح ۶ مورد صفحهٔ فوروارد تست و چارت معاملات (کامیت `6cbff8f`)
- **مدیریت صحیح مسیر ناوبری (`TradeJournal.swift`):** استفاده از `navPath: [JournalRoute]` در `NavigationStack` برای رفع باگ دکمهٔ بازگشت پس از چند push، و نمایش `StrategySettingsView` به‌صورت `.sheet`.
- **تعیین وضعیت دستی و حذف معاملات (`TradeJournal.swift` و `ForwardTradeChartView.swift`):** افزودن `ManualTradeResolution` با ذخیره‌سازی محلی (`forward_manual_resolutions_v1`) و گزینه‌های حذف/تعیین وضعیت در swipe، context menu، نوار ابزار و `unresolvedActionsCard`.
- **نمایش تحلیل برای تمام معاملات (`SignalAnalysis.swift` و `ForwardTradeChartView.swift`):** کش دیسکی `FrozenMemoryCache` (سقف ۴۸ فایل SHA-256) و بازگشت خودکار به `lastKnownLive`/`liveAnalysis` در نبود snapshot سرور.
- **حذف ناپدید شدن تصویر سرور:** نگه داشتن بخش `تصویر تحلیل سرور` با پیام شفاف در صورت در دسترس نبودن.
- **مقیاس لگاریتمی و پاک‌سازی رابط (`LiveChartView.swift` و `ForwardTradeChartView.swift`):** افزودن `useLogScale` (لگاریتمی + ۱۲٪ پدینگ پویا + دکمهٔ شناور «آخرین کندل») و `hidesControlsBar: true` برای حذف دکمه‌های اضافی پایین چارت فوروارد تست، همراه با بارگذاری موازی کندل‌ها.

### ب) بهینه‌سازی چارت زنده و انتقال آزاد بین بخش‌های واچ‌لیست (کامیت `6cbff8f`)
- **فشرده‌سازی هدر چارت زنده (`LiveChartView.swift` و `TradeJournal.swift`):** فشرده‌سازی `controlsHeader`، نوار تایم‌فریم، `activeSignalSummaryBanner` و حالت فشردهٔ `TradePositionLevelsView` و کاهش `fixedHeight` از `430` به `375` تا **محور زمان پایین چارت** بدون اسکرول در صفحهٔ اصلی دیده شود.
- **مقیاس لگاریتمی و پیش‌واکشی در چارت زنده (`LiveChartView.swift`):** فعال‌سازی `useLogScale: !usesServerStyle` در `LiveChartPanel` و افزودن `CandleFeed.prefetch` برای نماد جفت‌شده و ۳ نماد ابتدای نوار سریع.
- **کشیدن و رها کردن آزاد بین بخش‌های واچ‌لیست (`WatchlistViewModel.swift` و `MarketWatchlistScreen.swift`):** تخت‌سازی لیست با `FlatRow` (هدرها با `.moveDisabled(true)`) و یک `.onMove` واحد، همراه با ذخیرهٔ `sectionOverrides` در `UserDefaults` (`structura_market_section_overrides_v1`) تا انتقال نمادها بین `MARKET` / `BUY` / `NOBITEX` (مثلاً `BTC/USDT` از `BUY` به `MARKET`) روی همهٔ نسخه‌های iOS پایدار باشد.

### پ) تعامل کامل چارت واچ‌لیست، چارت مقایسه و چیدمان سریع تأیید/رد (بیلد و اجرا روی گوشی تأیید شده)
- **تعاملی‌کردن کامل چارت واچ‌لیست (`StructuraMarket/Components/MarketCandleChartView.swift`):**
  - افزودن حاشیهٔ راست `rightCandleMargin = 10` و پشتیبانی از `rightOffset` منفی (فضای آینده).
  - کشیدن عمودی روی **محور قیمت (راست)** برای زوم عمودی (`priceScale` بین `0.25` تا `4.0`) + جابه‌جایی عمودی چارت هنگام زوم دستی.
  - کشیدن افقی روی **محور زمان (پایین)** برای زوم افقی (`visibleCount`).
  - پن افقی پیوسته و دوبار ضربه (`double-tap`) برای بازنشانی نما بدون تداخل با اسکرول صفحه.
- **چارت مقایسهٔ جفت‌ارز (`ContentView.swift`):** افزودن `latestPairSignal(for:)` و `bestFallbackTimeframe(excluding:)` در `PairedSignalChartSheet` تا در نبود سیگنال فعال روی تایم‌فریم هم‌نام (مثل `XLM/BTC 5m`) آخرین تحلیل موجود روی سایر تایم‌فریم‌ها یا کش محلی به‌صورت خودکار بارگذاری شود.
- **کوچک‌تر کردن برچسب‌های موبایل (`SignalAnalysis.swift`):** کاهش اندازه در حالت `!serverStyle` (`pillSize = 4.8`، `legPillSize = 4.8`، `otePillSize = 5.3`، پدینگ و تگ محور فشرده‌تر) بدون تغییر تصویر سرور.
- **دکمه‌های تأیید/رد نزدیک‌تر و متن کمتر (`LiveChartView.swift`):** انتقال `تأیید و تلگرام` و `رد (Reject)` (و `ارسال مجدد تلگرام`/`لغو تأیید` برای سیگنال‌های تأییدشده) دقیقاً زیر چارت و جمع‌کردن «مشخصات کامل سیگنال» و جزئیات ریسک داخل `DisclosureGroup` پیش‌فرض بسته.
- **دریافت خودکار تاریخچهٔ کامل کندل‌ها (`LiveChartView.swift`):** در `LiveChartPanel`، اگر قدیمی‌ترین زمان موج/شکست تحلیل از اولین کندل دریافتی قدیمی‌تر باشد (`500` کندل)، به‌صورت خودکار درخواست `includeHistory: true` (`1500` کندل) ارسال می‌شود.

### وضعیت بیلد و اجرا
- `BuildProject` روی `iPhone 13 Pro Max` با **۰ خطا و ۰ هشدار** (`25.56s`) موفق شد و اپلیکیشن با `RunProject` روی گوشی اجرا شد (`PID: 16904`).
## ۶. بهینه‌سازی سرعت (WebSocket زنده + دریافت موازی بورس ایران)
- **WebSocket زنده در `MarketDataService.swift`:** اتصال `BinanceWebSocketProvider` به `MarketDataService` (در حالت زنده `RESTMarketDataProvider`) با پشتیبانی از جفت‌های `USDT` و `BTC` و مدیریت توقف/شروع با `isPollingActive` و `deinit` (REST به‌عنوان پشتیبان باقی ماند).
- **دریافت موازی بورس ایران در `LiveChartView.swift`:** اجرای هم‌زمان `Mofid` و `TSETMC` با `withTaskGroup` در `fetchIranStockCandlesDirectly` برای تایم‌فریم `1d` (انتخاب سریع‌ترین پاسخ معتبر و لغو دیگری).
- **وضعیت:** بیلد روی `iPhone 13 Pro Max` با ۰ خطا و ۰ هشدار (`25.26s`).

## ۷. بهینه‌سازی راه‌اندازی، لایت/دارک مد، آمار ژورنال و تنظیمات کش (کامیت `0560d1a`)
- **بهینه‌سازی WebSocket و لود اولیه (`MarketDataService.swift`, `ContentView.swift`):** استفادهٔ مجدد از `JSONDecoder` و حذف اعلان تکراری `onStateChange` در `BinanceWebSocketProvider`، توقف پولینگ تکراری REST برای جفت‌ارزهای بایننس در زمان اتصال زندهٔ WS (با بازگشت خودکار هنگام قطع)، لود موازی کش دیسکی سیگنال/هشدار با `async let`، حذف `verifyWitnesses` روی کش قدیمی و حفظ تیک‌های زندهٔ WS در `seedHydratedQuote`.
- **آپدیت زندهٔ کندل در چارت (`LiveChartView.swift`):** پچ کردن کندل در حال تشکیل از `MarketDataService.shared.cell(for:)` و کاهش فرکانس پولینگ REST از `5s` به `15s` در زمان اتصال WS.
- **بازطراحی واچ‌لیست و جزئیات نماد (`WatchlistRowView.swift`, `MarketWatchlistScreen.swift`, `MarketWatchlistTab.swift`, `SymbolDetailViewModel.swift`, `SymbolDetailScreen.swift`):** افزودن `MarketSparkline` فشرده، تب‌های واقعی Structura (`نمای کلی`، `سیگنال‌ها`، `ژورنال`، `آمار`)، بازخورد لمسی (`.sensoryFeedback`) و به تعویق انداختن `loadAllTimeChange()` به مدت `450ms`.
- **آمار پیشرفتهٔ ژورنال و مدیریت کش (`TradeJournal.swift`, `ContentView.swift`):** افزودن `PF`، `Max DD`، `Expectancy`، بهترین/بدترین نماد، تفکیک `BOS`/`CHoCH` و نمودار `equityCurveCard`؛ افزودن بخش «وضعیت اتصال و کش» و پاک‌سازی یک‌ضربهٔ کش در `SettingsSheet`.
- **پشتیبانی کامل از Light/Dark Mode:** تطبیق رنگ‌ها در `StructuraMarket` (`MarketTheme.swift`, `MarketSkeleton.swift`, `MarketCandleChartView.swift`, `MarketWatchlistTab.swift`, `SymbolDetailScreen.swift`, `MarketWatchlistScreen.swift`) + `LiveConnectionBadge`.
- **وضعیت:** بیلد با **۰ خطا و ۰ هشدار** و اجرا روی `iPhone 13 Pro Max` (`PID: 17374`).

## ۸. استریم زندهٔ کندل `@kline`، هشدار قیمت محلی و پاک‌سازی `WatchlistView.swift`
- **استریم زندهٔ کندل بایننس (`MarketDataService.swift`, `LiveChartView.swift`):**
  - افزودن `BinanceKlineWebSocket` برای دریافت مستقیم کندل‌های `@kline_<interval>` با پشتیبانی از `1m`, `5m`, `15m`, `30m`, `1h`, `4h`, `1d` و اتصال مجدد نمایی (`1s → 30s`).
  - افزودن `CandleFeed.applyLiveKline(_:)` برای به‌روزرسانی کامل OHLCV و حجم کندل در حال تشکیل و ساخت کندل جدید هنگام تغییر `k.t`.
  - اتصال در `LiveChartPanel` با کاهش فرکانس پولینگ `/api/klines` به `60s` هنگام دریافت زندهٔ `@kline` (و بازگشت خودکار به `15s`/`5s` هنگام قطع یا بی‌تحرکی بیش از `25s`).
- **سیستم هشدار قیمت محلی (`StructuraMarket/Services/PriceAlertStore.swift` و UI):**
  - مدل و استور `PriceAlertStore` با ذخیره‌سازی در `UserDefaults` (`structura_price_alerts_v1`)، فیلتر O(1) با `activeSymbols`، اعلان محلی (`UNUserNotificationCenter`) و بازخورد لمسی.
  - ارزیابی هشدارها در `MarketDataService.flushPendingTicks()`.
  - افزودن دکمهٔ زنگ و `SymbolPriceAlertsSheet` در `SymbolDetailScreen.swift`، دکمهٔ مدیریت همهٔ هشدارها با نشانگر تعداد فعال و `AllPriceAlertsSheet` در `MarketWatchlistScreen.swift` و بنر `PriceAlertToastBanner` روی `TabView` در `ContentView.swift`.
- **پاک‌سازی کدهای مردهٔ `WatchlistView.swift`:** کاهش حجم فایل از `2,165` خط به `701` خط (`-1,464` خط) با حذف ۹ تایپ بلااستفادهٔ قدیمی و حفظ کامل `WatchlistAssetLogoView` و تمام مسیرهای برداری لوگوها.
- **موارد دستی باقی‌مانده (خارج از کد Swift):**
  - **WidgetKit:** نیازمند افزودن Target از نوع Widget Extension و فعال‌سازی App Group در `Signing & Capabilities` داخل رابط Xcode با تیم `P8S7F97828`.
  - **Supabase `forward-journal`:** ابزار `supabase` CLI روی این مک نصب نیست؛ استقرار دستی با `npx supabase functions deploy forward-journal --project-ref mjrubxmysidzcmbvawys --no-verify-jwt` یا از داشبورد Supabase (و خطای سرور `BrsApi HTTP 402`).
- **وضعیت:** بیلد روی `iPhone 13 Pro Max` با **۰ خطا و ۰ هشدار** موفق شد.

## ۹. رفع درصد روزانهٔ چسبنده، بازطراحی اسکلت بارگذاری چارت و برچسب محور قیمت
- **به‌روزرسانی کوتیشن‌های کش‌شده (`StructuraMarket/Services/MarketDataService.swift`):** کوتیشن‌های ذخیره‌شده روی دیسک دیگر بی‌پایان معتبر فرض نمی‌شوند؛ هر نماد در اولین استفاده در هر اجرا (و حداکثر هر ۶۰ ثانیه) از REST دوباره hydrate می‌شود تا `previousClose` قدیمی درصد تغییر «امروز» را خراب نکند؛ قیمت زندهٔ جدیدتر در `seedHydratedQuote` حفظ می‌شود.
- **اسکلت جدید چارت (`StructuraMarket/Components/MarketSkeleton.swift`):** جایگزینی میله‌های خاکستری شبیه هیستوگرام حجم با کندل‌های سایه‌دار سبز/قرمز کم‌رنگ روی موج ملایم، گریدلاین، محور قیمت و زمان هم‌راستا با چارت واقعی. افزودن transition محو در `MarketCandleChartView.swift`.
- **برچسب محور قیمت (`MarketCandleChartView.swift`):** clamp شدن `labelY` تا برچسب‌های بالای محور قیمت نصفه بریده نشوند.
- **وضعیت:** `BuildProject` با موفقیت و پیش‌نمایش اسکلت با RenderPreview بررسی شد.

## ۱۰. واچ‌لیست/نمای کلی، لیست سیگنال‌ها، جزئیات سیگنال و پایداری تب چارت
- **زوم ناحیه‌ای چارت واچ‌لیست (`MarketCandleChartView.swift`):** دکمهٔ «زوم ناحیه‌ای» + کشیدن مستطیل روی محدوده (مثلاً ۶۳k تا ۴۰k) با محاسبهٔ دقیق بازهٔ زمانی و قیمتی، انیمیشن ۶۰fps دستی و دکمهٔ «بازنشانی نما»؛ قفل‌شدن pinch/کراس‌هیر در حالت انتخاب.
- **مینیمال‌سازی نمای کلی و ژورنال (`SymbolDetailViewModel.swift`, `SymbolDetailScreen.swift`):** حذف تب «آمار»، خلاصه‌سازی آمار بازه به یک ردیف سه‌ستونه، ژورنال با کارت سیگنال‌های فعال + خلاصهٔ یک‌خطی نتیجه و ردیف‌های تمیز معاملات.
- **هشدار قیمت محلی (`PriceAlertStore.swift`):** شفاف‌سازی اینکه هشدار قیمت روی همین گوشی (نوتیفیکیشن محلی) است و به ارسال تلگرام سمت سرور متصل نیست.
- **لیست سیگنال‌ها (`ContentView.swift`):** فیلتر پیش‌فرض روی «در انتظار»؛ تغییر تب «اعلان‌ها» به «تلگرام» با توضیح «اعلان‌های ارسال‌شده به تلگرام» و ترتیب تب‌ها: در انتظار / تأیید شده / رد شده / همه / تلگرام.
- **جزئیات سیگنال (`ContentView.swift`, `SignalAnalysis.swift`):**
  - `PairedSignalChartSheet` با `mainSymbol` حالا برای هر ۵ تایم‌فریم، `/api/confluence` را از سرور می‌گیرد و OTE zone/روند/وضعیت جفت را روی چارت و زیر آن نمایش می‌دهد (حتی وقتی سیگنال فعال برای جفت نیست) و دیگر خالی/بدون تحلیل نمی‌ماند.
  - بازنویسی کارت «سطوح کلیدی معامله» با تایل‌های واضح ورود/SL/TP، نشان R:R، نمودار میله‌ای قدرت موج (ایمپالس/اصلاح) و ناحیهٔ OTE؛ بازطراحی `WitnessCompactBar` بدون اسکرول افقی و با ردیف‌های خوانا.
  - رفع ریست/زوم چارت (`LiveChartView.swift`): `zoomChart` با گرد کردن و همگام‌سازی، ریست نما با فریم‌کردن دقیق `viewport.fromTime...toTime` سرور و دکمه‌های بزرگ‌تر.
  - ابزار جدید «قلم آزاد (رسم دستی)» در `DrawingTool.brush` با ذخیرهٔ نقاط (`ChartDrawing.points`)، رسم زندهٔ منحنی نرم روی Canvas، و غیرفعال‌شدن کراس‌هیر نگه‌داشتن در حالت ترسیم.
- **تب چارت زنده (`LiveChartView.swift` `NativeChartsView`):** ذخیرهٔ پایدار نماد، تایم‌فریم (پیش‌فرض ۱۵m)، دسته، آخرین تایم‌فریم غیرایرانی و انتخاب دستی در `@AppStorage`؛ اعتبارسنجی/بازیابی در `sanitizePersistedChartState`؛ افزودن منوی «لایه‌های چارت» با دو کلید پایدار «لایه‌های تحلیل و OTE» و «همسویی بازار و قدرت موج»؛ همگام‌ماندن `activeSignal` با نماد/تایم‌فریم انتخاب‌شده.
- **وضعیت:** `BuildProject` با **۰ خطا** و تنها وارنینگ بی‌ضرر AppIntents tool؛ پیش‌نمایش `SymbolDetailScreen` رندر و بررسی شد؛ پاسخ زندهٔ `/api/confluence` برای OPUSDT/OPBTC 5m تست شد.

## ۱۱. اتصال مستقیم LBank API V3 (فیوچرز)، حذف کامل رله و وضعیت ارتقای حساب (کامیت `2f5dd3e`)
- **حذف کامل رله میانی:** `LBankRelayClient.swift` حذف شد و تمام کدهای مربوط به proxy/relay از `LBankFuturesClient.swift` و `ContentView.swift` پاک شد. (پوشهٔ محلی `relay-server/` برای جلوگیری از ارسال IP خصوصی Tailscale روی دیسک ماند و کامیت نشد.)
- **مهاجرت کامل به LBank API V3 (`openapi.lbank.com`):**
  - مسیر قدیمی `lbkperp.lbank.com/cfd/openApi/v1/prv/*` در سطح OpenResty با `HTTP 403 Forbidden` مسدود بود.
  - پیاده‌سازی امضای V3 (`METHOD\nPATH\nQUERY\nBODY_HASH\nTIMESTAMP_NS\nNONCE` با `HMAC-SHA256` hex کوچک)، هدرهای `ex-api-key`, `ex-timestamp`, `ex-nonce`, `ex-signature`, `ex-client-type: API`.
  - کالیبراسیون زمان با `POST /api/v3/market/time`، قوانین قرارداد با `POST /api/v3/market/symbols`، تست اتصال با `GET /api/v3/account/wallet-balance?category=linear&coins=USDT`، و ثبت سفارش با `POST /api/v3/position/set-leverage` + `POST /api/v3/order/create`.
  - افزودن پیام‌های خطای فارسی (`1710003`, `1710004`, `1710005`–`1710008`, `1710015`, `1710016`, `1710018`, `1710019`, `1710022`)، قابلیت انتخاب متن خطا (`.textSelection(.enabled)`) و تست تشخیصی خودکار ۳ اندپوینت دیگر (`spot`, `positions`, `feeRate`) هنگام دریافت `1710004`/`1710015`.
- **نتیجهٔ تست زنده روی آیفون:**
  - خطاهای `403 openresty` و `1710016` (IP allowlist) با IP ثابت `57.129.162.95` کاملاً برطرف شدند.
  - هر ۴ اندپوینت V3 پاسخ `wallet=1710004 | spot=1710004 | positions=1710004 | feeRate=1710004` دادند؛ چون حساب `LBA7H14008` هنوز روی **موتور معاملاتی قدیمی (V2)** است (کلیدهای V2 روی `api.lbkex.com` همچنان `200` می‌دهند).
- **وضعیت ارتقای حساب LBank:**
  - فرم رسمی ارتقا به V3 برای `LBA7H14008` با موفقیت ثبت شد (`我们已收到您的回答` — حداکثر تا **۴۸ ساعت**).
  - در `Additional Notes` درخواست فعال‌سازی اندپوینت‌های بتای ثبت سفارش (`order/create` و `set-leverage`) برای جلوگیری از `1710018` نیز ثبت شد.
- **مخزن گیت‌هاب جدید:** `https://github.com/MojtabaGHN/structura-trading.git` (شاخهٔ `main`).
- **اقدامات باقی‌مانده روی مک شرکت:**
  1. `git pull` از مخزن جدید و باز کردن `ios/mobite x code app iphone.xcodeproj`.
  2. اطمینان از حذف کلیدهای قدیمی از «API من» در LBank تا ارتقا رد نشود.
  3. بعد از ریدایرکت شدن `https://www.lbank.com/futures/btcusdt` به `/perpetual/btcusdt`، ساخت یک API Key جدید روی **موتور معاملاتی جدید (V3)** با IP ثابت `57.129.162.95` و مجوز خواندن/ترید/فیوچرز (`Withdraw`/`Transfer` خاموش)، ذخیره در اپ و اجرای «تست اتصال به LBank».
  4. در صورت مشاهدهٔ `1710018` هنگام ثبت سفارش، پیگیری فعال‌سازی beta از پشتیبانی/BD صرافی.
  5. بعد از راه‌اندازی نهایی، کلیدهای قدیمی/افشاشده حتماً حذف/چرخانده شوند.

## ۱۲. بازنگری کامل سرعت، تم Crystal Light، درگ تعاملی TP روی چارت، Watchlist، دسته «همه»، و ریست فوروارد تست

### الف) سرعت راه‌اندازی، WebSocket زنده و حذف گلوگاه‌های UI
- **بارگذاری سریع و بدون تأخیر مصنوعی (`ContentView.swift`, `MyApp.swift`, `MarketDataService.swift`):**
  - اضافه شدن `AppAppearanceCache` و `AppMainCoders` در `MyApp.swift`؛ لود هم‌زمان کش قیمت‌ها در شروع اپ (`loadCachedQuotesSynchronously`)؛ حذف تأخیرهای مصنوعی `350ms`/`700ms` هنگام راه‌اندازی با `Task.yield()`.
  - دریافت دسته‌ای `fetchBinance24hrQuotes`، ارسال `openPrice` در تیک‌های WS، پینگ دوره‌ای `schedulePing` برای `BinanceWebSocketProvider` و `BinanceKlineWebSocket`، و cooldown `0.24s` در `MarketPriceFlashModifier` (`MarketTheme.swift`) برای جلوگیری از ایجاد تسک‌های اضافی انیمیشن در ترافیک بالای تیک.
  - کش کردن وضعیت کلیدهای LBank در `LBankExecutionStore.hasConfiguredKeys` (`LBankFuturesClient.swift`) تا فراخوانی هم‌زمان Keychain از داخل `body` در `SettingsSheet` و `LBankTradeCard` حذف شود.
- **تم Crystal Light (`MarketTheme.swift`, `LiveChartView.swift`, `ContentView.swift`):** پشتیبانی کامل از ظاهر «کریستال» (`crystal`) در کنار روشن، تاریک و مطابق دستگاه.

### ب) واچ‌لیست (`Watchlist`)، نوار قیمت پایین و هشدارهای محلی
- تغییر عنوان اصلی صفحه و برچسب تب از «واچ‌لیست» به **`Watchlist`** (`WatchlistViewModel.swift`, `ContentView.swift`).
- تمیزسازی نوار بالای `MarketWatchlistScreen` (حذف آیکون تکراری تنظیمات کنار منوی سه نقطه) و افزودن شیت جست‌وجوی کامل `BottomTickerSymbolPickerSheet` برای «انتخاب نماد دلخواه...» نوار قیمت پایین همراه با هیدراته‌شدن فوری قیمت در `setBottomTickerMode`.
- ارتقای شیت هشدار قیمت محلی (`PriceAlertStore.swift` `SymbolPriceAlertsSheet`): تبدیل خودکار ارقام فارسی/عربی و ممیز `٫`، دکمهٔ پاک‌کردن سریع، دکمهٔ «تأیید» روی کیبورد و پیام موفقیت ثبت.

### پ) چارت زنده (`1D` پیش‌فرض)، پن افقی، دسته «همه» و درگ مستقیم TP روی چارت
- **تایم‌فریم پیش‌فرض روزانه (`1D`):** در `SymbolDetailViewModel`، `NativeChartsView` و `preferredChartTimeframe` مقدار پیش‌فرض باز شدن چارت روی **`1D`** (`"1d"`) تنظیم شد.
- **بهبود درگ افقی چارت (`MarketCandleChartView.swift`):** استفاده از `.highPriorityGesture` و دقیق‌تر کردن ناحیهٔ محور قیمت (`start.x < plotRect.minX` / `start.x > plotRect.maxX`) + تفکیک جهت‌دار درگ افقی و عمودی تا کشیدن چپ‌به‌راست چارت با `ScrollView` یا زوم محور تداخل نکند.
- **دسته بازار «همه» (`LiveChartView.swift`):** اضافه شدن `ChartMarketCategory.all` («همه») به کنترل بازارها در `NativeChartsView` و `ChartSymbolPickerSheet`.
- **درگ مستقیم `⇅ TP` روی چارت (`LiveChartView.swift`, `ContentView.swift`, `LBankFuturesClient.swift`):**
  - رسم دستگیرهٔ `⇅ TP` در `drawForwardPosition` و تشخیص `.dragTarget` در `CandleChartCanvas` با فیدبک لمسی و محدودهٔ ایمن R:R (`0.25x` تا `25x`).
  - همگام‌سازی زندهٔ تارگت درگ‌شده با `SignalDetailSheet` (`customRRRatio` + دکمهٔ «بازنشانی TP»)، `NativeChartsView`، `LBankTradeCard` (محاسبهٔ زندهٔ حجم و سود هدف) و `confirmTrade()`.

### ت) سیگنال‌های OTE، فیوچرز LBank و ریست فوروارد تست
- **رفع باگ جهت سیگنال (`SymbolDetailScreen.swift`):** اصلاح `sig.direction == "long"` به `sig.isBuy` در `signalCard`.
- **بهبود `LBankTradeCard` (`LBankFuturesClient.swift`):** پاک‌سازی `/` و `_` و `-` و فاصله در `normalizedFuturesSymbol`، نرمال‌سازی ارقام فارسی/عربی، دکمهٔ پاک‌کردن و کیبورد «تأیید»، و نمایش علت خطای اتصال هنگام «قطع».
- **ریست فوروارد تست (`TradeJournal.swift`):** افزودن `TradeStore.resetAll` و دکمهٔ ریست با دیالوگ تأیید در `TradesJournalView` (حذف تمام معاملات از سرور + برگرداندن سیگنال‌ها به انتظار + گزینهٔ ریست کامل به همراه پاک‌سازی سوابق LBank).

### وضعیت بیلد
- `BuildProject` پس از تمام تغییرات با **۰ خطا** و `GetBuildLog` (سطح `warning`) با **۰ هشدار** موفق شد.
