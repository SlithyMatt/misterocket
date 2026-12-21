/* MiSTeRocket emulator - SDL2 frontend
 *
 * mremu [options] program.R88
 */
#include <stdio.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif
#include <stdlib.h>
#include <string.h>
#include <SDL.h>
#include "machine.h"
#include "gdbstub.h"

#define VERSION "1.0"

static mr_machine M;

/* ------------------------------------------------------------------------
 * PS/2 set 2 scan codes for SDL's scancodes: code, or 0x100 | code for an
 * extended (E0) key; 0 for keys that aren't sent
 * ---------------------------------------------------------------------- */
static uint16_t ps2_code(SDL_Scancode s)
{
	switch (s) {
	case SDL_SCANCODE_A: return 0x1C; case SDL_SCANCODE_B: return 0x32;
	case SDL_SCANCODE_C: return 0x21; case SDL_SCANCODE_D: return 0x23;
	case SDL_SCANCODE_E: return 0x24; case SDL_SCANCODE_F: return 0x2B;
	case SDL_SCANCODE_G: return 0x34; case SDL_SCANCODE_H: return 0x33;
	case SDL_SCANCODE_I: return 0x43; case SDL_SCANCODE_J: return 0x3B;
	case SDL_SCANCODE_K: return 0x42; case SDL_SCANCODE_L: return 0x4B;
	case SDL_SCANCODE_M: return 0x3A; case SDL_SCANCODE_N: return 0x31;
	case SDL_SCANCODE_O: return 0x44; case SDL_SCANCODE_P: return 0x4D;
	case SDL_SCANCODE_Q: return 0x15; case SDL_SCANCODE_R: return 0x2D;
	case SDL_SCANCODE_S: return 0x1B; case SDL_SCANCODE_T: return 0x2C;
	case SDL_SCANCODE_U: return 0x3C; case SDL_SCANCODE_V: return 0x2A;
	case SDL_SCANCODE_W: return 0x1D; case SDL_SCANCODE_X: return 0x22;
	case SDL_SCANCODE_Y: return 0x35; case SDL_SCANCODE_Z: return 0x1A;
	case SDL_SCANCODE_1: return 0x16; case SDL_SCANCODE_2: return 0x1E;
	case SDL_SCANCODE_3: return 0x26; case SDL_SCANCODE_4: return 0x25;
	case SDL_SCANCODE_5: return 0x2E; case SDL_SCANCODE_6: return 0x36;
	case SDL_SCANCODE_7: return 0x3D; case SDL_SCANCODE_8: return 0x3E;
	case SDL_SCANCODE_9: return 0x46; case SDL_SCANCODE_0: return 0x45;
	case SDL_SCANCODE_RETURN: return 0x5A; case SDL_SCANCODE_ESCAPE: return 0x76;
	case SDL_SCANCODE_BACKSPACE: return 0x66; case SDL_SCANCODE_TAB: return 0x0D;
	case SDL_SCANCODE_SPACE: return 0x29; case SDL_SCANCODE_MINUS: return 0x4E;
	case SDL_SCANCODE_EQUALS: return 0x55; case SDL_SCANCODE_LEFTBRACKET: return 0x54;
	case SDL_SCANCODE_RIGHTBRACKET: return 0x5B; case SDL_SCANCODE_BACKSLASH: return 0x5D;
	case SDL_SCANCODE_NONUSHASH: return 0x5D; case SDL_SCANCODE_SEMICOLON: return 0x4C;
	case SDL_SCANCODE_APOSTROPHE: return 0x52; case SDL_SCANCODE_GRAVE: return 0x0E;
	case SDL_SCANCODE_COMMA: return 0x41; case SDL_SCANCODE_PERIOD: return 0x49;
	case SDL_SCANCODE_SLASH: return 0x4A; case SDL_SCANCODE_CAPSLOCK: return 0x58;
	case SDL_SCANCODE_NONUSBACKSLASH: return 0x61;
	case SDL_SCANCODE_F1: return 0x05; case SDL_SCANCODE_F2: return 0x06;
	case SDL_SCANCODE_F3: return 0x04; case SDL_SCANCODE_F4: return 0x0C;
	case SDL_SCANCODE_F5: return 0x03; case SDL_SCANCODE_F6: return 0x0B;
	case SDL_SCANCODE_F7: return 0x83; case SDL_SCANCODE_F8: return 0x0A;
	case SDL_SCANCODE_SCROLLLOCK: return 0x7E; case SDL_SCANCODE_NUMLOCKCLEAR: return 0x77;
	case SDL_SCANCODE_INSERT: return 0x170; case SDL_SCANCODE_HOME: return 0x16C;
	case SDL_SCANCODE_PAGEUP: return 0x17D; case SDL_SCANCODE_DELETE: return 0x171;
	case SDL_SCANCODE_END: return 0x169; case SDL_SCANCODE_PAGEDOWN: return 0x17A;
	case SDL_SCANCODE_RIGHT: return 0x174; case SDL_SCANCODE_LEFT: return 0x16B;
	case SDL_SCANCODE_DOWN: return 0x172; case SDL_SCANCODE_UP: return 0x175;
	case SDL_SCANCODE_KP_DIVIDE: return 0x14A; case SDL_SCANCODE_KP_MULTIPLY: return 0x7C;
	case SDL_SCANCODE_KP_MINUS: return 0x7B; case SDL_SCANCODE_KP_PLUS: return 0x79;
	case SDL_SCANCODE_KP_ENTER: return 0x15A; case SDL_SCANCODE_KP_PERIOD: return 0x71;
	case SDL_SCANCODE_KP_0: return 0x70; case SDL_SCANCODE_KP_1: return 0x69;
	case SDL_SCANCODE_KP_2: return 0x72; case SDL_SCANCODE_KP_3: return 0x7A;
	case SDL_SCANCODE_KP_4: return 0x6B; case SDL_SCANCODE_KP_5: return 0x73;
	case SDL_SCANCODE_KP_6: return 0x74; case SDL_SCANCODE_KP_7: return 0x6C;
	case SDL_SCANCODE_KP_8: return 0x75; case SDL_SCANCODE_KP_9: return 0x7D;
	case SDL_SCANCODE_LCTRL: return 0x14; case SDL_SCANCODE_LSHIFT: return 0x12;
	case SDL_SCANCODE_LALT: return 0x11; case SDL_SCANCODE_LGUI: return 0x11F;	/* (Option on a Mac: Alt) */
	case SDL_SCANCODE_RCTRL: return 0x114; case SDL_SCANCODE_RSHIFT: return 0x59;
	case SDL_SCANCODE_RALT: return 0x111; case SDL_SCANCODE_RGUI: return 0x127;
	case SDL_SCANCODE_APPLICATION: return 0x12F;
	default: return 0;
	}
}

