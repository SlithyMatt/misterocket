"""Convert an image for the picture demo (demo/picture.asm): 320x240 at 8 bpp.

    python3 tools/make_picture.py [image] [out_prefix]

The image (demo/picture.png by default) is scaled to 320x240 and given its
best 255 colors, dithered (Floyd-Steinberg). Palette entry 241 is white,
since the SDK's text uses it. Writes <out_prefix>.pal (256 colors, 3 bytes
each: red, green, blue) and <out_prefix>.pix (320 x 240 palette indexes, one
byte each, top row first), demo/picture by default. Needs Pillow.
"""
import os
import sys

from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
W, H = 320, 240
TEXT_WHITE = 241


def main():
    src = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "demo", "picture.png")
    out = sys.argv[2] if len(sys.argv) > 2 else os.path.join(ROOT, "demo", "picture")
    im = Image.open(src).convert("RGB")
    im = im.resize((W, H), Image.Resampling.LANCZOS)
    q = im.quantize(colors=255, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.FLOYDSTEINBERG)
    pal = q.getpalette()[:255 * 3]
    # make room for white at 241: indexes 241 and up move up one
    pix = bytes(i + 1 if i >= TEXT_WHITE else i for i in q.tobytes())
    pal = pal[:TEXT_WHITE * 3] + [255, 255, 255] + pal[TEXT_WHITE * 3:]
    with open(out + ".pal", "wb") as f:
        f.write(bytes(pal))
    with open(out + ".pix", "wb") as f:
        f.write(pix)
    print("wrote %s.pal (%d colors) and %s.pix (%dx%d)" % (os.path.relpath(out, ROOT), len(pal) // 3,
                                                           os.path.relpath(out, ROOT), W, H))


if __name__ == "__main__":
    main()
