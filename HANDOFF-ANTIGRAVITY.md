# خلاصهٔ چت برای انتقال به Anti Gravity — Structura Trading (۳۱ دسامبر ۲۰۲۶)

> این فایل را کامل بده به دستیار Anti Gravity. مسیر پروژه: `/Users/mojtabaghn/Documents/mobite x code app iphone/xcoodok`
> شاخه: `main` — آخرین commit: `002c6b2`. **تغییرات این چت هنوز commit نشده‌اند** (لیست پایین).

## ۱. وضعیت کلی پروژه

- اپ iOS: `ios/mobite x code app iphone/` (پروژه: `ios/mobite x code app iphone.xcodeproj`، Bundle ID `com.mojtaba.mobitexcode123`، تیم `P8S7F97828`، گواهی معتبر تا ۳۱ دسامبر ۲۰۲۷).
- سرور سیگنال/چارت/تحلیل پابلیش‌شده روی AI Studio: `https://remix-remix-structura-6724.ai.studio` (این مسیر توسط اپ و تست‌های `scripts/` استفاده می‌شود).
- اپ شامل ۴ تب: Watchlist، سیگنال‌ها، چارت، فوروارد تست.
- سه محل معامله (وسنیو) در این چت مدل‌سازی شد:
  1. **نوبیتکس** — معاملات تعهدی واقعی USDT از طریق API امضا‌شده (`NobitexService.swift`).
  2. **WM Markets** — دموی MT5 (ربات `StructuraDemo.mq5` + بریج مک `mt5/bridge.mjs`، کد اتصال `Pairing.txt`).
  3. **Vittaverse** — دموی MT5، همان زیرساخت WM (حساب دمو هنوز ساخته نشده).
- Hyperliquid و LBank قبلاً حذف شده‌اند.

## ۲. کارهایی که در این چت انجام شد

### الف) نوبیتکس (`NobitexService.swift`, `MT5Views.swift`)
- **Secret Key با یک بار ورود ذخیره می‌شود** در `UserDefaults` (کلید `nobitex.margin.secret.v1`، دستگاه‌محلی) و یک کپی Keychain هم برای سازگاری نوشته می‌شود. با «قطع اتصال» پاک می‌شود. در صفحهٔ سفارش دستی اگر متصل نبود، فیلد ورود کلید همان‌جا نشان داده می‌شود.
- **TP/SL اختیاری شد (شبیه MT5):**
  - `NobitexMarginPlan` حالا `tpPrice/slPrice/slLimitPrice` اختیاری دارد، `hasExits` و `liquidationPrice` (تخمین با نرخ کارمزد `positionFeeRate` بازار و maintenance = نصف کارمزد) دارد.
  - اگر TP/SL خالی باشند، `exitOrders` به `/margin/orders/add` فرستاده نمی‌شود.
  - پنجرهٔ پیش‌نمایش/تأیید با متن قرمز هشدار می‌دهد: «⚠️ بدون حد سود و حد ضرر — شروع لیکوئیدیشن حدود X».
  - فقط یکی از TP/SL وارد شود → خطا. دکمه‌های سریع درصدی (`SL 0.5%/TP 1.5%`، `1%/2%`، `2%/4%`) و «پاک کردن TP/SL (بدون حد)» اضافه شد.
  - `NobitexMarginMarket` فیلد `positionFeeRate` گرفت.
- **فرم‌ها:**
  - `NobitexManualOrderSheet` (public شد تا `VenueCenterView` استفاده کند) با فیلد ورود کلید درجا و بخش TP/SL اختیاری.
  - `NobitexSignalTradeCard` هم TP/SL اختیاری و هشدار لیکوئیدیشن دارد (پیش‌فرض از سیگنال پر می‌شود).
  - `NobitexPanel` ساده شد: اتصال/موجودی کل-آزاد-درگیر-اسپات، موقعیت‌های باز، سفارش‌های این نشست، تنظیمات بودجه/اهرم/اسپرد، فهرست بازارها با دکمهٔ سفارش.

### ب) لایهٔ «محل معامله» — فایل جدید `VenueRouting.swift`
- `VenueKind` (`nobitex`, `wm`, `vittaverse`) با عنوان/رنگ/آیکن.
- `VenueAvailability` (`tradeable(symbol)` / `listed(symbol)` / `unsupported`) و `VenueContext` که از `NobitexStore.shared` و `MT5Store.shared` ساخته می‌شود.
- `VenueRoute.nobitexMarginSymbol(for:category:markets:)`: نگاشت هوشمند — `AAVEIRR`→`AAVEUSDT`، `XAUUSD`/فارکس/سهام/`OPBTC`/`BTC.D` → `nil`.
- `VenueFilterContext.availability(kind, for: signal)` برای فیلتر لیست سیگنال‌ها.
- ویوها: `VenueChipsView`، `VenueChip`، `VenueCenterView` (یک صفحه برای وضعیت هر سه مقصد + اتصال نوبیتکس/کد اتصال مک + سفارش سریع نماد).

