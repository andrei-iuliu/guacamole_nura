#!/usr/bin/env python3
"""Print an Lsc tuning section for the softisp IPA from a radial shading fit.

libcamera 0.8 corrects lens shading with a 17x17 grid of gains per channel
(the 'Lsc' algorithm, 'type: table'). This turns a radial fit of a flat field
into that grid:

    gain(r) = c0 + c1 r^2 + c2 r^4 + c3 r^6

where r^2 = (dx^2 + dy^2) * 4 / (W^2 + H^2), dx and dy are the distances from
the optical centre in pixels of the input frame and W x H its size, so that
r = 1 at the corners of a centred lens. Only the aspect ratio of the frame
matters. The gain is blended with 1 by 'strength' and clamped to
[1 / maxGain, maxGain], as the radial correction of libcamera-rear 0.7.2 did.

Node (i, j) of the grid holds the gain at (i / 16, j / 16) of the frame, as
UQ<2,6>: 64 is a gain of 1, 255 the most, 3.98. Patch 0031 makes the shaders
read the grid at those positions.

Example (the IMX586 fit of imx586.yaml):

    ./lsc_table.py --aspect 4:3 --centre 0.510 0.460 \\
        --r 0.987 2.0296 0.7373 -0.3394 \\
        --g 0.9982 1.5947 1.2865 -0.7828 \\
        --b 1.0 1.4739 1.2465 -0.738
"""

import argparse
import sys

GRID = 17


def gains(aspect, centre, coeffs, strength, max_gain):
    width, height = aspect
    scale = 4.0 / (width * width + height * height)
    table = []
    for j in range(GRID):
        dy = (j / (GRID - 1) - centre[1]) * height
        for i in range(GRID):
            dx = (i / (GRID - 1) - centre[0]) * width
            r2 = (dx * dx + dy * dy) * scale
            gain = coeffs[0] + r2 * (coeffs[1] + r2 * (coeffs[2] + r2 * coeffs[3]))
            gain = 1.0 + strength * (gain - 1.0)
            gain = min(max(gain, 1.0 / max_gain), max_gain)
            table.append(min(255, max(0, round(gain * 64))))
    return table


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--aspect", default="4:3",
                        help="frame aspect ratio, W:H (default 4:3)")
    parser.add_argument("--centre", nargs=2, type=float, required=True,
                        metavar=("X", "Y"),
                        help="optical centre in fractions of the frame")
    for channel in "rgb":
        parser.add_argument(f"--{channel}", nargs=4, type=float, required=True,
                            metavar="C", help=f"{channel} coefficients c0..c3")
    parser.add_argument("--strength", type=float, default=1.0)
    parser.add_argument("--max-gain", type=float, default=4.0)
    parser.add_argument("--ct", type=int, default=5000,
                        help="colour temperature of the set (default 5000)")
    args = parser.parse_args()

    width, height = (float(x) for x in args.aspect.split(":"))
    out = sys.stdout
    out.write("  - Lsc:\n")
    out.write("      type: table\n")
    out.write("      sets:\n")
    out.write(f"        - ct: {args.ct}\n")
    for channel in "rgb":
        table = gains((width, height), args.centre, getattr(args, channel),
                      args.strength, args.max_gain)
        out.write(f"          {channel}: [\n")
        rows = [", ".join(f"{v:3d}" for v in table[j * GRID:(j + 1) * GRID])
                for j in range(GRID)]
        out.write(",\n".join("              " + row for row in rows) + "\n")
        out.write("            ]\n")


if __name__ == "__main__":
    main()
