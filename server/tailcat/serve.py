"""Fail closed if the single-device allowlist is missing or malformed."""
import os
from pathlib import Path
import re

key = Path("device.pub").read_text().strip()
if not re.fullmatch(r"nodekey:[0-9a-f]{64}", key):
    raise SystemExit(1)
os.execv("./tailcat", ["tailcat", "serve", "--key=./server.private.json",
                       "--allow=" + key, "18645:127.0.0.1:18645"])
