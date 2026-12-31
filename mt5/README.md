# اتصال آزمایشی Structura به متاتریدر ۵ (Vittaverse / WM Markets)

این اتصال برای حساب هج دلاری دمو روی **Vittaverse Demo** یا **WM Markets Demo** ساخته شده است و همهٔ نمادهای کریپتو، طلا/نقره (`XAUUSD`, `XAGUSD`) و جفت‌ارزهای اصلی فارکسِ فعال روی بروکر را پشتیبانی می‌کند. اسکنر [`StructuraScan.mq5`](StructuraScan.mq5) مستقل از ربات است.

## راه‌اندازی روی مک

۱. از ریشهٔ پروژه ابتدا `python3 mt5/configure.py` را اجرا کنید و شمارهٔ حساب دمو (و در صورت نیاز نام سرور مثل `Vittaverse-Demo`) را وارد کنید. هر دو فایل `StructuraAccount.mqh` و `StructuraDemo.mq5` را در `MQL5/Experts` قرار دهید و با MetaEditor کامپایل کنید. از ریشهٔ پروژه با Node 26 و Python 3 دستور `python3 mt5/install.py` را اجرا کنید. این کار سرویس محلی کاربر را نصب می‌کند.

۲. در MT5 به حساب دمو وارد شوید. از Tools → Options → Expert Advisors گزینهٔ Allow WebRequest for listed URL را فعال کنید و نشانی زیر را اضافه کنید:

`http://127.0.0.1:18765`

۳. در Navigator روی Expert Advisors راست‌کلیک کنید و Refresh را بزنید. ربات `StructuraDemo` را فقط روی یک نمودار قرار دهید. برای اسکن کامل نمادهای ویتاورس می‌توانید اسکریپت `StructuraScan` را از پوشهٔ Scripts روی چارت بیندازید تا فایل CSV در `MQL5/Files/` ساخته شود.

۴. در Finder با Shift + Command + G مسیر زیر را باز کنید و کد `Pairing.txt` را در تنظیمات متاتریدر آیفون وارد کنید:

`~/Library/Application Support/StructuraDemo/Pairing.txt`

۵. دسترسی شبکهٔ محلی را برای اپ مجاز کنید. برای تست سفارش، روی حساب دمو گزینهٔ Algo Trading را فعال کنید.

## محدودیت‌ها و بازیابی

- سقف ریسک هدف ۵۰ دلار، سقف اسپرد ۰٫۱۵٪ و مهلت دریافت دستور ۱۲ ثانیه است. قیمت و حجم با دقت `tick` و `digits` واقعی هر نماد روی بروکر بررسی می‌شود.
- سرویس مک:
  - راه‌اندازی مجدد: `launchctl kickstart -k gui/$(id -u)/com.structura.mt5demo`
  - توقف: `launchctl bootout gui/$(id -u)/com.structura.mt5demo`
- آزمون‌های آفلاین: `node --test mt5/bridge.test.mjs`
