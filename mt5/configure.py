"""Create local account locks for the demo EA, bridge and iOS app."""
from pathlib import Path

folder = Path(__file__).resolve().parent
login = input("MT5 Demo login number (Vittaverse / WM Markets, not password): ").strip()
if not login.isascii() or not login.isdigit() or not 0 < int(login) < 2**53:
    raise SystemExit("Invalid login number")
login = str(int(login))

server = input("MT5 Demo server name (e.g. Vittaverse-Demo or leave blank for auto): ").strip().lower()
if server and (not server.isascii() or any(c in server for c in ['"', '\\', '\n', '\r'])):
    raise SystemExit("Invalid server name")

(folder / "StructuraAccount.mqh").write_text(
    f'#define STRUCTURA_LOGIN {login}\n#define STRUCTURA_SERVER "{server}"\n'
)
account_txt = login if not server else f"{login}\n{server}"
(folder.parent / "ios/mobite x code app iphone/StructuraDemoAccount.txt").write_text(account_txt)
print("Local demo settings created. Recompile StructuraDemo.mq5 and rebuild the iOS app.")
