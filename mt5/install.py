"""Install the per-user demo bridge. No broker password is used."""
import base64
import os
from pathlib import Path
import plistlib
import secrets
import shutil
import subprocess

os.umask(0o077)
home = Path.home()
folder = home / "Library/Application Support/StructuraDemo"
terminal = home / "Library/Application Support/net.metaquotes.wine.metatrader5/drive_c/Program Files/MetaTrader 5/MQL5"
assert (terminal / "Experts/StructuraDemo.ex5").is_file(), "Compile StructuraDemo first"
lines = (Path(__file__).resolve().parent.parent / "ios/mobite x code app iphone/StructuraDemoAccount.txt").read_text().splitlines()
login = lines[0].strip() if lines else ""
server = lines[1].strip().lower() if len(lines) > 1 else ""
assert login.isascii() and login.isdigit() and 0 < int(login) < 2**53
node = shutil.which("node")
assert node, "Node is required"
folder.mkdir(mode=0o700, exist_ok=True)
folder.chmod(0o700)
(folder / "login").write_text(login)
if server:
    (folder / "server").write_text(server)
elif (folder / "server").exists():
    (folder / "server").unlink()
for name in ("key", "ea"):
    if not (folder / name).exists():
        (folder / name).write_text(base64.b64encode(secrets.token_bytes(32)).decode())
shutil.copyfile(Path(__file__).with_name("bridge.mjs"), folder / "bridge.mjs")
shutil.copyfile(folder / "ea", terminal / "Files/StructuraDemo.key")
hostname = subprocess.check_output(["scutil", "--get", "LocalHostName"], text=True).strip()
(folder / "Pairing.txt").write_text(hostname + ".local|" + (folder / "key").read_text())
label = "com.structura.mt5demo"
agents = home / "Library/LaunchAgents"
agents.mkdir(exist_ok=True)
plist = agents / (label + ".plist")
domain = "gui/" + str(os.getuid())
plist.write_bytes(plistlib.dumps({
    "Label": label,
    "ProgramArguments": [node, str(folder / "bridge.mjs")],
    "RunAtLoad": True,
    "KeepAlive": {"SuccessfulExit": False},
    "ThrottleInterval": 15,
    "StandardErrorPath": str(folder / "errors.log"),
    "Umask": 0o077,
}))
subprocess.run(["launchctl", "bootout", domain + "/" + label], stderr=subprocess.DEVNULL)
subprocess.run(["launchctl", "bootstrap", domain, str(plist)], check=True)
print("Installed", label)
