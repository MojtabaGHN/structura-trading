# راه‌اندازی سرور واسطه LBank روی Debian 13 (IPv4 ثابت + HTTPS)

این سرویس بدون هیچ پکیج اضافه‌ای (فقط با Python 3 استاندارد Debian 13) اجرا می‌شود و درخواست‌های امضاشدهٔ اپلیکیشن آیفون را فقط از طریق **IPv4 ثابت** سرور (`RELAY_OUTBOUND_FAMILY=ipv4`) به `https://lbkperp.lbank.com` فوروارد می‌کند.

> نکته امنیتی: کلید `Secret Key` صرافی LBank **هرگز** روی این سرور ذخیره نمی‌شود؛ امضای سفارش‌ها داخل آیفون انجام می‌شود و رمز عبور `root` هم داخل اپ ذخیره نمی‌شود.

## راه‌اندازی سریع (یک دستور)

پس از کپی پوشهٔ `relay-server` روی سرور Debian 13:

```bash
cd relay-server
chmod +x setup_debian13.sh && ./setup_debian13.sh
```

این اسکریپت به‌طور خودکار:
1. سرویس `lbank-relay` را با `RELAY_OUTBOUND_FAMILY=ipv4` نصب و فعال می‌کند.
2. **IPv4 عمومی خروجی** سرور (برای Whitelist در پنل LBank) و اتصال مستقیم به `lbkperp.lbank.com` روی IPv4 را تست می‌کند.
3. از طریق `tailscale serve --bg 8787` گواهی **HTTPS معتبر و رایگان** برای iOS می‌گیرد و آدرس `https://<machine>.<tailnet>.ts.net` و `RELAY_TOKEN` را چاپ می‌کند.

## راه‌اندازی دستی

```bash
mkdir -p /opt/lbank-relay
cp lbank_relay.py /opt/lbank-relay/lbank_relay.py
cp lbank-relay.service /etc/systemd/system/lbank-relay.service

TOKEN=$(openssl rand -hex 32)
cat <<EOF > /etc/lbank-relay.env
RELAY_HOST=::
RELAY_PORT=8787
RELAY_TOKEN=$TOKEN
RELAY_OUTBOUND_FAMILY=ipv4
EOF
chmod 600 /etc/lbank-relay.env

systemctl daemon-reload
systemctl enable --now lbank-relay
```

### فعال‌سازی HTTPS برای iOS

* **با Tailscale (پیشنهادی، بدون نیاز به دامنه):**
  ```bash
  tailscale serve --bg 8787
  ```
  سپس آدرس `https://<machine>.<tailnet>.ts.net` را در تنظیمات «سرور واسطه LBank» داخل اپ وارد کنید.

* **با دامنه + Caddy (دسترسی عمومی بدون Tailscale):**
  ```caddyfile
  relay.example.com {
      reverse_proxy 127.0.0.1:8787
  }
  ```

## نکتهٔ مهم دربارهٔ IPv4 ثابت در Vultr

* آدرس `100.68.21.24` فقط IP **خصوصی Tailscale** است و صرافی LBank آن را نمی‌بیند.
* اگر سرور شما روی Vultr فقط IPv6 داشته باشد، چون `lbkperp.lbank.com` در DNS فعلاً فقط رکورد IPv4 (`A`) دارد، حتماً باید روی سرور **IPv4 عمومی** فعال باشد.

## تست سریع

```bash
curl -H "Authorization: Bearer $TOKEN" http://127.0.0.1:8787/health
```

مقدار `outbound_ipv4` همان IP ثابتی است که باید در پنل API صرافی LBank ثبت کنید.

## امنیت

پس از راه‌اندازی، حتماً رمز عبور `root` سرور را تغییر دهید (`passwd`) و در صورت امکان ورود با SSH Key را فعال کنید.
