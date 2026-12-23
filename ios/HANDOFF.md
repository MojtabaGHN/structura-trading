# ادامه پروژه Structura Trading

## باز کردن پروژه در مک دیگر

- مخزن: https://github.com/MojtabaGHN/structura-trading ، شاخه `main`.
- اگر پروژه قبلاً دریافت شده: در ریشه آن `git pull --ff-only origin main` را اجرا کنید. اگر آدرس قدیمی است، اول `git remote set-url origin https://github.com/MojtabaGHN/structura-trading.git` را اجرا کنید.
- اگر پروژه وجود ندارد: `git clone https://github.com/MojtabaGHN/structura-trading.git`.
- پروژه Xcode: `ios/mobite x code app iphone.xcodeproj`. نسخه فعلی اپ در `CHANGELOG.md` و `CHAT_SUMMARY.md` ثبت شده است.
- برای ادامه کار در گفت‌وگو یا Xcode بنویسید: «فایل `ios/HANDOFF.md` و `ios/CHAT_SUMMARY.md` را بخوان و ادامه بده».

## وضعیت و رفتار فعلی

- **خلاصه آخرین گفت‌وگو:** جزئیات کامل تغییرات اخیر، تصمیمات فنی و وضعیت بورس ایران در فایل `ios/CHAT_SUMMARY.md` ذخیره شده است.
- **تب اعلان‌ها و ژورنال آنلاین:**
  - اندپوینت `GET /api/forward/alerts` در `ios/ForwardServer/cloud-journal.mjs` و تست آن در `cloud-journal.test.mjs` اضافه و با `node --test` پاس شده است (۲/۲).
  - در اپ iOS (`ForwardServerClient.swift` و `ContentView.swift`) تب «اعلان‌ها» برای مشاهده تاریخچه اعلان‌های تلگرام اضافه شده است.
- **آماده‌سازی بورس ایران (`iran_stocks`) روی تایم‌فریم `1d`:**
  - ۱۰ نماد (`فولاد`, `فملی`, `شستا`, `فارس`, `شبندر`, `شپنا`, `وبملت`, `وتجارت`, `خودرو`, `خساپا`) سمت iOS با فرمت ریال، چیدمان راست‌به‌چپ، باکس فیلتر «بورس ایران» و منوی چارت آماده و بیلد شده‌اند.
  - کلید سرویس `BrsApi.ir` فقط در Secrets سرویس AI Studio (`BRSAPI_KEY`) ثبت شده و تغییر سرور سمت AI Studio در انتظار اتمام و **Publish** توسط کاربر است تا تست زنده انجام شود. هیچ کلیدی در Git ذخیره نشود.
- **بهینه‌سازی سرعت و روانی اپ آیفون:**
  - حذف دانلود اجباری `chart.png` هنگام باز کردن جزئیات سیگنال و بارگذاری تنبل در `FullscreenChartSheet` فقط هنگام لمس دکمه «تصویر سرور».
  - پیش‌بارگذاری پس‌زمینه ۴ سیگنال بالای لیست، یکی‌سازی درخواست‌های هم‌زمان (`in-flight`) کندل و تحلیل، کاهش حجم استعلام قیمت هنگام تأیید معامله با `limit=5`، و کش کردن تقویم شمسی و آمار دسته‌بندی بازار.
  - بیلد Xcode با **۰ خطا و ۰ هشدار** تأیید شده است.
- **مورد باز بعدی (چارت فوروارد پس از خروج از OTE):**
  - در `ForwardTradeChartView.swift` وقتی سیگنال از لیست فعال AI Studio خارج می‌شود، درخواست `chart.png` و `mode=auto` با `404` خطا می‌دهند. راه‌حل کم‌مصرف پیشنهادی: ذخیره همان JSON تحلیل (~۲–۵ KB) در لحظه تأیید معامله (محلی + داخل `snapshot` موجود) و حذف وابستگی نمایش به `chart.png` سرور برای معاملات منقضی‌شده.
- **سایر موارد تاریخچه قبلی:**
  - اعلان سیگنال در Supabase با `signal-worker` و زمان‌بندی دقیقه‌ای، آرشیو `signal_observations`، گزارش `signal_strategy_report` و گواه چندگانه (`MULTI-WITNESS.md`) طبق وضعیت قبلی فعال‌اند.
  - وضعیت برد/باخت سرور مبتنی بر کندل پنج‌دقیقه‌ای است (برای بورس ایران `1d` تنظیم خواهد شد)؛ ریسک‌فری هنوز پیاده‌سازی نشده است.

## سرویس‌ها و بررسی قبل از ادامه

- **آدرس عمومی Structura (AI Studio):** https://remix-remix-structura-6724.ai.studio — **توجه:** AI Studio روی کد `server.ts` داخل فضای ابری خودش اجرا می‌شود و به فایل `server.ts` محلی مک متصل نیست؛ تغییرات AI Studio فقط پس از **Publish** روی سرور عمومی فعال می‌شوند.
- **ژورنال آنلاین (Supabase):** تابع `forward-journal` در `ios/ForwardServer/` و `ios/supabase/functions/forward-journal/`. اطلاعات دسترسی را هرگز در گفتگو یا Git ثبت نکنید.
- برای بهترین سرعت اجرا روی گوشی، هنگام نصب از Xcode حالت **Release** و کابل USB توصیه می‌شود.
