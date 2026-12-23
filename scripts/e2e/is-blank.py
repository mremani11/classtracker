"""is-blank.py <picture.bmp>: exit code 0 when the picture is (nearly) one colour: black, or a launch screen."""
import collections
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
colours = collections.Counter()
for y in range(0, height, 6):
    for x in range(0, width, 6):
        at = start + y * row + x * step
        colours[bytes(value // 16 for value in data[at:at + step])] += 1
colour, count = colours.most_common(1)[0]
share = count / sum(colours.values())
print(f"{share:.0%} of the picture is one colour ({[value * 16 for value in colour]})")
sys.exit(0 if share > 0.95 else 1)
