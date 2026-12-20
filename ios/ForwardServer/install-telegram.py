from pathlib import Path
import hashlib
import os
import shutil
import tempfile

workspace = Path(__file__).resolve().parent
project = workspace.parent.parent
destination = project / "forward-server"
expected = {
    "trade-service.mjs": "cec075480a188153a8dee0dca9607f3e569e30172c472faf084e37c514716893",
    "trade-store.mjs": "69387f78c91e946a49f31d8dbdd9d2b8cacd76fdd725d3948a7f9ba37bded0d4",
}
for name, digest in expected.items():
    if hashlib.sha256((destination / name).read_bytes()).hexdigest() != digest:
        raise SystemExit(f"Installation stopped: {name} has changed since review.")
server = project / "server.ts"
source = server.read_text(encoding="utf-8")
marker = "      validSymbol: (symbol: unknown) => typeof symbol === 'string' && Object.hasOwn(SYMBOL_MAP, symbol),\n"
if source.count(marker) != 1:
    raise SystemExit("Installation stopped: forward service marker has changed.")
replacement = marker + '''      notify: async (item: { event: string; snapshot: { ticker?: string; symbol: string; direction: string; entryPrice: number; stopLoss: number; takeProfit: number }; reason?: string }) => {
        if (!isTelegramConfigured()) return { ok: false, error: 'Telegram is not configured' };
        const label = item.event === 'target' ? '✅ تارگت ثبت شد' : item.event === 'stop' ? '🛑 حد ضرر ثبت شد' : '⚠️ نتیجه نیاز به بررسی دارد';
        const name = escapeHtml(item.snapshot.ticker || item.snapshot.symbol);
        const side = item.snapshot.direction === 'bullish' ? 'خرید' : 'فروش';
        const lines = [
          `<b>فوروارد تست: ${label}</b>`,
          `${name} · ${side}`,
          `Entry: ${item.snapshot.entryPrice}`,
          `SL: ${item.snapshot.stopLoss}`,
          `TP: ${item.snapshot.takeProfit}`,
        ];
        if (item.event === 'unresolved') lines.push('ترتیب برخورد یا تاریخچه قیمت نامشخص است.');
        return sendTelegramMessage(telegramState.botToken, telegramState.chatId, lines.join('\\n'), { inline_keyboard: [] });
      },
'''
updated = source.replace(marker, replacement, 1)
temporary = None
try:
    # Files were reviewed against the expected hashes above and contain no user data.
    for name in expected:
        shutil.copyfile(workspace / name, destination / name)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=project, delete=False) as handle:
        temporary = handle.name
        handle.write(updated)
    os.chmod(temporary, server.stat().st_mode)
    os.replace(temporary, server)
except BaseException:
    if temporary and os.path.exists(temporary):
        os.unlink(temporary)
    raise
print("Telegram notification queue installed in the local server; no message was sent.")
