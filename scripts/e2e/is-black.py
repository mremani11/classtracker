"""is-black.py <picture.bmp>: exit code 0 when more than 90% of the picture is black or nearly black."""
import struct
import sys

with open(sys.argv[1], "rb") as f:
    data = f.read()
start = struct.unpack_from("<I", data, 10)[0]
width, height = struct.unpack_from("<ii", data, 18)
bits = struct.unpack_from("<H", data, 28)[0]
height = abs(height)
step = bits // 8
row = (width * bits + 31) // 32 * 4
dark = total = 0
for y in range(0, height, 8):
    for x in range(0, width, 8):
        at = start + y * row + x * step
        total += 1
        # 32 bits: the unused byte can be first or last, so the brightest of the three middle values counts.
        dark += sorted(data[at:at + step])[-1 if step == 3 else -2] < 32
share = dark / max(1, total)
print(f"{share:.0%} of the picture is black")
sys.exit(0 if share > 0.9 else 1)
