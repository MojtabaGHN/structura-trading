# Structura iOS App — Project & Chat Handoff

## بیلد آزمایشی آیفون ۱٫۳ (۲۹) · ۳۱ دسامبر ۲۰۲۶

- [گزارش تغییرها و چک‌لیست](docs/RELEASE-1.3-29.md) و [سه نمونهٔ تعاملی](docs/signal-views-fa.html) را ببینید. پایهٔ تغییرات `3a84094` است. قبل از ادامه، شمارهٔ بیلد و وضعیت گیت روی سیستم شرکت بررسی شود.
- سرور در زمان بررسی به درخواست ساختار ۱۵ دقیقهٔ THETABTC، BONKBTC و FLOKIBTC روی `/api/v1/chart/structure` پاسخ ۴۰۴ داد، با اینکه خوراک سیگنال‌ها و سلامت سرور در دسترس بودند. نسخهٔ سرور منتشرشده را با سورس و خروجی Studio تطبیق دهید. در آیفون خطای یک نماد دیگر تمام نمادها را مسدود نمی‌کند. کلید «فیبوی محلی» روی نمودار بدون سیگنال با موج قابل محاسبه فعال می‌شود و به‌تنهایی نشانهٔ ورود نیست.
- نسخهٔ آزمایشی را روی گوشی با بازه‌های زمانی مختلف، جابه‌جایی افقی و تغییر سریع نماد بررسی کنید. هیچ انتشار سرور یا بازیابی دیتابیس در این مرحله انجام نشد.


## تحویل شرکت، ۳۱ دسامبر ۲۰۲۶

