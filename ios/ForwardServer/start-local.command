#!/bin/zsh
set -euo pipefail
umask 077

task_script_dir=${0:A:h}
task_project_dir=${task_script_dir:h:h}
task_data_dir="$HOME/Library/Application Support/Structura Forward"
task_token_file="$task_data_dir/api-token.txt"

cd "$task_project_dir"
if ! command -v node >/dev/null 2>&1 || [[ ! -d node_modules/tsx ]]; then
    print 'Node.js و وابستگی‌های پروژه لازم هستند. لطفاً از دستیار کمک بگیرید.'
    read -r '?برای بستن Enter بزنید.'
    exit 1
fi
if ! node -e "require('node:sqlite')" >/dev/null 2>&1; then
    print 'نسخهٔ Node.js باید از SQLite داخلی پشتیبانی کند (نسخهٔ ۲۲.۱۳ یا جدیدتر).'
    read -r '?برای بستن Enter بزنید.'
    exit 1
fi

task_market_status=$(curl -sS -m 5 -o /dev/null -w '%{http_code}' 'https://data-api.binance.vision/api/v3/time' 2>/dev/null || true)
if [[ "$task_market_status" != 200 ]]; then
    print 'هشدار: اتصال به منبع اصلی قیمت برقرار نشد؛ سرویس ممکن است نتواند معامله‌ها را بررسی کند.'
fi

mkdir -p "$task_data_dir"
chmod 700 "$task_data_dir"
node - "$task_token_file" <<'NODE'
const fs = require('node:fs');
const crypto = require('node:crypto');
const file = process.argv[2];
try { fs.writeFileSync(file, crypto.randomBytes(32).toString('base64url'), { flag: 'wx', mode: 0o600 }); }
catch (error) { if (error.code !== 'EEXIST') throw error; }
fs.chmodSync(file, 0o600);
NODE

print ''
print 'این پنجره باید باز بماند و مک به اینترنت متصل باشد.'
print 'کلید اتصال زیر را فقط در تنظیمات برنامهٔ آیفون وارد کنید و در چت نفرستید:'
cat "$task_token_file"
print ''
print ''
print 'برای دریافت اعلان‌ها، اطلاعات ربات تلگرام را وارد کنید؛ برای رد شدن Enter بزنید.'
read -rs 'task_bot_token?توکن ربات: '
print ''
if [[ -n "$task_bot_token" ]]; then
    read -r 'task_chat_id?Chat ID: '
    export TELEGRAM_BOT_TOKEN="$task_bot_token"
    export TELEGRAM_CHAT_ID="$task_chat_id"
else
    unset TELEGRAM_BOT_TOKEN TELEGRAM_CHAT_ID
    print 'تلگرام تنظیم نشد؛ اعلان‌ها در صف می‌مانند.'
fi
unset task_bot_token

if [[ -z "${FORWARD_SUPABASE_SECRET_KEY:-}" ]]; then
    print 'برای همگام‌سازی آنلاین، کلید محرمانهٔ Supabase را وارد کنید. برای رد شدن Enter بزنید.'
    read -rs 'task_supabase_key?Supabase secret key: '
    print ''
    if [[ -n "$task_supabase_key" ]]; then
        export FORWARD_SUPABASE_SECRET_KEY="$task_supabase_key"
    fi
    unset task_supabase_key
fi
if [[ -n "${FORWARD_SUPABASE_SECRET_KEY:-}" ]]; then
    export FORWARD_SUPABASE_URL="${FORWARD_SUPABASE_URL:-https://mjrubxmysidzcmbvawys.supabase.co}"
fi

export FORWARD_API_TOKEN="$(<"$task_token_file")"
export FORWARD_DB_PATH="$task_data_dir/trades.sqlite"
export FORWARD_ONLY=1
export NODE_ENV=production
export PORT=3000

print 'در حال اجرای سرویس محلی روی 127.0.0.1:3000 ...'
print 'برای توقف Ctrl+C بزنید. اتصال امن آیفون از طریق Tailscale جداگانه تنظیم می‌شود.'
exec caffeinate -i node --import tsx server.ts
