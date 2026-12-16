# Bridge files

Everything in this folder is copied to the MP135.

- `VERSION` - change it, or the App will not send an update.
- `bridge.service` - the systemd unit. It must use `Type=notify`: the App counts
  a version as working once it reports ready and stays up for 15 seconds.
- `bridge.py` - the program.
- `replaces` (optional) - older systemd units to turn off, one per line. They are
  turned back on if this version fails.

On the MP135 it lives in `/opt/clever_caravan_bridge`. `config/` is never
replaced by an update.
