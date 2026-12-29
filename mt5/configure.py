"""Create local account locks for the demo EA, bridge and iOS app."""
from pathlib import Path

folder = Path(__file__).resolve().parent
login = input("WMMarkets-Demo login number (not password): ").strip()
if not login.isascii() or not login.isdigit() or not 0 < int(login) < 2**53:
    raise SystemExit("Invalid login number")
login = str(int(login))
(folder / "StructuraAccount.mqh").write_text("#define STRUCTURA_LOGIN " + login + "\n")
(folder.parent / "ios/mobite x code app iphone/StructuraDemoAccount.txt").write_text(login)
print("Local demo settings created. Recompile the EA and rebuild the iOS app.")