/* Joystick bits (MiSTer order) */
enum { J_RIGHT = 1, J_LEFT = 2, J_DOWN = 4, J_UP = 8, J_A = 16, J_B = 32, J_X = 64,
       J_Y = 128, J_L = 256, J_R = 512, J_SELECT = 1024, J_START = 2048 };

/* Keyboard as player 1's controller (F9 toggles) */
static uint16_t kbjoy_bit(SDL_Scancode s)
{
	switch (s) {
	case SDL_SCANCODE_RIGHT: return J_RIGHT;
	case SDL_SCANCODE_LEFT: return J_LEFT;
	case SDL_SCANCODE_DOWN: return J_DOWN;
	case SDL_SCANCODE_UP: return J_UP;
	case SDL_SCANCODE_Z: return J_A;
	case SDL_SCANCODE_X: return J_B;
	case SDL_SCANCODE_A: return J_X;
	case SDL_SCANCODE_S: return J_Y;
	case SDL_SCANCODE_Q: return J_L;
	case SDL_SCANCODE_W: return J_R;
	case SDL_SCANCODE_RSHIFT: case SDL_SCANCODE_BACKSPACE: return J_SELECT;
	case SDL_SCANCODE_RETURN: return J_START;
	default: return 0;
	}
}

/* ------------------------------------------------------------------------
 * Game controllers: up to 6, players in the order they are connected
 * ---------------------------------------------------------------------- */
static SDL_GameController *pads[6];
static uint16_t kbjoy_state;

/* What the keyboard is: -1 automatic (player 1's controller while no game
 * controller is connected, else the keyboard), 0 the keyboard, 1 the
 * controller. F9 switches to the other one. */
static int kb_override = -1;

static int pad_count(void)
{
	int i, n = 0;
	for (i = 0; i < 6; i++) if (pads[i]) n++;
	return n;
}

