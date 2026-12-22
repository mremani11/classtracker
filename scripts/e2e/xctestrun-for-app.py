"""xctestrun-for-app.py <in.xctestrun> <other.app> <out.xctestrun>: the same UI tests, on another build of the app."""
import plistlib
import sys

source, app, target = sys.argv[1:]


def swap(value):
    if isinstance(value, dict):
        return {key: swap(item) for key, item in value.items()}
    if isinstance(value, list):
        return [swap(item) for item in value]
    if isinstance(value, str) and value.endswith("/ClassTracker.app"):
        return app
    return value


with open(source, "rb") as f:
    before = plistlib.load(f)
after = swap(before)
if after == before:
    sys.exit("::error::No ClassTracker.app in " + source)
with open(target, "wb") as f:
    plistlib.dump(after, f)