روی سیستم شرکت شاخهٔ `main` از مخزن [structura-trading](https://github.com/MojtabaGHN/structura-trading) را با `git pull --ff-only origin main` به‌روز کنید. اگر تغییر محلی دارید ابتدا `git status` را بررسی کنید.

- در `LiveChartView.swift` ابزار رسم ابتدا بسته است و پس از انتخاب جمع می‌شود. دکمهٔ Log، قبلی و بعدی طبق ترتیب نوار نمادهای بازار، حاشیهٔ سمت راست و حفظ نقطهٔ زوم اضافه شدند. محور ریالی از K/M/B استفاده می‌کند. قیمت محاسباتی تغییر نکرده است.
- تحلیل محلی تا تغییر کندل‌ها نگهداری می‌شود. مرتب‌سازی نمادها و رسم چارت محاسبات تکراری کمتری دارد. آخرین بیلد روی iPhone 13 Pro Max اجرا شد. بررسی‌های محلی شامل شش بازهٔ محور، اعتبار کش و ۲۱۰ حالت محاسبهٔ زوم بود. تست لمسی، تعویض سریع نماد و تایم‌فریم، کشیدن حد سود و ضرر و اندازه‌گیری لگ روی دستگاه باقی است.
- AI Studio در پروژهٔ Remix Remix Structura تغییرات خط روند و محور وب را جداگانه انجام داده است. در آخرین بررسی مراحل تست و بیلد محور Done بود و اعمال فایل‌ها ادامه داشت. ورود این نسخهٔ وب به GitHub و انتشار عمومی تأیید نشده است. قبل از همگام‌سازی از خروجی Studio نسخهٔ ZIP بگیرید و اختلاف فایل‌های وب را با main بررسی کنید تا تغییرات آیفون حفظ شوند.

این فایل خلاصه کامل پروژه و تصمیمات چت قبلی است تا روی کامپیوتر خانه بتوانید دقیقاً از همین نقطه ادامه دهید.

## وضعیت ۳۰ دسامبر ۲۰۲۶، بعدازظهر

- اولویت فعلی اتصال نوبیتکس است. تست خواندن حساب با کلید قبلی موفق بود (۶۵ بازار تعهدی تتری و سقف ۲۰ برابر BTC در آن لحظه). کلید جدید از نظر جفت بودن تأیید شد، اما اتصال عمومی هم Timeout داد. پس از رفع مشکل شبکه ابتدا Nobitex-Check.command را اجرا کنید. کلیدها را فقط در ترمینال محلی وارد کنید.
- Nobitex-Margin.command ابزار دستی مک برای سفارش واقعی تعهدی است. سقف ارزش ورود قبل از کارمزد ۱۰ تتر و اهرم ۱ است. تأیید نهایی لازم است. حد سود و ضرر پیوست برای این حساب هنوز تأیید نشده‌اند. در اجرای ناقص تا لغو باقیمانده ممکن است خروج فعال نشود و اجرای حد ضرر محدود تضمین ندارد. هیچ سفارش واقعی در این مرحله ارسال نشد. ابزار به اپ آیفون متصل نیست.
- تست آفلاین امضا و سه تست سفارش موفق بودند. nobitex-depth.csv سه نمونه کوتاه از دفتر عمومی بازار است. اتصال دمو و انتخاب خودکار مسیر اجرا هنوز تکمیل نشده‌اند.
- اصلاح خطوط روند، پاک‌کن تکی، رسم و زوم چارت آیفون بیلد شد. تست روی دستگاه باقی است. بخش‌های پایین‌تر سابقهٔ کار هستند.

## ادامه در شرکت، ۳۰ دسامبر ۲۰۲۶

اول [خلاصهٔ چت شب قبل](ios/CHAT_SUMMARY.md) و [راهنمای MT5](mt5/README.md) را بخوانید. این بخش جایگزین دستورهای قدیمی اتصال در خانه است.

- اولویت بعدی بررسی **Vittaverse (ویتاورس)** روی دموی MT5 و مقایسه با WM Markets است. هنوز بروکر جدید انتخاب نشده است.
- اتصال آیفون و اولین خرید دستی BTC روی حساب آزمایشی `WMMarkets-Demo` با لاگین `20345397` در خانه موفق بود. شمارهٔ قبلی تغییر کرده است. ربات فعلی به همین سرور دمو محدود است.
- ابتدا وضعیت موقعیت قبلی را در MT5 بررسی کنید. سفارش را تکرار نکنید. قبل از انتقال، ربات خانه را از چارت بردارید تا هم‌زمان روی دو مک فعال نباشد. ژورنال، کلیدها و تنظیمات تلگرام محلی‌اند و با Git منتقل نمی‌شوند.
- روی مک شرکت پس از دریافت main، پیش از بیلد آیفون `python3 mt5/configure.py` را با شمارهٔ جدید اجرا کنید. ربات گزارش‌گیری را دوباره کامپایل، نصب و فقط روی یک چارت بارگذاری کنید. راه‌اندازی سرویس، اتصال آیفون به شبکهٔ محلی مک و جفت‌سازی مجدد طبق راهنما انجام شود. برای مشاهدهٔ وضعیت نیازی به فعال‌کردن معاملهٔ خودکار نیست.
- هشدار تلگرام هنوز به تنظیم مقصد و تست تحویل نیاز دارد. نسخهٔ جدید ربات در خانه کامپایل شده ولی بارگذاری مجدد روی چارت تأیید نشده است.
- LBank از اپ حذف شده و کار Hyperliquid متوقف است. بررسی صرافی‌های CoinEx، XT و KCEX برای پوشش حداقل ۲۰۰ رمزارز متفاوت، دسترسی از ایران، API دمو و هزینهٔ اجرا همچنان باز است. هیچ‌کدام انتخاب نشده‌اند.
- نوبیتکس را هم در کنار CoinEx، XT و KCEX بررسی کنیم. تعداد رمزارزهای یکتا را با هدف ۲۰۰ کوین مقایسه کنیم و روی نمادهای مشترک، اسپرد و هزینهٔ اجرای سفارش هم‌اندازه را در چند زمان مختلف بسنجیم. امکان اتصال API و تست دمو هم بررسی شود.

## ۱. لینک‌ها و مسیرهای مهم
- **سرور پابلیش‌شده AI Studio (فعال و عمومی):** `https://remix-remix-structura-6724.ai.studio`
- **ادیتور AI Studio:** `https://ai.studio/apps/dcb948cf-df80-4b8b-973a-593591a42e6e`
- **مخزن گیت‌هاب:** `https://github.com/MojtabaGHN/structura-trading` (شاخه `main`)
- **پروژه Xcode (داخل همین ریپو):** `ios/mobite x code app iphone.xcodeproj`
- **فایل اصلی SwiftUI:** `ios/mobite x code app iphone/ContentView.swift`

## ۲. کارهای انجام‌شده تا الان
1. رفع خطای ATS و لینک ریدایرکت گوگل (`normalizeBaseURL` در `SignalsViewModel`).
2. اتصال مستقیم برنامه آیفون به سرور پابلیش‌شده `https://remix-remix-structura-6724.ai.studio` (با انتقال خودکار آدرس‌های قدیمی مثل `127.0.0.1:3000`).
3. همگام‌سازی **دقیقاً ۱ به ۱** بین لیست **«در انتظار»** در برنامه آیفون و لیست **«سیگنال‌ها»** در صفحه اصلی سایت:
   - دریافت هم‌زمان `/api/telegram/config` و `/api/signals`.
   - حفظ دقیق تعداد، آیتم‌ها و ترتیب جدیدترین سیگنال‌ها (از بالا به پایین بر اساس جدید بودن ورود در سایت).
   - نمایش زمان نسبی ورود (`الان`، `۵د پیش`، ...) و نوار وضعیت سینک زنده.
   - آپدیت خودکار هر ۱۰ ثانیه (بدون بلاک شدن روی `?refresh=1`).
4. تب پیش‌فرض برنامه روی **«در انتظار»** (`.pending`) تنظیم شده است.
5. سرور `server.ts` نیز برای `process.env.PORT` و پاسخ سریع `/api/signals` اصلاح و روی گیت‌هاب پوش شده است.

## ۳. قوانین و ترجیحات کاربر (مهم برای ادامه چت)
- زبان پاسخ‌ها: **فارسی** و خلاصه.
- **هرگز سیگنال‌ها بر اساس تایم‌فریم سورت نشوند** (`1D`/`4H` و...) — همیشه دقیقاً ترتیب لیست «سیگنال‌ها» در سایت پابلیش‌شده (`https://remix-remix-structura-6724.ai.studio`) حفظ شود.
- تب پیش‌فرض برنامه آیفون همیشه **«در انتظار»** باشد.
- توجه: سرور **Preview** داخل ادیتور AI Studio از سرور **Published** (`https://remix-remix-structura-6724.ai.studio`) جداست. برای مقایسه لیست آیفون و سایت، باید سایت پابلیش‌شده باز شود؛ و پس از هر تغییر در ادیتور AI Studio باید دکمه **Publish / Update** زده شود.

## ۴. راهنمای ادامه کار در خانه
1. روی مک خانه پروژه را بگیرید:
   ```bash
   git clone https://github.com/MojtabaGHN/structura-trading.git
   ```
   (یا اگر قبلاً کلون شده: `git pull`)
2. پس از تنظیم حساب محلی، فایل `Xcoodok.xcworkspace` را در Xcode باز کرده و `Cmd + R` بزنید.
3. در چت جدید دستیار Xcode بنویسید: **«فایل HANDOFF.md را بخوان و از همین‌جا ادامه بده»**.

### 2026-12-31 — iOS 1.3 (29)
- Signal badges show aligned witnesses / total and rounded percentage on iOS and web. This is evidence alignment, not a calibrated win probability.
- npm run lint, npm run build, 3 chart framing tests, 34 iOS ForwardServer tests and Xcode BuildProject passed.
- Run node scripts/check-structura-health.mjs and node scripts/check-chart-structure.mjs separately. Public health passed while the chart endpoint returned HTTP 404. Studio export lacked the server handler and geometry builder. Check the published URL again after Studio deployment.
- .github/workflows/operations.yml schedules checks every 10 minutes and a verified Git source bundle daily (14 days). Check Actions runs and notification settings. This does not back up databases, runtime journals or credentials.

### Studio publication follow-up — 2026-12-31
Republished Remix Remix Structura at the existing public URL. The previously missing chart/structure endpoint returned HTTP 200 with populated geometry for BTCUSDT 15m and 1M, ETHUSDT 1w, USDTIR 1d and THETABTC 15m. After the cold start the scanner reported 41 active signals. The first Actions run predates this fix and produced a 496 MB source backup. Studio still showed unpublished changes after deployment, so check UI parity separately before syncing. Do not overwrite iOS from the older Studio export.