### ج) نقاط اتصال در UI
- **سیگنال‌ها (`ContentView.swift`):**
  - در `SignalCardRow` چیپ‌های `VenueChipsView` کنار `SignalEvidenceStrip` اضافه شد.
  - در `SignalsListView` ردیف فیلتر «محل معامله: همه / نوبیتکس N / WM N / Vita N» اضافه شد؛ در `SignalsViewModel` پراپرتی `selectedVenueFilter` و اعمال آن در `recomputeDerivedFilters` (سیگنال‌های `.unsupported` حذف). `refreshVenueFilter()` هم اضافه شد.
  - `SignalExecutionCard` بازنویسی شد: به‌جای تیک‌های `mt5.demo.selected` و `nobitex.margin.enabled`، همیشه همهٔ مقصدهای مرتبط نماد را با وضعیت و دکمهٔ «سفارش» (باز کردن `NobitexSignalTradeCard` یا `MT5TradeCard` درجا) + «مدیریت اتصال‌ها» (`VenueCenterView`) نشان می‌دهد.
  - `MT5SettingsView` تیک «استفاده از متاتریدر برای سیگنال‌ها» حذف شد.
  - `SettingsSheet`: بخش «محل‌های معامله» با `venueSummary` (نوبیتکس ✓/— • MT5 ✓/—) و لینک `VenueCenterView`، `MT5SettingsView`، `NobitexPanel`.
- **چارت (`LiveChartView.swift`):** `venueStrip` (چیپ‌های نوبیتکس/WM/Vita برای نماد فعلی) بالای Picker بازار + شیت `showVenueCenter` → `VenueCenterView(initialSymbol: symbol)`.
- **واچ‌لیست:** `WatchlistRowView` چیپ‌ها را زیر نام نماد نشان می‌دهد؛ `WatchlistViewModel.sections` بخش `.nobitex` را از فهرست واقعی `NobitexStore.shared.markets` پر می‌کند (قبلاً لیست ثابت بود).
- `ContentView` با `.onAppear` نوبیتکس را refresh و با `.onChange(of: venueAvailabilityToken)` فیلتر را تازه می‌کند.

### د) دیگر
- باگ هشدار Swift 6 در `NobitexService` (conformance به Decodable در context @concurrent) رفع شد: `NobitexPositionsReply` و `NobitexAddOrderReply` به سطح top-level `nonisolated` منتقل شدند.
- `HANDOFF.md` ریشه با بخش جدید به‌روز شد.
- در ادامه: `NobitexSignalTradeCard` دکمهٔ «حذف TP/SL (سفارش بدون حد)» گرفت و `SignalHeroPrimaryRow` (هدد سیگنال در `SignalDetailSheet`) چیپ‌های محل معامله را زیر ردیف اصلی نشان می‌دهد. آخرین `BuildProject` موفق (۰ خطا، ۱۶٫۸s).
- تست‌ها: `node --test nobitex-margin.test.mjs mt5/bridge.test.mjs` → ۱۳/۱۳ pass. `BuildProject` موفق با ۰ خطا (آخرین بار قبل از آخرین تغییرات UI؛ بعد از همهٔ تغییرات هم بیلد موفق گرفت و بعد دو ویرایش کوچک در `MT5Views.swift` و `VenueRouting.swift` انجام شد — **آخرین بیلد بعد از این دو ویرایش هنوز اجرا نشده**).

## ۳. فایل‌های تغییر یافته (uncommitted)
```
M  HANDOFF.md
A  HANDOFF-ANTIGRAVITY.md (این فایل)
M  ios/mobite x code app iphone/ContentView.swift
M  ios/mobite x code app iphone/LiveChartView.swift
M  ios/mobite x code app iphone/MT5Views.swift
M  ios/mobite x code app iphone/NobitexService.swift
A  ios/mobite x code app iphone/VenueRouting.swift
M  ios/mobite x code app iphone/StructuraMarket/ViewModels/WatchlistViewModel.swift
M  ios/mobite x code app iphone/StructuraMarket/Views/Watchlist/WatchlistRowView.swift
?? public/RPReplay_Final1798530410-small.mp4   (نباید commit شود)
?? skills/                                      (نباید commit شود)
```