static int kbjoy_active(void)
{
	return kb_override >= 0 ? kb_override : pad_count() == 0;
}

static void show_kb_mode(SDL_Window *win)
{
	char title[128];
	const char *mode = kbjoy_active() ? "controller" : "keyboard";
	snprintf(title, sizeof(title), "MiSTeRocket - keys: %s%s (F9)", mode, kb_override < 0 ? ", auto" : "");
	SDL_SetWindowTitle(win, title);
	printf("Keyboard: %s%s\n", kbjoy_active() ? "player 1's controller" : "keyboard",
	       kb_override < 0 ? (pad_count() ? " (a game controller is connected)" : " (no game controller)") : "");
	fflush(stdout);
}

static void pad_add(int index)
{
	int i;
	SDL_JoystickID id = SDL_JoystickGetDeviceInstanceID(index);
	if (!SDL_IsGameController(index)) return;
	for (i = 0; i < 6; i++)		/* already open */
		if (pads[i] && SDL_JoystickInstanceID(SDL_GameControllerGetJoystick(pads[i])) == id) return;
	for (i = 0; i < 6; i++) {
		if (!pads[i]) {
			pads[i] = SDL_GameControllerOpen(index);
			if (pads[i]) printf("Player %d: %s\n", i + 1, SDL_GameControllerName(pads[i]));
			return;
		}
	}
}

static void pad_remove(SDL_JoystickID id)
{
	int i;
	for (i = 0; i < 6; i++) {
		if (pads[i] && SDL_JoystickInstanceID(SDL_GameControllerGetJoystick(pads[i])) == id) {
			SDL_GameControllerClose(pads[i]);
			pads[i] = NULL;
		}
	}
}

static int8_t axis8(Sint16 v)
{
	int a = v / 258;
	return (int8_t)(a > 127 ? 127 : a < -127 ? -127 : a);
}

static void poll_pads(void)
{
	static const struct { SDL_GameControllerButton b; uint16_t bit; } map[] = {
		{ SDL_CONTROLLER_BUTTON_DPAD_RIGHT, J_RIGHT }, { SDL_CONTROLLER_BUTTON_DPAD_LEFT, J_LEFT },
		{ SDL_CONTROLLER_BUTTON_DPAD_DOWN, J_DOWN }, { SDL_CONTROLLER_BUTTON_DPAD_UP, J_UP },
		{ SDL_CONTROLLER_BUTTON_A, J_A }, { SDL_CONTROLLER_BUTTON_B, J_B },
		{ SDL_CONTROLLER_BUTTON_X, J_X }, { SDL_CONTROLLER_BUTTON_Y, J_Y },
		{ SDL_CONTROLLER_BUTTON_LEFTSHOULDER, J_L }, { SDL_CONTROLLER_BUTTON_RIGHTSHOULDER, J_R },
		{ SDL_CONTROLLER_BUTTON_BACK, J_SELECT }, { SDL_CONTROLLER_BUTTON_START, J_START },
	};
	int i, k;
	for (i = 0; i < 6; i++) {
		uint16_t bits = 0;
		M.ana_x[i] = M.ana_y[i] = 0;
		if (pads[i]) {
			Sint16 ax = SDL_GameControllerGetAxis(pads[i], SDL_CONTROLLER_AXIS_LEFTX);
			Sint16 ay = SDL_GameControllerGetAxis(pads[i], SDL_CONTROLLER_AXIS_LEFTY);
			for (k = 0; k < (int)(sizeof(map) / sizeof(map[0])); k++)
				if (SDL_GameControllerGetButton(pads[i], map[k].b)) bits |= map[k].bit;
			/* The stick also works the D-pad, as on MiSTer */
			if (ax > 16384) bits |= J_RIGHT;
			if (ax < -16384) bits |= J_LEFT;
			if (ay > 16384) bits |= J_DOWN;
			if (ay < -16384) bits |= J_UP;
			M.ana_x[i] = axis8(ax);
			M.ana_y[i] = axis8(ay);
		}
		M.joy[i] = bits;
	}
	M.joy[0] |= kbjoy_state;
}

/* ------------------------------------------------------------------------
 * Scripted input and output files, for testing without a display
 * ---------------------------------------------------------------------- */
typedef struct { long frame; int kind; int n; unsigned v; } script_ev;	/* kind 0 joy, 1 key, 2 keyup, 3-5 mouse x, y, buttons */
static script_ev script[256];
static int nscript;

