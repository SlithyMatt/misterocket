"""Test Klondike on the emulator.

    python3 examples/klondike/test.py

Builds klondike.R88 and test_win.R88 (whose deals are one auto-finish from
won), then plays them with scripted keys, buttons and mouse clicks, and checks
the high scores and options in Save RAM, the picture and the sound.
"""
import os
import struct
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
ASM = os.path.join(ROOT, "rtl", "rocket88", "tools", "r88asm", "r88asm")
EMU = os.path.join(ROOT, "emu", "mremu")
OUT = os.path.join(HERE, "out")

failures = []
passed = 0


def check(cond, what):
    global passed
    if cond:
        passed += 1
    else:
        failures.append(what)


def build(src, out):
    res = subprocess.run([ASM, "-I", os.path.join(ROOT, "sdk"), "-o", out, os.path.join(HERE, src)],
                         capture_output=True, text=True)
    if res.returncode:
        sys.exit("assembly of %s failed:\n%s" % (src, res.stderr))


def run(prog, frames, events, save=None, shot=None, wav=None):
    args = [EMU, "--headless", "--frames", str(frames)]
    args += ["-s", save] if save else ["--no-save"]
    if shot:
        args += ["--screenshot", shot]
    if wav:
        args += ["--wav", wav]
    for e in events:
        args += ["--event", e]
    subprocess.run(args + [prog], check=True)


def keys(start, codes, gap=6):
    """Press and release each key in turn: PS/2 codes, + 0x100 for extended."""
    ev = []
    for i, c in enumerate(codes):
        f = start + i * gap
        ev += ["%d,key,%x" % (f, c), "%d,keyup,%x" % (f + 2, c)]
    return ev


def buttons(start, masks, gap=10):
    ev = []
    for i, m in enumerate(masks):
        f = start + i * gap
        ev += ["%d,joy0,%x" % (f, m), "%d,joy0,0" % (f + 2)]
    return ev


def save_table(path):
    """(options, last name, [(name, score)]) from the save file."""
    d = open(path, "rb").read()
    assert d[:4] == b"KLND"
    table = [(d[13 + 10 * i:21 + 10 * i].decode(), struct.unpack_from("<H", d, 21 + 10 * i)[0])
             for i in range(5)]
    return d[4], d[5:13].decode(), table


def pixels(path):
    d = open(path, "rb").read()
    p = d.split(b"\n", 3)
    w, h = map(int, p[1].split())
    return w, h, p[3]


def main():
    os.makedirs(OUT, exist_ok=True)
    game = os.path.join(OUT, "klondike.R88")
    test = os.path.join(OUT, "test_win.R88")
    build("klondike.asm", game)
    build("test_win.asm", test)
    save = os.path.join(OUT, "klondike.sav")
    if os.path.exists(save):
        os.remove(save)

    # A win by keyboard: A (auto-finish), then the name typed: J, O, Enter
    run(test, 300, keys(60, [0x1C]) + keys(200, [0x3B, 0x44, 0x5A], 10), save)
    opts, last, table = save_table(save)
    check(table[0] == ("JO      ", 640), "keyboard: JO is first with 640 (%r)" % (table[0],))
    check(last == "JO      ", "keyboard: the name is kept for next time (%r)" % last)
    check(all(t == ("--------", 0) for t in table[1:]), "keyboard: the rest of the table is empty")

    # A win by controller: R (auto-finish), Up (a letter), A (done), A (close
    # the high scores); then Start, Right, A: Options' first item, draw three
    ev = buttons(60, [0x200]) + buttons(200, [0x8, 0x10, 0x10], 30) + buttons(300, [0x800, 0x1, 0x10], 10)
    run(test, 400, ev, save)
    opts, last, table = save_table(save)
    check(table[0][0] == "JO      " and table[1] == ("KO      ", 640),
          "controller: KO (J one letter on) is second, after the earlier 640 (%r)" % (table[:2],))
    check(opts & 1, "controller: the Options menu turned on draw three (%02X)" % opts)

    # The mouse: open the Game menu, then New game; the board is dealt again
    shot = os.path.join(OUT, "klondike.ppm")
    wav = os.path.join(OUT, "klondike.wav")
    ev = ["100,mousex,14", "100,mousey,4", "105,mousebtn,1", "107,mousebtn,0",
          "115,mousey,0C", "120,mousebtn,1", "122,mousebtn,0"]
    run(game, 400, ev + keys(300, [0x23]), shot=shot, wav=wav)
    w, h, px = pixels(shot)
    white = sum(1 for i in range(0, len(px), 3) if px[i:i + 3] == b"\xff\xff\xff")
    check((w, h) == (320, 240) and white > 5000, "the board is drawn: cards on the table (%d white pixels)" % white)
    d = open(wav, "rb").read()[44:]
    s = struct.unpack("<%dh" % (len(d) // 2), d)
    rate = 48828
    music = s[2 * 3 * rate:2 * 4 * rate]
    check(max(abs(x) for x in music) > 2000, "music plays")
    check(max(abs(x) for x in s) < 32767, "the sound doesn't clip")

    # 640x480: H switches the mode
    run(game, 150, keys(100, [0x33]), shot=shot)
    w, h, px = pixels(shot)
    check((w, h) == (640, 480), "H switches to 640x480 (%dx%d)" % (w, h))

    for f in failures:
        print("FAIL " + f)
    if failures:
        print("%d of %d checks FAILED" % (len(failures), len(failures) + passed))
        sys.exit(1)
    print("PASS: all %d checks passed" % passed)


if __name__ == "__main__":
    main()