## ۴. گام‌های بعدی (به این ترتیب)

1. **بیلد و تست روی `iPhone 13 Pro Max` واقعی (`Cmd+R`)** و بررسی:
   - در تنظیمات → محل‌های معامله → `VenueCenterView`: اتصال نوبیتکس با کلید ذخیره‌شده و نمایش موجودی `50 USDT` (کل/آزاد/اسپات).
   - در سیگنال‌ها: دیده شدن چیپ‌های محل معامله و کار کردن فیلتر «محل معامله».
   - در چارت (مثلاً `BTC/IRR` در تب ریالی): نوار `venueStrip` و `VenueCenterView`.
2. **ثبت سفارش تست واقعی ۱۰ تتر / اهرم ۱×** روی `BTCUSDT` از `NobitexManualOrderSheet`:
   - یک بار با TP/SL (مثلاً `SL 0.5% / TP 1.5%`) و یک بار بدون TP/SL برای دیدن هشدار لیکوئیدیشن.
   - بررسی ثبت صحیح سفارش و `exitOrders` در اپ/سایت نوبیتکس.
   - موارد ناشناخته‌ای که باید با دقت ساختاری پاسخ نوبیتکس تأیید شود: `NobitexMarginPlan.liquidationPrice` تخمینی است؛ فرمت `/users/wallets/list` و `/positions/list` و `/v2/wallets` هنوز در تست‌های اسکریپتی repo پوشش داده نشده‌اند؛ فرض `positionFeeRate=0.0005` برای لیکوئیدیشن باید با تجربهٔ واقعی تنظیم شود.
3. **Vittaverse:** ساخت حساب دمو، ارسال Login + نام دقیق Server → تنظیم با `python3 mt5/configure.py`، کامپایل مجدد `mt5/StructuraDemo.mq5` و اجرای `mt5/StructuraScan.mq5` برای CSV نمادها/اسپردها. هنگام عوض کردن سرور، `StructuraDemoAccount.txt` و `MT5Store.brokerDisplayName` و `isAllowedDemoServer` را بررسی کنید. حسابی که الان بریج روی آن قفل است: WM Markets دمو `20222144` (`wmmarkets-demo`/`vittaverse`+`demo` مجاز).
4. **میان‌بُرهای باقی‌مانده:**
   - در `NobitexSignalTradeCard` فعلاً هشدار لیکوئیدیشن فقط در متن پیش‌نمایش/تأیید است و دکمهٔ «بدون حد ضرر» قرمز تفکیک شده؛ می‌توان تأیید آگاهانه (تیک) هم اضافه کرد.
   - در `SignalExecutionCard` اگر کاربر ژورنال/کلید نوبیتکس ندارد، دکمهٔ «مدیریت اتصال‌ها» باید سریع به `VenueCenterView` هدایت کند (انجام شده).
   - `VenueCornerView` در چارت فقط برای نماد فعلی است؛ می‌توان برای سیگنال‌های چارت هم چیپ اضافه کرد.
   - `WatchlistViewModel.sections` از `@MainActor` و `NobitexStore.shared` استفاده می‌کند؛ اگر `sections` از background صدا زده شود خطای actor می‌دهد (نیاز به `@MainActor` روی متد).
   - فیلتر محل معامله فقط در `filteredSignals` اعمال می‌شود؛ `otherMarketMatchesCount` عمداً برای آن تغییر نکرد.
   - `node --test` تست‌های iOS را پوشش نمی‌دهند؛ منطق `NobitexMarginPlan` بدون تست واحد Swift است — در صورت امکان `XCTest/Swift Testing` اضافه شود.

## ۵. قوانین و ترجیحات کاربر (مهم)
- پاسخ‌ها **کوتاه و فارسی**.
- **هرگز** کلید خصوصی/Secret Key یا رمز بروکر را در چت درخواست یا ذخیره نکنید.
- `public/RPReplay_Final1798530410-small.mp4` و `skills/` نباید commit شوند.
- ترتیب سیگنال‌ها در لیست بر اساس ترتیب سرور است و نباید بر اساس تایم‌فریم مرتب شود.
- تب پیش‌فرض سیگنال‌ها «در انتظار» است.
- تا وقتی کاربر درخواست نکرده commit/push انجام نشود.
- فایل‌های `mt5/*.mq5` و `mt5/bridge.mjs` با `0 errors, 0 warnings` کامپایل/تست شده‌اند؛ ساختار چندنمادی/چندبروکری دارند.