static int parse_event(const char *s)
{
	script_ev e;
	char kind[16];
	if (nscript == 256) return -1;
	if (sscanf(s, "%ld,%15[a-z0-9],%x", &e.frame, kind, &e.v) != 3) return -1;
	if (!strncmp(kind, "joy", 3)) {
		e.kind = 0;
		e.n = atoi(kind + 3);
		if (e.n < 0 || e.n > 5) return -1;
	}
	else if (!strcmp(kind, "key")) e.kind = 1;
	else if (!strcmp(kind, "keyup")) e.kind = 2;
	else if (!strcmp(kind, "mousex")) e.kind = 3;
	else if (!strcmp(kind, "mousey")) e.kind = 4;
	else if (!strcmp(kind, "mousebtn")) e.kind = 5;
	else return -1;
	script[nscript++] = e;
	return 0;
}

static void run_script(long frame, uint16_t script_joy[6])
{
	int i;
	for (i = 0; i < nscript; i++) {
		script_ev *e = &script[i];
		if (e->frame != frame) continue;
		if (e->kind == 0) script_joy[e->n] = (uint16_t)e->v;
		else if (e->kind == 3) mr_mouse_move(&M, (int16_t)e->v, 0);
		else if (e->kind == 4) mr_mouse_move(&M, 0, (int16_t)e->v);
		else if (e->kind == 5) M.mouse_btn = (uint8_t)(e->v & 7);
		else mr_key_event(&M, (e->v >> 8) & 1, e->kind == 2, (uint8_t)e->v);
	}
}

static int save_ppm(const char *path)
{
	FILE *f = fopen(path, "wb");
	int w = M.vdp.frame_hires ? 640 : 320, h = M.vdp.frame_hires ? 480 : 240, x, y;
	if (!f) return -1;
	fprintf(f, "P6\n%d %d\n255\n", w, h);
	for (y = 0; y < h; y++)
		for (x = 0; x < w; x++) {
			uint32_t c = M.vdp.fb[y][x];
			fputc((c >> 16) & 255, f);
			fputc((c >> 8) & 255, f);
			fputc(c & 255, f);
		}
	fclose(f);
	return 0;
}

static FILE *wav;
static uint32_t wav_frames;

static void wav_u32(uint32_t v) { fputc(v & 255, wav); fputc((v >> 8) & 255, wav); fputc((v >> 16) & 255, wav); fputc(v >> 24, wav); }
static void wav_u16(uint16_t v) { fputc(v & 255, wav); fputc(v >> 8, wav); }

static void wav_header(void)
{
	uint32_t rate = MR_CLOCK / AUDIO_DIV, bytes = wav_frames * 4;
	fseek(wav, 0, SEEK_SET);
	fwrite("RIFF", 1, 4, wav); wav_u32(36 + bytes); fwrite("WAVEfmt ", 1, 8, wav);
	wav_u32(16); wav_u16(1); wav_u16(2); wav_u32(rate); wav_u32(rate * 4); wav_u16(4); wav_u16(16);
	fwrite("data", 1, 4, wav); wav_u32(bytes);
}

/* Take the frame's samples: to the audio device and/or the WAV file */
static void drain_audio(SDL_AudioDeviceID dev)
{
	mr_apu *a = &M.apu;
	static int16_t buf[AUDIO_RING][2];
	uint32_t n = 0;
	while (a->ring_r != a->ring_w) {
		int16_t *s = a->ring[a->ring_r % AUDIO_RING];
		buf[n][0] = s[0];
		buf[n][1] = s[1];
		n++;
		a->ring_r++;
	}
	if (wav) {
		uint32_t i;
		for (i = 0; i < n; i++) { wav_u16((uint16_t)buf[i][0]); wav_u16((uint16_t)buf[i][1]); }
		wav_frames += n;
	}
	if (dev && n) SDL_QueueAudio(dev, buf, n * 4);
}

