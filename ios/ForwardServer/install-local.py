from pathlib import Path
import os
import shutil
import tempfile

workspace = Path(__file__).resolve().parent
project = workspace.parent.parent
server = project / "server.ts"
destination = project / "forward-server"
source = server.read_text(encoding="utf-8")
marker = "async function startServer() {\n"
if source.count(marker) != 1 or destination.exists():
    raise SystemExit("Installation stopped: server marker changed or destination already exists.")
replacement = '''async function startServer() {
  // Forward testing is opt-in and requires a durable volume and private API token.
  if (process.env.FORWARD_DB_PATH || process.env.FORWARD_API_TOKEN) {
    const { mountTradeService } = await import('./forward-server/trade-service.mjs');
    mountTradeService(app, {
      token: process.env.FORWARD_API_TOKEN,
      databasePath: process.env.FORWARD_DB_PATH,
      port: PORT,
      validSymbol: (symbol: unknown) => typeof symbol === 'string' && Object.hasOwn(SYMBOL_MAP, symbol),
    });
  }
'''
updated = source.replace(marker, replacement, 1)
destination.mkdir()
temporary = None
try:
    for name in ("trade-evaluator.mjs", "trade-store.mjs", "trade-service.mjs"):
        shutil.copyfile(workspace / name, destination / name)
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=project, delete=False) as handle:
        temporary = handle.name
        handle.write(updated)
    os.chmod(temporary, server.stat().st_mode)
    os.replace(temporary, server)
except BaseException:
    if temporary and os.path.exists(temporary):
        os.unlink(temporary)
    shutil.rmtree(destination)
    raise
print("Forward service installed locally; it remains disabled until configured.")
