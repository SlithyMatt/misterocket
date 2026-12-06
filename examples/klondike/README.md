# Klondike

Klondike solitaire for MiSTeRocket, written as an example of the [SDK](../../sdk). It plays with a controller, a mouse or a keyboard (any of them, at any time), in 320×240 or 640×480, with FM and PSG music and PCM sound effects, and keeps a high score table in Save RAM.

## Building and Running
From the repository root:
```
rtl/rocket88/tools/r88asm/r88asm -I sdk -o klondike.R88 examples/klondike/klondike.asm
emu/mremu klondike.R88
```
On a MiSTer, copy `klondike.R88` to `games/MiSTeRocket` and load it from the OSD. Its save file, `saves/MiSTeRocket/klondike.sav`, holds the high scores and the options.

## Playing
Build up the four foundations (top right) by suit, from Ace to King. In the seven columns, stack cards down in alternating colors (a red 6 on a black 7); a column can move a run of face-up cards, and an empty column takes a King. The stock (top left) turns cards onto the waste, one or three at a time, and turns the waste back over when it runs out.

Move a cursor to a card and pick it up (with the cards on it), then move to where it goes and put it down. The mouse clicks the card, then its place.

| | Controller | Keyboard | Mouse |
|---|---|---|---|
| Move | D-pad | Arrows | |
| Pick up, put down | A | Space, Enter | Left click |
| Cancel | B | Esc | |
| Draw from the stock | X | D | Click the stock |
| Send a card to a foundation | Y | F | Right click |
| Undo | L | U, Ctrl+Z | Game menu |
| Auto finish | R | A | Game menu |
| 320×240 / 640×480 | Select | H | Options menu |
| Menus | Start | Alt, Tab or F10 | Click the menu bar |

The keyboard also has F2 (new game), F3 (draw three), F4 (high scores), M (music), S (sounds) and F1 (controls). The menus show the hotkeys. In a menu, the arrows (or D-pad) move between items and menus, and Enter, Space (or A) runs the item; Esc, Alt or Tab (or B, Start) closes it.

On the emulator, F9-F12 are the emulator's own keys, so use Alt or Tab for the menus there.

**Scoring:** waste to a column +5; to a foundation +10; turning a column's card up +5; a foundation to a column −15; turning the waste back over −100 (−20 drawing three). A win under ten minutes adds 600 less a point for each second. A score high enough for the table asks for a name: type it, or with the D-pad pick each letter (up and down) and move along (left and right).

## How It's Made
| File | | SDK |
|---|---|---|
| [klondike.asm](klondike.asm) | The main loop, the clock and the variables | `wait_frame`, `input_update` |
| [gfx.asm](gfx.asm) | Tiles built from 1 bpp patterns and the font, doubled for 640×480; the palette; the pointer; the two modes | `text_init`, `vram_write`, `pal_set`, `pal_load`, `vid_hires`, `spr_set`, `MAP` |
| [board.asm](board.asm) | The board, drawn into a copy of layer 0's map and copied to VRAM by DMA; the text | `mem_fill`, `vram_write`, the `text_` routines, `div16` |
| [rules.asm](rules.asm) | Shuffling, dealing, the rules, scoring and undo | `rand_below`, `div8`, `mem_copy` |
| [control.asm](control.asm) | The cursor, the mouse, buttons and hotkeys | `joy_pressed`, `joy_held`, `mouse_x`, `mouse_pressed`, `key_get`, `spr_move`, `spr_hide` |
| [menu.asm](menu.asm) | Menus, dialogs, name entry, the high scores and Save RAM | `save_check`, `save_format`, `save_read`, `save_write`, `mul8` |
| [audio.asm](audio.asm) | The music, the fanfare and the sound effects | `fm_patch`, `fm_kc`, `fm_note`, `fm_off`, `psg_set`, `psg_note`, `psg_off`, `pcm_play`, `sdk_rand` |

Both video modes show the same 40×30 grid of tiles: 8×8 tiles at 320×240, and the same tiles doubled to 16×16 at 640×480 (the text layer's font too), so switching modes only changes the tile size, the tiles' addresses and the pointer's sprite.

## Tests
[test.py](test.py) builds the game and [test_win.asm](test_win.asm) (the game with every deal one auto-finish from won), then plays them on the emulator with scripted keys, buttons and mouse clicks, and checks the high scores and options in Save RAM, the picture and the sound:
```
python3 examples/klondike/test.py
```