/* ------------------------------------------------------------------------ */
static void usage(void)
{
	printf(
	"MiSTeRocket emulator " VERSION "\n"
	"usage: mremu [options] program.R88\n"
	"  -d, --disk FILE      mount FILE as the data disk (Mount Data)\n"
	"      --disk-ro        mount the data disk read-only\n"
	"  -s, --save FILE      save file (default: the program's name with .sav)\n"
	"      --no-save        don't load or write a save file\n"
	"  -k, --kbjoy          the keyboard is player 1's controller\n"
	"      --keyboard       the keyboard is the keyboard\n"
	"                       (default: the controller until a game controller\n"
	"                       is connected)\n"
	"  -f, --fullscreen     start full screen\n"
	"      --scale N        window size: N times 640x480 (default 2, or 1.5 if\n"
	"                       that does not fit the screen)\n"
	"      --no-audio       no sound\n"
	"\n"
	"Testing without a display:\n"
	"      --headless       no window, sound or pacing\n"
	"      --frames N       quit after N frames\n"
	"      --screenshot F   when quitting, write the last frame to F (PPM)\n"
	"      --wav F          write the sound to F (16-bit stereo, 48828 Hz)\n"
	"      --event N,joyP,HEX     from frame N, player P's buttons are HEX\n"
	"      --event N,key,HEX      at frame N, press a key (PS/2 code; +100 for E0)\n"
	"      --event N,keyup,HEX    at frame N, release it\n"
	"      --event N,mousex,HEX   at frame N, move the mouse right (16-bit,\n"
	"                             so FFF6 is 10 left); mousey: down\n"
	"      --event N,mousebtn,HEX from frame N, the mouse buttons are HEX\n"
	"      --hide-sprites A-B     don't draw sprites A to B\n"
	"      --fixed-random V       RANDOM always reads V\n"
	"      --semihost       test registers at $FEF0-$FEF7: putchar, getchar,\n"
	"                       end of input, exit and a cycle counter\n"
	"      --gdb PORT       listen for a local GDB remote connection and pause\n"
	"                       the CPU until the debugger continues it\n"
	"      --profile FILE   write physical call-target counts for r88-profile\n"
	"\n"
	"Keys: F12 reset, F11 full screen, F10 release the mouse, F9 keyboard as\n"
	"controller (arrows, Z A, X B, A X, S Y, Q L, W R, Backspace Select,\n"
	"Enter Start). Click in the window to capture the mouse.\n");
}

static char *default_save(const char *prog)
{
	size_t n = strlen(prog);
	char *s = (char *)malloc(n + 5);
	const char *dot = strrchr(prog, '.'), *slash = strrchr(prog, '/');
	const char *bs = strrchr(prog, '\\');
	if (bs > slash) slash = bs;
	strcpy(s, prog);
	if (dot && (!slash || dot > slash)) s[dot - prog] = 0;
	strcat(s, ".sav");
	return s;
}

