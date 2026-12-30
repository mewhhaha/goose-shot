"""Check both projected wrist trajectories with planar rotations, without quaternions."""

from math import cos, dist, sin
from subprocess import check_output


def wrist(side, t):
    turn = max(-1.55, min(1.55, side * 2.2 * sin(2 * t)))
    twist = max(-0.36, min(0.52, side * 1.3 * cos(3 * t)))
    elbow = 1.1 + 0.3 * sin(2 * t)
    upper, forearm = 1.75 * 0.18, 1.75 * 0.15
    # Bend the forearm, then twist the entire limb about local -Y.
    y, z = -upper - forearm * cos(elbow), -forearm * sin(elbow)
    x, z = -sin(twist) * z, cos(twist) * z
    # Shoulder swing and rest spread share local +Z, then the chest turns.
    a = side * 0.96 + turn
    x, y = x * cos(a) - y * sin(a), x * sin(a) + y * cos(a)
    c = 0.75 * t
    return x * cos(c) + z * sin(c), y, z * cos(c) - x * sin(c)


rows = check_output(["build/tests/body_cone", "--", "--wrists"], text=True).splitlines()
expected = [wrist(side, 0.045 * frame) for side in (-1, 1) for frame in range(121)]
assert len(rows) == len(expected)
for i, (row, point) in enumerate(zip(rows, expected)):
    measured = tuple(map(float, row.split()))
    assert dist(point, measured) < 0.00001, (i, point, measured)
print("body cone wrist trajectories passed")
