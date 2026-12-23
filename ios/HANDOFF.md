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
  - بیلد Xcode (`BuildProject`) با **۰ خطا و ۰ هشدار** موفق بوده است.
  - تست‌های سرور ژورنال (`node --test ForwardServer/*.test.mjs`) با **۳۰/۳۰ پاس** تأیید شده‌اند.
- **ژورنال آنلاین بدون اشغال حافظه آیفون (Auto-Pruned Frozen Analysis):**
  - به جای ذخیره دائمی فایل یا تصویر روی آیفون، تحلیل سبک JSON (~۵ تا ۱۲ KB، بدون PNG) در لحظه تأیید معامله به Supabase ارسال و فقط تا زمانی که معامله `open` است (حداکثر ۱۴ روز) نگه داشته می‌شود.
  - لیست معاملات (`GET /api/forward/trades`) سبک باقی می‌ماند (`stripFrozenAnalysis`) و تحلیل فریز شده فقط هنگام باز کردن معامله باز از `GET /api/forward/analysis?signalId=...` دریافت می‌شود.
  - به محض ثبت نتیجه (`target` یا `stop`) یا گذشت ۱۴ روز، تحلیل فریز شده به‌صورت خودکار از رکورد Supabase پاک می‌شود (`cloud-journal.mjs`).
  - در iOS کش فقط در حافظه RAM است (`FrozenMemoryCache` با سقف ۱۲ مورد) و پوشه‌های کش قدیمی (`FrozenAnalysis` و `TradeOutcomeCandles`) یک‌بار هنگام اجرا از حافظه آیفون پاک می‌شوند؛ همچنین بخش `تصویر تحلیل سرور` در معاملات بسته‌شده یا سیگنال‌های منقضی‌شده (`404`) خودکار مخفی می‌شود.
- **پشتیبانی کامل از بورس ایران (`iran_stocks`) روی تایم‌فریم `1d`:**
  - سمت سرور ژورنال و ارزیاب (`cloud-journal.mjs` و `trade-evaluator.mjs`): پذیرش نمادهای فارسی (`فولاد` و ...)، تشخیص خودکار بازه `1d`، نادیده گرفتن شکاف‌های تعطیلات پنج‌شنبه و جمعه و تحمل قدیمی بودن کندل تا ۷ روز.
  - سمت iOS (`ForwardTradeChartView.swift`، `TradeJournal.swift`، `ContentView.swift`، `LiveChartView.swift`، `SignalAnalysis.swift`): بررسی نتیجه مستقیم روی کندل روزانه `1d` بدون درخواست کندل ۵ دقیقه‌ای، فرمت ریالی، دسته‌بندی «بورس ایران» و منوی سریع چارت.
  - **وضعیت فعلی AI Studio برای بورس ایران:** سرور AI Studio تغییر داده شده ولی در تست زنده اندپوینت `/api/klines?symbol=فولاد&interval=1d&limit=5` پیام `BrsApi HTTP 402` برمی‌گرداند (نیاز به بررسی اشتراک/سهمیه پنل `BrsApi.ir` برای `BRSAPI_KEY`)؛ بنابراین فعلاً در فید زنده `iran: 0` است.
- **نمایش فشرده‌تر گواه (`Witness`) و بهبود چارت جفت‌سیگنال (`PairedSignalChartSheet`):**
  - نوار فشرده گواه در جزئیات سیگنال و نمایش تک‌خطی در کارت لیست، همراه با نوار انتخاب تایم‌فریم و نمایش هندسه `waiting_ote` در چارت گواه/BTC.
- **اقدام لازم برای فعال‌سازی تغییرات روی Supabase:**
  - اجرای دستور دیپلوی روی مک دارای دسترسی Supabase CLI (یا از داشبورد Supabase):
    `supabase functions deploy forward-journal --project-ref mjrubxmysidzcmbvawys --no-verify-jwt`

## سرویس‌ها و بررسی قبل از ادامه

- **آدرس عمومی Structura (AI Studio):** https://remix-remix-structura-6724.ai.studio — **توجه:** AI Studio روی کد `server.ts` داخل فضای ابری خودش اجرا می‌شود و به فایل `server.ts` محلی مک متصل نیست؛ تغییرات AI Studio فقط پس از **Publish** روی سرور عمومی فعال می‌شوند.
- **ژورنال آنلاین (Supabase):** تابع `forward-journal` در `ios/ForwardServer/` و `ios/supabase/functions/forward-journal/`. اطلاعات دسترسی را هرگز در گفتگو یا Git ثبت نکنید.
- برای بهترین سرعت اجرا روی گوشی، هنگام نصب از Xcode حالت **Release** و کابل USB توصیه می‌شود.