int main(int argc, char **argv)
{
#ifdef _WIN32
	/* Programs see and write bytes: no CR/LF translation on stdin or stdout */
	_setmode(_fileno(stdin), _O_BINARY);
	_setmode(_fileno(stdout), _O_BINARY);
#endif
	const char *prog = NULL, *disk = NULL, *save = NULL, *shot = NULL, *wavpath = NULL;
	const char *profile = NULL;
	int gdb_port = 0;
	int ran = 1;				/* the last frame ran: a debugger hadn't stopped it */
	int disk_ro = 0, no_save = 0, full = 0, no_audio = 0, headless = 0, semihost = 0;
	double scale = 0;				/* 0: not given, chosen to fit the screen */
	int hide_lo = -1, hide_hi = -1, fixed_random = -1;
	long frames = -1, frame = 0;
	uint16_t script_joy[6] = { 0 };
	char *save_alloc = NULL;
	SDL_Window *win = NULL;
	SDL_Renderer *ren = NULL;
	SDL_Texture *tex = NULL;
	SDL_AudioDeviceID dev = 0;
	static uint32_t pixels[FB_H][FB_W];
	int quit = 0, grabbed = 0, i;
	int debug_keys = getenv("MREMU_DEBUG_KEYS") != NULL;
	int kbjoy = 0;
	Uint64 freq, next_time;

	for (i = 1; i < argc; i++) {
		const char *a = argv[i];
		const char *arg = (i + 1 < argc) ? argv[i + 1] : NULL;
#define NEED() do { if (!arg) { fprintf(stderr, "%s needs a value\n", a); return 1; } i++; } while (0)
		if (!strcmp(a, "-d") || !strcmp(a, "--disk")) { NEED(); disk = arg; }
		else if (!strcmp(a, "--disk-ro")) disk_ro = 1;
		else if (!strcmp(a, "-s") || !strcmp(a, "--save")) { NEED(); save = arg; }
		else if (!strcmp(a, "--no-save")) no_save = 1;
		else if (!strcmp(a, "-k") || !strcmp(a, "--kbjoy")) kb_override = 1;
		else if (!strcmp(a, "--keyboard")) kb_override = 0;
		else if (!strcmp(a, "-f") || !strcmp(a, "--fullscreen")) full = 1;
		else if (!strcmp(a, "--scale")) { NEED(); scale = atof(arg); if (scale < 0.5) scale = 0.5; }
		else if (!strcmp(a, "--no-audio")) no_audio = 1;
		else if (!strcmp(a, "--headless")) headless = 1;
		else if (!strcmp(a, "--semihost")) semihost = 1;
		else if (!strcmp(a, "--gdb")) {
			char *end;
			long port;
			NEED();
			port = strtol(arg, &end, 10);
			if (*arg == 0 || *end != 0 || port < 1 || port > 65535) {
				fprintf(stderr, "bad GDB port: %s\n", arg);
				return 1;
			}
			gdb_port = (int)port;
		}
		else if (!strcmp(a, "--profile")) { NEED(); profile = arg; }
		else if (!strcmp(a, "--frames")) { NEED(); frames = atol(arg); }
		else if (!strcmp(a, "--fixed-random")) { NEED(); fixed_random = (int)strtol(arg, NULL, 0) & 255; }
		else if (!strcmp(a, "--hide-sprites")) {
			NEED();
			if (sscanf(arg, "%d-%d", &hide_lo, &hide_hi) != 2) { fprintf(stderr, "bad range: %s\n", arg); return 1; }
		}
		else if (!strcmp(a, "--screenshot")) { NEED(); shot = arg; }
		else if (!strcmp(a, "--wav")) { NEED(); wavpath = arg; }
		else if (!strcmp(a, "--event")) {
			NEED();
			if (parse_event(arg)) { fprintf(stderr, "bad event: %s\n", arg); return 1; }
		}
		else if (!strcmp(a, "-h") || !strcmp(a, "--help")) { usage(); return 0; }
		else if (a[0] == '-') { fprintf(stderr, "unknown option %s\n", a); usage(); return 1; }
		else prog = a;
#undef NEED
	}
	if (!prog) { usage(); return 1; }

	mr_init(&M);
	if (profile) mr_enable_call_profile(&M);
	M.vdp.hide_lo = hide_lo;
	M.vdp.hide_hi = hide_hi;
	M.fixed_random = fixed_random;
	M.semihost = semihost;
	if (!no_save && !save) save = save_alloc = default_save(prog);
	if (mr_load(&M, prog, no_save ? NULL : save)) {
		fprintf(stderr, "can't read %s\n", prog);
		return 1;
	}
	if (disk && mr_mount_disk(&M, disk, disk_ro)) {
		fprintf(stderr, "can't open the data disk %s\n", disk);
		return 1;
	}
	if (gdb_port && mr_gdb_init(&M, gdb_port) < 0) {
		mr_free(&M);
		free(save_alloc);
		return 1;
	}
	if (wavpath) {
		wav = fopen(wavpath, "wb");
		if (!wav) { fprintf(stderr, "can't write %s\n", wavpath); return 1; }
		wav_header();
	}

	if (headless) {
		/* As fast as possible, no host input */
		while ((frames < 0 || frame < frames) && M.sh_exit < 0) {
			if (ran) run_script(frame, script_joy);
			memcpy(M.joy, script_joy, sizeof(script_joy));
			ran = mr_run_frame(&M);
			drain_audio(0);
			if (ran) frame++;
		}
		goto done;
	}

	if (SDL_Init(SDL_INIT_VIDEO | SDL_INIT_GAMECONTROLLER | (no_audio ? 0 : SDL_INIT_AUDIO)) < 0) {
		fprintf(stderr, "SDL: %s\n", SDL_GetError());
		return 1;
	}
	SDL_SetHint(SDL_HINT_RENDER_SCALE_QUALITY, "nearest");
	if (scale == 0) {
		/* 2x keeps the pixels even in both modes. Leave room for a title bar: macOS
		   shrinks a window that doesn't fit, which would make them uneven. */
		SDL_Rect area;
		scale = 2;
		if (SDL_GetDisplayUsableBounds(0, &area) == 0 && (area.w < 1280 || area.h < 960 + 32)) scale = 1.5;
	}
	win = SDL_CreateWindow("MiSTeRocket", SDL_WINDOWPOS_CENTERED, SDL_WINDOWPOS_CENTERED,
	                       (int)(640 * scale), (int)(480 * scale),
	                       SDL_WINDOW_RESIZABLE | SDL_WINDOW_ALLOW_HIGHDPI |	/* 1.5x is 3 whole pixels on Retina */
	                       (full ? SDL_WINDOW_FULLSCREEN_DESKTOP : 0));
	if (!win) { fprintf(stderr, "SDL: %s\n", SDL_GetError()); return 1; }
	ren = SDL_CreateRenderer(win, -1, SDL_RENDERER_ACCELERATED);
	if (!ren) ren = SDL_CreateRenderer(win, -1, 0);
	SDL_RenderSetLogicalSize(ren, 640, 480);
	tex = SDL_CreateTexture(ren, SDL_PIXELFORMAT_ARGB8888, SDL_TEXTUREACCESS_STREAMING, 640, 480);

	if (!no_audio) {
		SDL_AudioSpec want, have;
		SDL_zero(want);
		want.freq = MR_CLOCK / AUDIO_DIV;
		want.format = AUDIO_S16SYS;
		want.channels = 2;
		want.samples = 1024;
		dev = SDL_OpenAudioDevice(NULL, 0, &want, &have, 0);	/* SDL converts the rate */
		if (!dev) fprintf(stderr, "no sound: %s\n", SDL_GetError());
		else SDL_PauseAudioDevice(dev, 0);
	}

	{
		/* Controllers already plugged in are announced as events, which
		 * haven't come yet: open them now so the mode starts right */
		int n = SDL_NumJoysticks();
		for (i = 0; i < n; i++) pad_add(i);
	}
	kbjoy = kbjoy_active();
	show_kb_mode(win);
	freq = SDL_GetPerformanceFrequency();
	next_time = SDL_GetPerformanceCounter();

	while (!quit && (frames < 0 || frame < frames) && M.sh_exit < 0) {
		SDL_Event ev;
		int mb;
		while (SDL_PollEvent(&ev)) {
			switch (ev.type) {
			case SDL_QUIT: quit = 1; break;
			case SDL_CONTROLLERDEVICEADDED: pad_add(ev.cdevice.which); break;
			case SDL_CONTROLLERDEVICEREMOVED: pad_remove(ev.cdevice.which); break;
			case SDL_KEYDOWN: case SDL_KEYUP: {
				SDL_Scancode s = ev.key.keysym.scancode;
				int down = (ev.type == SDL_KEYDOWN);
				if (debug_keys) {
					printf("key %s %s%s\n", SDL_GetScancodeName(s), down ? "down" : "up",
					       ev.key.repeat ? " (repeat)" : "");
					fflush(stdout);
				}
				if (down && !ev.key.repeat) {
					if (s == SDL_SCANCODE_F12) { mr_reset(&M); break; }
					if (s == SDL_SCANCODE_F11) {
						full = !full;
						SDL_SetWindowFullscreen(win, full ? SDL_WINDOW_FULLSCREEN_DESKTOP : 0);
						break;
					}
					if (s == SDL_SCANCODE_F10) {
						grabbed = 0;
						SDL_SetRelativeMouseMode(SDL_FALSE);
						break;
					}
					if (s == SDL_SCANCODE_F9) {
						kb_override = !kbjoy_active();
						break;
					}
				}
				if (s == SDL_SCANCODE_F9 || s == SDL_SCANCODE_F10 || s == SDL_SCANCODE_F11 ||
				    s == SDL_SCANCODE_F12) break;
				if (kbjoy && kbjoy_bit(s)) {
					uint16_t b = kbjoy_bit(s);
					if (down) kbjoy_state |= b; else kbjoy_state &= (uint16_t)~b;
				}
				else if (!ev.key.repeat) {
					/* Every other key goes to the program as a key, in either
					 * mode. On a Mac, Option is Alt (SDL's LALT and RALT). */
					uint16_t c = ps2_code(s);
					if (c) mr_key_event(&M, c >> 8, !down, (uint8_t)c);
				}
				break;
			}
			case SDL_MOUSEBUTTONDOWN:
				if (!grabbed) {
					grabbed = 1;
					SDL_SetRelativeMouseMode(SDL_TRUE);
					break;
				}
				/* fall through */
			case SDL_MOUSEBUTTONUP:
				if (!grabbed) break;
				mb = ev.button.button == SDL_BUTTON_LEFT ? 1 :
				     ev.button.button == SDL_BUTTON_RIGHT ? 2 :
				     ev.button.button == SDL_BUTTON_MIDDLE ? 4 : 0;
				if (ev.type == SDL_MOUSEBUTTONDOWN) M.mouse_btn |= (uint8_t)mb;
				else M.mouse_btn &= (uint8_t)~mb;
				break;
			case SDL_MOUSEMOTION:
				if (grabbed) mr_mouse_move(&M, ev.motion.xrel, ev.motion.yrel);
				break;
			case SDL_MOUSEWHEEL:
				/* PS/2 counts the wheel turned toward the user as positive */
				if (grabbed) mr_mouse_wheel(&M, ev.wheel.direction == SDL_MOUSEWHEEL_FLIPPED ?
				                                ev.wheel.y : -ev.wheel.y);
				break;
			case SDL_WINDOWEVENT:
				if (ev.window.event == SDL_WINDOWEVENT_FOCUS_LOST && grabbed) {
					grabbed = 0;
					SDL_SetRelativeMouseMode(SDL_FALSE);
				}
				break;
			default: break;
			}
		}

		if (kbjoy != kbjoy_active()) {
			/* Switched by F9, or a controller came or went */
			kbjoy = kbjoy_active();
			kbjoy_state = 0;
			show_kb_mode(win);
		}
		poll_pads();
		if (ran) run_script(frame, script_joy);
		for (i = 0; i < 6; i++) M.joy[i] |= script_joy[i];
		ran = mr_run_frame(&M);
		if (ran) frame++;
		drain_audio(dev);

		/* Picture: low-res lines are doubled both ways */
		{
			int y, x;
			if (M.vdp.frame_hires) memcpy(pixels, M.vdp.fb, sizeof(pixels));
			else {
				for (y = 0; y < 240; y++) {
					uint32_t *d0 = pixels[2 * y], *d1 = pixels[2 * y + 1];
					const uint32_t *s = M.vdp.fb[y];
					for (x = 0; x < 320; x++) d0[2 * x] = d0[2 * x + 1] = s[x] | 0xFF000000u;
					memcpy(d1, d0, sizeof(pixels[0]));
				}
			}
			if (M.vdp.frame_hires)
				for (y = 0; y < 480; y++)
					for (x = 0; x < 640; x++) pixels[y][x] |= 0xFF000000u;
			SDL_UpdateTexture(tex, NULL, pixels, sizeof(pixels[0]));
			SDL_RenderClear(ren);
			SDL_RenderCopy(ren, tex, NULL, NULL);
			SDL_RenderPresent(ren);
		}

		/* Pacing: by the sound card when there is sound (keeping about 50 ms
		 * queued), otherwise by the clock at the core's frame rate */
		if (dev) {
			Uint32 limit = (MR_CLOCK / AUDIO_DIV) * 4 / 20;		/* 50 ms, in bytes */
			if (SDL_GetQueuedAudioSize(dev) > limit * 4) SDL_ClearQueuedAudio(dev);
			while (SDL_GetQueuedAudioSize(dev) > limit) SDL_Delay(1);
		}
		else {
			Uint64 now;
			next_time += freq * (Uint64)(mr_vdp_line_clocks(&M) * mr_vdp_lines(&M)) / MR_CLOCK;
			now = SDL_GetPerformanceCounter();
			if (next_time > now) SDL_Delay((Uint32)((next_time - now) * 1000 / freq));
			else if (now - next_time > freq / 4) next_time = now;
		}
	}

done:
	mr_gdb_free(&M);
	if (profile && mr_write_call_profile(&M, profile)) {
		fprintf(stderr, "can't write call profile %s\n", profile);
		M.sh_exit = 1;
	}
	if (shot && save_ppm(shot)) fprintf(stderr, "can't write %s\n", shot);
	if (wav) {
		wav_header();
		fclose(wav);
	}
	mr_free(&M);
	free(save_alloc);
	if (!headless) {
		if (dev) SDL_CloseAudioDevice(dev);
		SDL_Quit();
	}
	fflush(stdout);
	return M.sh_exit >= 0 ? M.sh_exit : 0;
}
