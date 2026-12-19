# Structura iOS App — Project & Chat Handoff

این فایل خلاصه کامل پروژه و تصمیمات چت قبلی است تا روی آی‌مک دفتر (یا هر مک دیگری) بتوانید دقیقاً از همین نقطه ادامه دهید.

## ۱. لینک‌ها و مسیرهای مهم
- **سرور پابلیش‌شده AI Studio (فعال و عمومی):** `https://remix-remix-structura-6724.ai.studio`
- **ادیتور AI Studio:** `https://ai.studio/apps/dcb948cf-df80-4b8b-973a-593591a42e6e`
- **مخزن گیت‌هاب:** `https://github.com/MojtabaGHN/xcoodok` (شاخه `main`)
- **پروژه Xcode (داخل همین ریپو):** `ios/mobite x code app iphone.xcodeproj`
- **فایل اصلی SwiftUI:** `ios/mobite x code app iphone/ContentView.swift`
- **آیکون برنامه:** `ios/mobite x code app iphone/Assets.xcassets/App Icon.appiconset/` (در تنظیمات Xcode نام ست آیکون با فاصله و به صورت `"App Icon"` ثبت شده است — نام پوشه را تغییر ندهید).

## ۲. کارهای انجام‌شده تا الان
1. **اتصال مستقیم و پایدار به سرور پابلیش‌شده:**
   - رفع خطای ATS و لینک ریدایرکت گوگل (`normalizeBaseURL` در `SignalsViewModel`).
   - اتصال مستقیم برنامه آیفون به `https://remix-remix-structura-6724.ai.studio` (بدون نیاز به باز بودن مرورگر AI Studio).
2. **همگام‌سازی زنده هر ۵ ثانیه (دقیقاً ۱ به ۱ با سایت):**
   - `SignalsViewModel.syncIntervalSeconds = 5` با هدرهای `Cache-Control: no-cache, no-store` و پارامتر `?_t=<ms>` برای جلوگیری از کش قدیمی.
   - دریافت هم‌زمان `/api/telegram/config` و `/api/signals` و حفظ دقیق تعداد و ترتیب جدیدترین سیگنال‌ها در تب پیش‌فرض **«در انتظار»** (`.pending`).
   - نمایش وضعیت اسکن سرور (`MainPageSyncConfig`: `isScanning`, `lastScanAt`, `autoScanEnabled`) و زمان دقیق آخرین بروزرسانی (با ثانیه) در نوار بالا.
   - جداسازی رفرش سریع (`forceScan: false`) از اسکن کامل بازار (`forceScan: true` داخل تنظیمات `SettingsSheet`).
3. **ارسال خودکار سیگنال‌های تأییدشده به تلگرام:**
   - هنگام زدن دکمه **«تأیید و تلگرام»** در `SignalDetailSheet`، پس از ثبت تصمیم روی `/api/signals/{id}/decision`، اگر سرور خودش پیام تلگرام را نفرستاده باشد (`telegramSent != true`)، برنامه خودکار `POST /api/ote-scanner/notify-hit` را با `{ hitId, confirmed: true, note }` صدا می‌زند.
   - نمایش بنر سبز وضعیت ارسال و اضافه شدن دکمه **«ارسال مجدد به تلگرام»** برای سیگنال‌های تأییدشده.
4. **آیکون اختصاصی برنامه آیفون:**
   - طراحی و اضافه‌کردن آیکون 1024×1024 در `Assets.xcassets/App Icon.appiconset/AppIcon-1024.png` و اتصال کامل به target.
5. **نمایش تمام‌صفحه/زوم چارت و چارت زنده داخل اپ:**
   - با لمس عکس چارت در `SignalDetailSheet` (یا دکمه **«تمام‌صفحه و زوم»**)، صفحه `FullscreenChartSheet` با پس‌زمینه مشکی، زوم دو انگشتی تا ۵x، جابه‌جایی (Pan) و دوبار ضربه برای زوم/بازنشانی باز می‌شود.
   - دکمه **«مشاهده چارت زنده»** زیر عکس چارت، چارت زنده و تعاملی سایت Structura را با `SafariWebView` (`SFSafariViewController`) مستقیم داخل برنامه باز می‌کند.
   - اضافه شدن cache-busting (`_t`) به `chartURL(for:cacheBuster:)` برای دریافت آخرین نسخه عکس `chart.png` هنگام باز کردن جزئیات هر سیگنال.
6. **وضعیت نسخه سرور AI Studio در آخرین بررسی:**
   - آخرین نسخه Deployشده روی `https://remix-remix-structura-6724.ai.studio` نسخه **`v49`** بود (باندل `index-CiEc9VXN.js` با همگام‌سازی ۵ ثانیه‌ای `no-store`).

## ۳. قوانین و ترجیحات کاربر (مهم برای ادامه چت)
- زبان پاسخ‌ها: **فارسی** و خلاصه.
- **هرگز سیگنال‌ها بر اساس تایم‌فریم سورت نشوند** (`1D`/`4H` و...) — همیشه دقیقاً ترتیب لیست «سیگنال‌ها» در سایت پابلیش‌شده (`https://remix-remix-structura-6724.ai.studio`) حفظ شود.
- تب پیش‌فرض برنامه آیفون همیشه **«در انتظار»** باشد.
- تغییرات در ادیتور **Preview** داخل AI Studio تا زمانی که دکمه **Deploy / Share** زده نشود، روی آدرس `https://remix-remix-structura-6724.ai.studio` و برنامه آیفون اعمال نمی‌شود.
- نکته فنی: در صورت تغییر در AI Studio روی وضوح عکس `chart.png` (بزرگ‌تر کردن فونت برچسب‌ها و زوم خودکار روی ناحیه OTE و علت سیگنال)، پس از Deploy خودکار در برنامه آیفون نمایش داده می‌شود.

## ۴. راهنمای ادامه کار روی آی‌مک دفتر
1. در ترمینال آی‌مک وارد پوشه پروژه شوید و آخرین تغییرات را بگیرید:
   ```bash
   git pull origin main
   ```
   (اگر پروژه روی آی‌مک نیست: `git clone https://github.com/MojtabaGHN/xcoodok.git`)
2. فایل `ios/mobite x code app iphone.xcodeproj` را در Xcode باز کرده و با **`Cmd + R`** روی آیفون اجرا کنید.
3. در چت جدید دستیار Xcode بنویسید: **«فایل HANDOFF.md را بخوان و از همین‌جا ادامه بده»**.
