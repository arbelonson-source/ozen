import math


def backgrounds_for(alarm, count, wanted):
    if wanted is None or wanted >= count:
        return list(range(count))
    stride = max(1, count // wanted)
    while math.gcd(stride, count) != 1:
        stride += 1
    return [(alarm + stride * step) % count for step in range(wanted)]
