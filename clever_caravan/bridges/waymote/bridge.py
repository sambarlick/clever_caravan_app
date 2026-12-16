# Copyright (c) 2026 Samuel Myers. All rights reserved.
# Proprietary - see LICENSE. Unauthorised use, copying, or distribution prohibited.

"""Placeholder for the Waymote bridge.

It does nothing except tell systemd it is alive, so the App's install, update
and rollback can be tested. It never touches the CAN port.
"""

import os
import socket
import time


def notify(message: str) -> None:
    path = os.environ.get("NOTIFY_SOCKET")
    if not path:
        return
    if path.startswith("@"):
        path = "\0" + path[1:]
    with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sock:
        sock.sendto(message.encode(), path)


print("Placeholder bridge running.")
notify("READY=1")
while True:
    notify("WATCHDOG=1")
    time.sleep(15)
