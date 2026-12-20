from pathlib import Path
import hashlib
import os
import shutil
import tempfile

workspace = Path(__file__).resolve().parent
project = workspace.parent.parent
destination = project / "forward-server"
expected = {
    "trade-service.mjs": "6ec516ddf177c41a07befe47024c95dc5a9188e422c55c33ec5b535efd0bef54",
    "trade-store.mjs": "d44c41f92ef960a74fd8a11c71bc16be172ed836664b2ff9f18497db215244b1",
}
for name, digest in expected.items():
    if hashlib.sha256((destination / name).read_bytes()).hexdigest() != digest:
        raise SystemExit(f"Installation stopped: {name} has changed since review.")
server = project / "server.ts"
source = server.read_text(encoding="utf-8")
replacements = [
    ("const PORT = Number(process.env.PORT) || 3000;\n", '''const PORT = Number(process.env.PORT) || 3000;
const FORWARD_ONLY = process.env.FORWARD_ONLY === '1';
'''),
    ("app.use(express.json({ limit: '15mb' }));\n", '''app.use(express.json({ limit: '15mb' }));
// In local forward-only mode, expose only the journal and the public price feed.
if (FORWARD_ONLY) {
  app.use((req, res, next) => {
    if (req.path.startsWith('/api/forward/') || req.path === '/api/klines') return next();
    res.status(404).json({ ok: false, error: 'Not available in forward-only mode' });
  });
}
'''),
    ("async function startServer() {\n", '''async function startServer() {
  if (FORWARD_ONLY && (!process.env.FORWARD_DB_PATH || !process.env.FORWARD_API_TOKEN)) {
    throw new Error('Forward-only mode requires a database path and API token');
  }
'''),
    ("      validSymbol: (symbol: unknown) => typeof symbol === 'string' && Object.hasOwn(SYMBOL_MAP, symbol),\n", '''      validSymbol: (symbol: unknown) => typeof symbol === 'string' && Object.hasOwn(SYMBOL_MAP, symbol),
      notificationReady: () => isTelegramConfigured(),
'''),
    ("  app.listen(PORT, '0.0.0.0', () => {\n", "  app.listen(PORT, FORWARD_ONLY ? '127.0.0.1' : '0.0.0.0', () => {\n"),
    ("    console.log(`Structura server running on http://0.0.0.0:${PORT}`);\n", '''    console.log(`Structura server running on http://${FORWARD_ONLY ? '127.0.0.1' : '0.0.0.0'}:${PORT}`);
    // The local worker must not start a second scanner or Telegram callback poller.
    if (FORWARD_ONLY) return;
'''),
]
for old, new in replacements:
    if source.count(old) != 1:
        raise SystemExit("Installation stopped: a server marker changed since review.")
    source = source.replace(old, new, 1)
temporary = None
try:
    for name in expected:
        shutil.copyfile(workspace / name, destination / name)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=project, delete=False) as handle:
        temporary = handle.name
        handle.write(source)
    os.chmod(temporary, server.stat().st_mode)
    os.replace(temporary, server)
except BaseException:
    if temporary and os.path.exists(temporary):
        os.unlink(temporary)
    raise
print("Local-only forward mode installed. It remains disabled until started explicitly.")
