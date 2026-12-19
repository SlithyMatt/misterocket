#!/bin/sh
# Headless checks of mremu against the demos (run by `make test` in emu/).
# Needs python3, and builds the assembler in rtl/rocket88/tools/r88asm.
set -e
cd "$(dirname "$0")/.."
ROOT=..
OUT=tests/out
ASM=$ROOT/rtl/rocket88/tools/r88asm/r88asm
EMU=./mremu
case $(uname -s) in MINGW*|MSYS*) SYS_LIBS=-lws2_32 ;; esac	# the GDB stub's sockets
mkdir -p $OUT

[ -x $ASM ] || make -C $ROOT/rtl/rocket88/tools/r88asm >/dev/null
for d in hello video audio system stream picture hires; do
	$ASM -I $ROOT/sdk -o $OUT/$d.R88 $ROOT/demo/$d.asm >/dev/null
done
$ASM -o $OUT/bringup.R88 $ROOT/sdk/misterocket.inc $ROOT/demo/bringup.asm >/dev/null

fail=0
check() {	# check NAME COMMAND...: COMMAND's output is "ok" or a reason
	name=$1; shift
	r=$("$@" 2>&1) || true
	if [ "$r" = ok ]; then echo "pass  $name"; else echo "FAIL  $name: $r"; fail=1; fi
}

# The picture in a PPM: "solid R G B", or the most common color's share
color() {
	python3 - "$1" "$2" <<'EOF'
import sys, collections
d = open(sys.argv[1], 'rb').read()
p = d.split(b'\n', 3)
px = p[3]
c = collections.Counter(px[i:i+3] for i in range(0, len(px), 3))
want = bytes(int(x) for x in sys.argv[2].split())
print('ok' if len(c) == 1 and want in c else 'colors %s' % [tuple(k) for k in c][:4])
EOF
}

# The CPU: every example and cycle count in the ROCKET88 instruction docs
${CC:-gcc} -std=c99 -O2 -o $OUT/cputrace tests/cputrace.c cpu.c
check "CPU matches the instruction docs" python3 tests/cpu_docs.py $OUT/cputrace

# GDB must negotiate packets, read registers, step, and stop on a breakpoint.
$ASM -o $OUT/gdb_irq.R88 $ROOT/sdk/misterocket.inc tests/gdb_irq.asm >/dev/null
check "GDB remote stepping and breakpoints" python3 tests/gdbstub.py $EMU $OUT/hello.R88 $OUT/gdb_irq.R88

# Loading or resetting: no NMI from the program before (as sim/tb_reload.sv)
$ASM -o $OUT/reload_a.R88 $ROOT/sdk/misterocket.inc $ROOT/sim/reload_a.asm >/dev/null
$ASM -o $OUT/reload_b.R88 $ROOT/sdk/misterocket.inc $ROOT/sim/reload_b.asm >/dev/null
${CC:-gcc} -std=c99 -O2 -o $OUT/reload_test tests/reload_test.c machine.c gdbstub.c cpu.c vdp.c apu.c opm.o $SYS_LIBS
reload() {
	$OUT/reload_test $OUT/reload_a.R88 $OUT/reload_b.R88 >$OUT/reload.txt && echo ok || grep FAIL $OUT/reload.txt
}
check "no stale NMI after loading or Reset" reload

# Bring-up test: green after 30 frame interrupts, white while a button is down
$EMU --headless --no-save --frames 45 --screenshot $OUT/bringup.ppm $OUT/bringup.R88
check "bring-up passes (green)" color $OUT/bringup.ppm "0 255 0"
$EMU --headless --no-save --frames 45 --event 40,joy0,10 --screenshot $OUT/bringup_btn.ppm $OUT/bringup.R88
check "bring-up sees a button (white)" color $OUT/bringup_btn.ppm "255 255 255"

# Hello: its text in white on the background
$EMU --headless --no-save --frames 60 --screenshot $OUT/hello.ppm $OUT/hello.R88
check "hello draws its text" python3 - $OUT/hello.ppm <<'EOF'
import sys, collections
px = open(sys.argv[1], 'rb').read().split(b'\n', 3)[3]
c = collections.Counter(px[i:i+3] for i in range(0, len(px), 3))
print('ok' if len(c) == 3 and c[b'\xff\xff\xff'] > 400 else 'colors %s' % c.most_common(4))
EOF

# System: Save RAM is kept in the save file between runs
rm -f $OUT/system.sav
$EMU --headless --frames 120 --event 60,joy0,10 --event 70,joy0,0 $OUT/system.R88
$EMU --headless --frames 120 $OUT/system.R88
check "Save RAM written back and reloaded" python3 - $OUT/system.sav <<'EOF'
import sys
d = open(sys.argv[1], 'rb').read()
print('ok' if len(d) == 32768 and any(d) else 'save file is %d bytes' % len(d))
EOF

