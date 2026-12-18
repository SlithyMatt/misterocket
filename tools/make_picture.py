"""Convert an image for the picture demos (demo/picture.asm, demo/hires.asm).

    python3 tools/make_picture.py [image] [out_prefix]
    python3 tools/make_picture.py --hires [image] [out_prefix]

The first form makes a 320x240 picture at 8 bpp, demo/picture by default: the
image (demo/picture.png) is scaled and given its best 255 colors, dithered
(Floyd-Steinberg). Palette entry 241 is white, since the SDK's text uses it.

With --hires, it makes a 640x480 picture at 4 bpp, demo/hires by default. An
image (demo/hires.png) that is already 640x480 with at most 16 colors is used
exactly as it is; any other is scaled and dithered to its best 16 colors.

Writes <out_prefix>.pal (3 bytes for each color: red, green, blue) and
<out_prefix>.pix (the palette indexes, top row first: one byte for each pixel
at 8 bpp, or two pixels in each byte at 4 bpp, the left one in the high bits).
Needs Pillow.
"""
import argparse
import os

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEXT_WHITE = 241


def scaled(im, size):
    return im if im.size == size else im.resize(size, Image.Resampling.LANCZOS)


def picture(im):
    """320x240, 255 colors and white: the palette and the pixels"""
    q = scaled(im, (320, 240)).quantize(colors=255, method=Image.Quantize.MEDIANCUT,
                                        dither=Image.Dither.FLOYDSTEINBERG)
    pal = q.getpalette()[:255 * 3]
    # make room for white at 241: indexes 241 and up move up one
    pix = bytes(i + 1 if i >= TEXT_WHITE else i for i in q.tobytes())
    return bytes(pal[:TEXT_WHITE * 3] + [255, 255, 255] + pal[TEXT_WHITE * 3:]), pix


def hires(im):
    """640x480, 16 colors: the palette and the pixels, two in each byte"""
    im = scaled(im, (640, 480))
    colors = im.getcolors(16)
    if colors is None:
        best = im.quantize(colors=16, method=Image.Quantize.MEDIANCUT)
        im = im.quantize(palette=best, dither=Image.Dither.FLOYDSTEINBERG).convert("RGB")
        colors = im.getcolors(16)
    # darkest first, so the order doesn't depend on the image file
    pal = sorted((c for _, c in colors), key=lambda c: (sum(c), c))
    index = {c: i for i, c in enumerate(pal)}
    rgb = im.tobytes()
    px = [index[tuple(rgb[i:i + 3])] for i in range(0, len(rgb), 3)]
    pal += [(0, 0, 0)] * (16 - len(pal))
    return bytes(v for c in pal for v in c), bytes(a << 4 | b for a, b in zip(px[::2], px[1::2]))


def main():
    ap = argparse.ArgumentParser(description="Convert an image for the picture demos.")
    ap.add_argument("--hires", action="store_true", help="640x480 in 16 colors, not 320x240 in 256")
    ap.add_argument("image", nargs="?")
    ap.add_argument("out_prefix", nargs="?")
    args = ap.parse_args()
    default = os.path.join(ROOT, "demo", "hires" if args.hires else "picture")
    out = args.out_prefix or default
    im = Image.open(args.image or default + ".png").convert("RGB")
    pal, pix = hires(im) if args.hires else picture(im)
    with open(out + ".pal", "wb") as f:
        f.write(pal)
    with open(out + ".pix", "wb") as f:
        f.write(pix)
    print("wrote %s.pal (%d colors) and %s.pix (%d bytes)" % (out, len(pal) // 3, out, len(pix)))


if __name__ == "__main__":
    main()
