#!/usr/bin/env bash
set -euo pipefail

# Turnkey installer for Structura LBank Static-IPv4 Relay on Debian 13.
# Run as root from inside the relay-server/ directory:
#   chmod +x setup_debian13.sh && ./setup_debian13.sh

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="/etc/lbank-relay.env"
SERVICE_DST="/etc/systemd/system/lbank-relay.service"
APP_DIR="/opt/lbank-relay"
APP_DST="$APP_DIR/lbank_relay.py"
PORT="${RELAY_PORT:-8787}"

if [[ "${EUID}" -ne 0 ]]; then
  echo "ERROR: لطفاً این اسکریپت را با root اجرا کنید."
  exit 1
fi

for f in "$SCRIPT_DIR/lbank_relay.py" "$SCRIPT_DIR/lbank-relay.service"; do
  if [[ ! -f "$f" ]]; then
    echo "ERROR: فایل پیدا نشد: $f"
    exit 1
  fi
done

echo "==> 1) نصب فایل‌های سرویس در $APP_DIR"
mkdir -p "$APP_DIR"
install -m 755 "$SCRIPT_DIR/lbank_relay.py" "$APP_DST"
install -m 644 "$SCRIPT_DIR/lbank-relay.service" "$SERVICE_DST"

echo "==> 2) تنظیم محیطی (IPv4 ثابت برای ارتباط با LBank)"
TOKEN=""
if [[ -f "$ENV_FILE" ]]; then
  TOKEN="$(grep -E '^RELAY_TOKEN=' "$ENV_FILE" | head -n1 | cut -d= -f2- || true)"
fi
if [[ ${#TOKEN} -lt 16 ]]; then
  TOKEN="$(openssl rand -hex 32)"
fi

cat <<EOF > "$ENV_FILE"
RELAY_HOST=::
RELAY_PORT=$PORT
RELAY_TOKEN=$TOKEN
RELAY_OUTBOUND_FAMILY=ipv4
EOF
chmod 600 "$ENV_FILE"

echo "==> 3) راه‌اندازی سرویس systemd"
systemctl daemon-reload
systemctl enable --now lbank-relay
sleep 1
systemctl is-active --quiet lbank-relay && echo "    OK: lbank-relay فعال است."

echo "==> 4) بررسی IPv4 عمومی خروجی سرور (برای ثبت در پنل LBank)"
PUBLIC_IPV4="$(curl -4 -fsS --max-time 8 https://api4.ipify.org || true)"
if [[ -n "$PUBLIC_IPV4" ]]; then
  echo "    Public IPv4: $PUBLIC_IPV4"
else
  echo "    WARNING: این سرور IPv4 عمومی خروجی ندارد!"
  echo "    آدرس 100.68.21.24 فقط IP خصوصی Tailscale است و LBank آن را نمی‌بیند."
  echo "    در پنل Vultr باید یک IPv4 عمومی روی این سرور فعال کنید (یا روی سروری با IPv4 عمومی نصب کنید)."
fi

echo "==> 5) تست اتصال مستقیم به LBank از طریق IPv4"
LBANK_RESP="$(curl -4 -fsS --max-time 10 https://lbkperp.lbank.com/cfd/openApi/v1/pub/getTime || true)"
if [[ -n "$LBANK_RESP" ]]; then
  echo "    OK: پاسخ LBank دریافت شد -> $LBANK_RESP"
else
  echo "    WARNING: اتصال IPv4 به lbkperp.lbank.com برقرار نشد!"
fi

echo "==> 6) تست اندپوینت داخلی /health"
HEALTH_RESP="$(curl -fsS --max-time 12 -H "Authorization: Bearer $TOKEN" "http://127.0.0.1:${PORT}/health" || true)"
echo "    $HEALTH_RESP"

echo "==> 7) فعال‌سازی HTTPS رایگان و معتبر برای iOS با Tailscale Serve"
HTTPS_URL=""
if command -v tailscale >/dev/null 2>&1; then
  tailscale serve --bg "$PORT" || true
  TS_HOST="$(tailscale status --json 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("Self",{}).get("DNSName","").rstrip("."))' 2>/dev/null || true)"
  if [[ -n "$TS_HOST" ]]; then
    HTTPS_URL="https://${TS_HOST}"
  fi
else
  echo "    INFO: tailscale نصب نیست؛ اگر HTTPS عمومی می‌خواهید، دامنه + Caddy تنظیم کنید."
fi

echo ""
echo "=========================================================="
echo "راه‌اندازی تمام شد. این مقادیر را وارد کنید:"
if [[ -n "$HTTPS_URL" ]]; then
  echo "  آدرس سرور واسطه (در اپ iOS):   $HTTPS_URL"
else
  echo "  آدرس سرور واسطه (در اپ iOS):   خروجی tailscale serve status را وارد کنید"
fi
echo "  توکن سرور واسطه (در اپ iOS):   $TOKEN"
if [[ -n "$PUBLIC_IPV4" ]]; then
  echo "  IP ثابت IPv4 (در پنل LBank):   $PUBLIC_IPV4"
fi
echo "=========================================================="
echo "نکته امنیتی: پس از اتمام کار، رمز root سرور را با دستور passwd عوض کنید."