# Streaming: the data file is set up (Start), then read back
rm -f $OUT/stream.DAT
python3 -c "open('$OUT/stream.DAT','wb').truncate(1 << 20)"
$EMU --headless --no-save -d $OUT/stream.DAT --frames 200 --event 30,joy0,800 --event 40,joy0,0 $OUT/stream.R88
check "data disk written" python3 - $OUT/stream.DAT <<'EOF'
import sys
d = open(sys.argv[1], 'rb').read()
print('ok' if d[:8] == b'MRSTREAM' and len(d) == 1 << 20 else 'header %r, %d bytes' % (d[:8], len(d)))
EOF

# Picture: every pixel is the picture's, through its palette
$EMU --headless --no-save --frames 30 --screenshot $OUT/picture.ppm $OUT/picture.R88
check "the picture demo shows the picture exactly" python3 - $OUT/picture.ppm $ROOT/demo/picture.pal $ROOT/demo/picture.pix <<'PYEOF'
import sys
got = open(sys.argv[1], 'rb').read().split(b'\n', 3)[3]
pal = open(sys.argv[2], 'rb').read()
want = b''.join(pal[3 * i:3 * i + 3] for i in open(sys.argv[3], 'rb').read())
bad = sum(1 for i in range(0, len(want), 3) if got[i:i + 3] != want[i:i + 3])
print('ok' if len(got) == len(want) and bad == 0 else '%d of %d pixels differ' % (bad, len(want) // 3))
PYEOF

# High-res picture: every pixel is the PNG's data, two pixels in each byte
$EMU --headless --no-save --frames 30 --screenshot $OUT/hires.ppm $OUT/hires.R88
check "the 640x480 picture demo shows the picture exactly" python3 - $OUT/hires.ppm $ROOT/demo/hires.pal $ROOT/demo/hires.pix <<'PYEOF'
import sys
p = open(sys.argv[1], 'rb').read().split(b'\n', 3)
pal = open(sys.argv[2], 'rb').read()
c = [pal[3 * i:3 * i + 3] for i in range(16)]
want = b''.join(c[b >> 4] + c[b & 15] for b in open(sys.argv[3], 'rb').read())
bad = sum(1 for i in range(0, len(want), 3) if p[3][i:i + 3] != want[i:i + 3])
print('ok' if p[1] == b'640 480' and len(p[3]) == len(want) and bad == 0 else '%s, %d of %d pixels differ' % (p[1], bad, len(want) // 3))
PYEOF

# VRAM above 128 KB, through the layers' and sprites' addresses
$ASM -I $ROOT/sdk -o $OUT/vram.R88 tests/vram.asm >/dev/null
$EMU --headless --no-save --frames 30 --screenshot $OUT/vram.ppm $OUT/vram.R88
check "layers and sprites use VRAM above 128 KB" python3 - $OUT/vram.ppm <<'PYEOF'
import sys, collections
px = open(sys.argv[1], 'rb').read().split(b'\n', 3)[3]
c = collections.Counter(px[i:i+3] for i in range(0, len(px), 3))
want = {b'\x00\xff\x00': 320 * 240 - 64 - 256, b'\xff\xff\xff': 64, b'\xff\x00\x00': 256}
print('ok' if c == want else 'colors %s' % c.most_common(5))
PYEOF

# Sound: the demo's tune plays, and the audio is the right rate and length
$EMU --headless --no-save --frames 120 --wav $OUT/audio.wav $OUT/audio.R88
check "sound demo plays" python3 - $OUT/audio.wav <<'EOF'
import sys, struct
d = open(sys.argv[1], 'rb').read()
rate = struct.unpack('<I', d[24:28])[0]
s = struct.unpack('<%dh' % ((len(d) - 44) // 2), d[44:])
secs = len(s) / 2 / rate
peak = max(abs(x) for x in s)
print('ok' if rate == 48828 and 1.9 < secs < 2.1 and peak > 8000 else 'rate %d, %.2f s, peak %d' % (rate, secs, peak))
EOF

# Semihosting ($FEF0-$FEF7, with --semihost): output, input to its end,
# the exit code and the cycle counter; without the option, nothing
$ASM -o $OUT/semihost.R88 tests/semihost.asm >/dev/null
semihost() {
	code=0; pcode=0
	out=$(printf 'abc\n' | $EMU --headless --no-save --semihost --frames 100 $OUT/semihost.R88) || code=$?
	plain=$(printf 'abc\n' | $EMU --headless --no-save --frames 5 $OUT/semihost.R88) || pcode=$?
	want=$(printf 'Hi\nabc')
	if [ "$out" = "$want" ] && [ $code = 18 ] && [ -z "$plain" ] && [ $pcode = 0 ]; then echo ok
	else echo "got '$out' exit $code, and without --semihost '$plain' exit $pcode"; fi
}
check "semihosting registers" semihost

exit $fail
