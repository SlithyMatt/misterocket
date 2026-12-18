#!/bin/sh
# Make the release downloads from the CI builds (.github/workflows/build.yml).
#
#   sh tools/release/package.sh IN OUT NAME
#
# IN holds the build artifacts, one directory each: core, linux, macos,
# windows, docs and c-sdk (the pinned backend release). OUT gets the downloads: the bundle
# (MiSTeRocket-NAME.zip), the core and the emulator for each platform. NAME is
# the release's tag, such as v1.0-beta.3. Needs zip and unzip, and builds the
# demos with the Linux r88asm, so it runs on x86-64 Linux.
set -eu
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
IN=$(cd "$1" && pwd)
mkdir -p "$2"
OUT=$(cd "$2" && pwd)
NAME=$3
VERSION=$(echo "$NAME" | sed -E 's/-([a-z]+)\./ \1 /')
WORK=$(mktemp -d)
B=$WORK/MiSTeRocket-$NAME
RBF=$(cd "$IN/core" && ls MiSTeRocket_*.rbf)

cd "$ROOT"
mkdir -p "$B/core" "$B/licenses" "$B/emulator" "$B/sdk/r88asm" "$B/demos/klondike" "$B/demos/picture" "$B/demos/hires" "$B/docs"
cp "$IN/core/$RBF" "$B/core/"

for os in linux macos windows; do
	unzip -q "$IN/$os/mremu-$os.zip" -d "$WORK"
	mv "$WORK/mremu-$os" "$B/emulator/$os"
	unzip -q "$IN/$os/r88asm-$os.zip" -d "$WORK"
	mv "$WORK/r88asm-$os" "$B/sdk/r88asm/bin-$os"
	cp "$IN/$os/mremu-$os.zip" "$OUT/"
done

# the SDK and the assembler's source
git ls-files sdk | while read -r f; do mkdir -p "$B/$(dirname "$f")"; cp "$f" "$B/$f"; done
git -C rtl/rocket88/tools/r88asm ls-files | while read -r f; do
	mkdir -p "$B/sdk/r88asm/$(dirname "$f")"
	cp "rtl/rocket88/tools/r88asm/$f" "$B/sdk/r88asm/$f"
done
unzip -q "$IN/c-sdk/misterocket-sdk-c-1.0-beta.3.zip" -d "$WORK"
mv "$WORK/misterocket-sdk-c-1.0-beta.3" "$B/sdk/c"

# the demos, with their source, built
git ls-files examples/klondike | while read -r f; do cp "$f" "$B/demos/klondike/"; done
cp demo/picture.asm demo/picture.pal demo/picture.pix demo/picture.png tools/make_picture.py "$B/demos/picture/"
cp demo/hires.asm demo/hires.pal demo/hires.pix demo/hires.png "$B/demos/hires/"
mkdir -p "$B/demos/starfall"
cp "$IN/c-sdk/starfall.c" "$IN/c-sdk/benchmark.h" "$B/demos/starfall/"
ASM=$B/sdk/r88asm/bin-linux/r88asm
"$ASM" -I sdk -o "$B/demos/klondike.R88" "$B/demos/klondike/klondike.asm"
"$ASM" -I sdk -o "$B/demos/picture.R88" "$B/demos/picture/picture.asm"
"$ASM" -I sdk -o "$B/demos/hires.R88" "$B/demos/hires/hires.asm"

cp -R "$IN/docs/." "$B/docs/"
cp docs/ROCKET88_Datasheet.pdf "$B/docs/"

cp LICENSE "$B/licenses/MiSTeRocket-GPL3.txt"
cp rtl/rocket88/LICENSE "$B/licenses/ROCKET88-GPL3.txt"
cp rtl/jt51/LICENSE "$B/licenses/jt51-LICENSE.txt"
cp emu/nuked-opm/LICENSE "$B/licenses/Nuked-OPM-LGPL2.1.txt"
cp tools/release/SDL2-zlib.txt "$B/licenses/"

sed -e "s/@VERSION@/$VERSION/g" -e "s/@RBF@/$RBF/g" tools/release/README.txt >"$B/README.txt"

cp "$IN/core/$RBF" "$OUT/"
(cd "$WORK" && zip -qr "$OUT/MiSTeRocket-$NAME.zip" "MiSTeRocket-$NAME")
rm -rf "$WORK"
ls -l "$OUT"
