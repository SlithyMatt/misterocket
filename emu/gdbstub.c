/* GDB Remote Serial Protocol server for mremu. */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <stdint.h>
#include "machine.h"
#include "gdbstub.h"

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
typedef SOCKET mr_socket;
#define MR_INVALID_SOCKET INVALID_SOCKET
#define MR_CLOSE_SOCKET closesocket
#else
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/select.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <arpa/inet.h>
#include <unistd.h>
#include <fcntl.h>
typedef int mr_socket;
#define MR_INVALID_SOCKET (-1)
#define MR_CLOSE_SOCKET close
#endif

#define GDB_RX_SIZE 8192
#define GDB_REG_COUNT 32
#define GDB_MAX_BREAKPOINTS 64
#define GDB_PHYSICAL_BANK_BASE 0x10000u
/* Most bytes in one memory reply: as hex, they fill PacketSize ($1000) */
#define GDB_MAX_READ 2048
/* While the CPU runs, steps between looks at the sockets (a power of 2) */
#define GDB_POLL_STEPS 256
/* While it is stopped, how long to wait for the debugger (milliseconds)
 * before going back to the window's events, and how many packets to answer
 * at most */
#define GDB_WAIT_MS 10
#define GDB_WAIT_PACKETS 256

/* A send to a closed connection must fail, not raise SIGPIPE; where this
 * flag is missing (macOS), SO_NOSIGPIPE on the socket does it */
#ifdef MSG_NOSIGNAL
#define MR_SEND_FLAGS MSG_NOSIGNAL
#else
#define MR_SEND_FLAGS 0
#endif

enum { GDB_STOPPED, GDB_CONTINUE, GDB_STEP };

struct mr_gdb_stub {
	mr_socket listener;
	mr_socket client;
	char rx[GDB_RX_SIZE];
	size_t rx_len;
	uint32_t breakpoints[GDB_MAX_BREAKPOINTS];
	size_t breakpoint_count;
	uint32_t last_breakpoint;
	uint32_t skip_breakpoint;
	int has_last_breakpoint;
	int skip_breakpoint_once;
	int state;
	int detached;			/* the debugger sent D: run without it */
	unsigned polls;
	int no_ack;
	int winsock_started;
};

static int socket_readable(mr_socket s, int wait_ms)
{
	fd_set readfds;
	struct timeval timeout;
	FD_ZERO(&readfds);
	FD_SET(s, &readfds);
	timeout.tv_sec = 0;
	timeout.tv_usec = wait_ms * 1000;
#ifdef _WIN32
	return select(0, &readfds, NULL, NULL, &timeout);
#else
	return select(s + 1, &readfds, NULL, NULL, &timeout);
#endif
}

static int set_nonblocking(mr_socket s)
{
#ifdef _WIN32
	u_long enabled = 1;
	return ioctlsocket(s, FIONBIO, &enabled) == 0 ? 0 : -1;
#else
	int flags = fcntl(s, F_GETFL, 0);
	return flags >= 0 && fcntl(s, F_SETFL, flags | O_NONBLOCK) == 0 ? 0 : -1;
#endif
}

static int send_all(mr_socket s, const char *data, size_t len)
{
	size_t sent = 0;
	while (sent < len) {
#ifdef _WIN32
		int n = send(s, data + sent, (int)(len - sent), 0);
#else
		ssize_t n = send(s, data + sent, len - sent, MR_SEND_FLAGS);
#endif
		if (n <= 0) return -1;
		sent += (size_t)n;
	}
	return 0;
}

static int send_packet(struct mr_gdb_stub *g, const char *payload)
{
	char packet[GDB_RX_SIZE];
	size_t len = strlen(payload), i;
	unsigned checksum = 0;
	if (len + 4 >= sizeof(packet)) return -1;
	packet[0] = '$';
	memcpy(packet + 1, payload, len);
	for (i = 0; i < len; i++) checksum += (unsigned char)payload[i];
	packet[len + 1] = '#';
	packet[len + 2] = "0123456789abcdef"[(checksum >> 4) & 15];
	packet[len + 3] = "0123456789abcdef"[checksum & 15];
	return send_all(g->client, packet, len + 4);
}

static void disconnect_client(struct mr_gdb_stub *g)
{
	if (g->client != MR_INVALID_SOCKET) {
		MR_CLOSE_SOCKET(g->client);
		g->client = MR_INVALID_SOCKET;
	}
	g->rx_len = 0;
	/* After a detach the program runs on; if the connection was just lost,
	 * it waits for the debugger to come back */
	g->state = g->detached ? GDB_CONTINUE : GDB_STOPPED;
	g->breakpoint_count = 0;
	g->has_last_breakpoint = 0;
	g->skip_breakpoint_once = 0;
}

static uint32_t physical_pc(const mr_machine *m)
{
	uint16_t pc = m->cpu.pc;
	return (uint32_t)m->page[pc >> 13] * 0x2000u + (pc & 0x1fffu);
}

static void set_pc(mr_machine *m, uint32_t pc)
{
	if (pc >= GDB_PHYSICAL_BANK_BASE && pc < SDRAM_SIZE) {
		m->page[5] = (uint16_t)(pc >> 13);
		m->cpu.pc = (uint16_t)(0xa000u + (pc & 0x1fffu));
	} else {
		m->cpu.pc = (uint16_t)pc;
	}
}

static int memory_read(mr_machine *m, uint32_t address, uint8_t *data,
		       size_t length)
{
	size_t i;
	if (address >= SDRAM_SIZE || length > SDRAM_SIZE - address) return -1;
	for (i = 0; i < length; i++) {
		uint32_t at = address + (uint32_t)i;
		if (at < 0x10000u) {
			int penalty = m->penalty;
			data[i] = m->cpu.read(&m->cpu, (uint16_t)at);
			m->penalty = penalty;
		} else {
			data[i] = m->sdram[at];
		}
	}
	return 0;
}

static int memory_write(mr_machine *m, uint32_t address, const uint8_t *data,
			size_t length)
{
	size_t i;
	if (address >= SDRAM_SIZE || length > SDRAM_SIZE - address) return -1;
	for (i = 0; i < length; i++) {
		uint32_t at = address + (uint32_t)i;
		if (at < 0x10000u) {
			int penalty = m->penalty;
			m->cpu.write(&m->cpu, (uint16_t)at, data[i]);
			m->penalty = penalty;
		} else {
			m->sdram[at] = data[i];
		}
	}
	return 0;
}

static unsigned register_size(unsigned reg)
{
	if (reg == 0 || reg == 1 || reg == 2 || reg == 6) return 1;
	if (reg == 7) return 2;
	if (reg < GDB_REG_COUNT) return 2;
	return 0;
}

static int register_read(mr_machine *m, unsigned reg, uint8_t *out)
{
	uint16_t value;
	switch (reg) {
	case 0: out[0] = m->cpu.a; return 0;
	case 1: out[0] = m->cpu.b; return 0;
	case 2: out[0] = m->cpu.c; return 0;
	case 3: value = m->cpu.dd; break;
	case 4: value = m->cpu.ee; break;
	case 5: value = m->cpu.sp; break;
	case 6: out[0] = r88_get_p(&m->cpu); return 0;
	case 7: value = m->cpu.pc; break;
	default:
		if (reg < 8 || reg >= GDB_REG_COUNT) return -1;
		if (reg < 24)
			return memory_read(m, 0xff00u + (reg - 8) * 2u, out, 2);
		value = m->page[reg - 24];
		break;
	}
	out[0] = (uint8_t)value;
	out[1] = (uint8_t)(value >> 8);
	return 0;
}

static void set_status(mr_machine *m, uint8_t p)
{
	m->cpu.s = (p >> 7) & 1;
	m->cpu.z = (p >> 6) & 1;
	m->cpu.carry = (p >> 5) & 1;
	m->cpu.i = (p >> 4) & 1;
	m->cpu.d = (p >> 3) & 1;
	m->cpu.v = (p >> 1) & 1;
}

static int register_write(mr_machine *m, unsigned reg, const uint8_t *in)
{
	uint16_t value = (uint16_t)(in[0] | ((uint16_t)in[1] << 8));
	switch (reg) {
	case 0: m->cpu.a = in[0]; return 0;
	case 1: m->cpu.b = in[0]; return 0;
	case 2: m->cpu.c = in[0]; return 0;
	case 3: m->cpu.dd = value; return 0;
	case 4: m->cpu.ee = value; return 0;
	case 5: m->cpu.sp = value; return 0;
	case 6: set_status(m, in[0]); return 0;
	case 7: m->cpu.pc = value; return 0;
	default:
		if (reg < 8 || reg >= GDB_REG_COUNT) return -1;
		if (reg < 24)
			return memory_write(m, 0xff00u + (reg - 8) * 2u, in, 2);
		m->page[reg - 24] = value;
		return 0;
	}
}

static int hex_value(char c)
{
	if (c >= '0' && c <= '9') return c - '0';
	if (c >= 'a' && c <= 'f') return c - 'a' + 10;
	if (c >= 'A' && c <= 'F') return c - 'A' + 10;
	return -1;
}

static int parse_hex(const char *text, const char **end, uint32_t *value)
{
	uint32_t n = 0;
	const char *p = text;
	int digit;
	if (!p || hex_value(*p) < 0) return -1;
	while ((digit = hex_value(*p)) >= 0) {
		if (n > (UINT32_MAX - (unsigned)digit) / 16) return -1;
		n = n * 16 + (unsigned)digit;
		p++;
	}
	if (p == text) return -1;
	*value = n;
	if (end) *end = p;
	return 0;
}

static void reply(struct mr_gdb_stub *g, const char *text)
{
	if (g->client == MR_INVALID_SOCKET) return;
	if (send_packet(g, text) < 0) disconnect_client(g);
}

static void send_stop(struct mr_gdb_stub *g, mr_machine *m, int signal,
		      int software_breakpoint)
{
	char packet[64];
	g->state = GDB_STOPPED;
	g->has_last_breakpoint = software_breakpoint;
	if (software_breakpoint) g->last_breakpoint = physical_pc(m);
	snprintf(packet, sizeof(packet), software_breakpoint
		 ? "T%02xswbreak:;thread:1;" : "T%02xthread:1;", signal);
	reply(g, packet);
}

static void stop_for_breakpoint(struct mr_gdb_stub *g, mr_machine *m)
{
	send_stop(g, m, 5, 1);
}

static void stop_for_interrupt(struct mr_gdb_stub *g, mr_machine *m)
{
	send_stop(g, m, 2, 0);
}

static void append_hex(char *out, size_t *at, const uint8_t *bytes, size_t len)
{
	static const char digits[] = "0123456789abcdef";
	size_t i;
	for (i = 0; i < len; i++) {
		out[(*at)++] = digits[bytes[i] >> 4];
		out[(*at)++] = digits[bytes[i] & 15];
	}
}

static int decode_hex(const char *text, uint8_t *out, size_t len)
{
	size_t i;
	for (i = 0; i < len; i++) {
		int hi = hex_value(text[2 * i]);
		int lo = hex_value(text[2 * i + 1]);
		if (hi < 0 || lo < 0) return -1;
		out[i] = (uint8_t)((hi << 4) | lo);
	}
	return 0;
}

static void registers_reply(struct mr_gdb_stub *g, mr_machine *m)
{
	char packet[128];
	uint8_t bytes[4];
	size_t at = 0;
	unsigned reg;
	for (reg = 0; reg < GDB_REG_COUNT; reg++) {
		unsigned size = register_size(reg);
		if (register_read(m, reg, bytes) < 0) {
			reply(g, "E01");
			return;
		}
		append_hex(packet, &at, bytes, size);
	}
	packet[at] = 0;
	reply(g, packet);
}

static int parse_memory_fields(const char *text, uint32_t *address,
			       uint32_t *length, const char **end)
{
	const char *p;
	if (parse_hex(text, &p, address) < 0 || *p++ != ','
	    || parse_hex(p, &p, length) < 0)
		return -1;
	if (end) *end = p;
	return 0;
}

static int breakpoint_find(const struct mr_gdb_stub *g, uint32_t address)
{
	size_t i;
	for (i = 0; i < g->breakpoint_count; i++)
		if (g->breakpoints[i] == address) return (int)i;
	return -1;
}

static int breakpoint_add(struct mr_gdb_stub *g, uint32_t address)
{
	if (breakpoint_find(g, address) >= 0) return 0;
	if (g->breakpoint_count == GDB_MAX_BREAKPOINTS) return -1;
	g->breakpoints[g->breakpoint_count++] = address;
	return 0;
}

static void breakpoint_remove(struct mr_gdb_stub *g, uint32_t address)
{
	int index = breakpoint_find(g, address);
	if (index < 0) return;
	g->breakpoint_count--;
	g->breakpoints[index] = g->breakpoints[g->breakpoint_count];
}

static void set_run_state(struct mr_gdb_stub *g, mr_machine *m, int step,
			  const char *address)
{
	uint32_t pc;
	const char *end;
	if (address && parse_hex(address, &end, &pc) == 0 && *end == 0)
		set_pc(m, pc);
	if (!step && g->has_last_breakpoint
	    && physical_pc(m) == g->last_breakpoint) {
		g->skip_breakpoint = g->last_breakpoint;
		g->skip_breakpoint_once = 1;
	}
	g->has_last_breakpoint = 0;
	g->state = step ? GDB_STEP : GDB_CONTINUE;
}

static void handle_packet(struct mr_gdb_stub *g, mr_machine *m, char *packet)
{
	char response[GDB_RX_SIZE];
	uint32_t address, length, reg;
	const char *p, *end;
	uint8_t bytes[4096];
	size_t i, total;

	if (packet[0] == '?') {
		if (m->sh_exit >= 0) {
			snprintf(response, sizeof(response), "W%02x", m->sh_exit & 255);
			reply(g, response);
		} else {
			reply(g, "S05");
		}
	} else if (!strncmp(packet, "qSupported", 10)) {
		reply(g, "PacketSize=1000;swbreak+;vContSupported+;QStartNoAckMode+");
	} else if (!strcmp(packet, "QStartNoAckMode")) {
		reply(g, "OK");
		g->no_ack = 1;
	} else if (!strcmp(packet, "qAttached")) {
		reply(g, "1");
	} else if (!strcmp(packet, "qC")) {
		reply(g, "QC1");
	} else if (!strcmp(packet, "qfThreadInfo")) {
		reply(g, "m1");
	} else if (!strcmp(packet, "qsThreadInfo")) {
		reply(g, "l");
	} else if (!strcmp(packet, "qOffsets")) {
		reply(g, "Text=0;Data=0;Bss=0");
	} else if (!strncmp(packet, "qSymbol::", 9)) {
		reply(g, "OK");
	} else if (!strncmp(packet, "qTStatus", 8)) {
		reply(g, "T0");
	} else if (packet[0] == 'H' || packet[0] == 'T') {
		reply(g, "OK");
	} else if (packet[0] == 'g') {
		registers_reply(g, m);
	} else if (packet[0] == 'G') {
		total = 0;
		for (i = 0; i < GDB_REG_COUNT; i++) total += register_size((unsigned)i);
		if (strlen(packet + 1) != total * 2
		    || decode_hex(packet + 1, bytes, total) < 0) {
			reply(g, "E01");
			return;
		}
		p = (const char *)bytes;
		total = 0;
		for (i = 0; i < GDB_REG_COUNT; i++) {
			unsigned size = register_size((unsigned)i);
			if (register_write(m, (unsigned)i, (const uint8_t *)p + total) < 0) {
				reply(g, "E01");
				return;
			}
			total += size;
		}
		reply(g, "OK");
	} else if (packet[0] == 'p') {
		if (parse_hex(packet + 1, &end, &reg) < 0 || *end != 0
		    || reg >= GDB_REG_COUNT || !register_size(reg)
		    || register_read(m, reg, bytes) < 0) {
			reply(g, "E01");
			return;
		}
		total = 0;
		append_hex(response, &total, bytes, register_size(reg));
		response[total] = 0;
		reply(g, response);
	} else if (packet[0] == 'P') {
		if (parse_hex(packet + 1, &end, &reg) < 0 || *end++ != '='
		    || reg >= GDB_REG_COUNT || !register_size(reg)
		    || strlen(end) != register_size(reg) * 2
		    || decode_hex(end, bytes, register_size(reg)) < 0
		    || register_write(m, reg, bytes) < 0) {
			reply(g, "E01");
			return;
		}
		reply(g, "OK");
	} else if (packet[0] == 'm') {
		if (parse_memory_fields(packet + 1, &address, &length, &end) < 0
		    || *end != 0) {
			reply(g, "E01");
			return;
		}
		/* A reply may be shorter than asked for */
		if (length > GDB_MAX_READ) length = GDB_MAX_READ;
		if (memory_read(m, address, bytes, length) < 0) {
			reply(g, "E01");
			return;
		}
		total = 0;
		append_hex(response, &total, bytes, length);
		response[total] = 0;
		reply(g, response);
	} else if (packet[0] == 'M') {
		if (parse_memory_fields(packet + 1, &address, &length, &end) < 0
		    || *end++ != ':' || length > sizeof(bytes)
		    || strlen(end) != length * 2
		    || decode_hex(end, bytes, length) < 0
		    || memory_write(m, address, bytes, length) < 0) {
			reply(g, "E01");
			return;
		}
		reply(g, "OK");
	} else if ((packet[0] == 'Z' || packet[0] == 'z')
		   && packet[1] == '0' && packet[2] == ',') {
		if (parse_memory_fields(packet + 3, &address, &length, &end) < 0
		    || *end != 0) {
			reply(g, "E01");
			return;
		}
		(void)length;
		if (packet[0] == 'Z') {
			if (breakpoint_add(g, address) < 0) reply(g, "E01");
			else reply(g, "OK");
		} else {
			breakpoint_remove(g, address);
			reply(g, "OK");
		}
	} else if (packet[0] == 'c' || packet[0] == 's') {
		set_run_state(g, m, packet[0] == 's', packet[1] ? packet + 1 : NULL);
	} else if (packet[0] == 'C' || packet[0] == 'S') {
		/* Csig or Csig;address: there are no signals to deliver */
		p = strchr(packet, ';');
		set_run_state(g, m, packet[0] == 'S', p ? p + 1 : NULL);
	} else if (!strcmp(packet, "vCont?")) {
		reply(g, "vCont;c;C;s;S");
	} else if (!strncmp(packet, "vCont;", 6)) {
		if (packet[6] == 'c' || packet[6] == 'C')
			set_run_state(g, m, 0, NULL);
		else if (packet[6] == 's' || packet[6] == 'S')
			set_run_state(g, m, 1, NULL);
		else
			reply(g, "");
	} else if (!strcmp(packet, "D")) {
		reply(g, "OK");
		g->detached = 1;
		g->state = GDB_CONTINUE;
		g->breakpoint_count = 0;
		g->has_last_breakpoint = 0;
		g->skip_breakpoint_once = 0;
	} else if (!strcmp(packet, "!")) {
		reply(g, "OK");
	} else if (!strcmp(packet, "k")) {
		m->running = 0;
		disconnect_client(g);
	} else {
		reply(g, "");
	}
}

static void process_input(struct mr_gdb_stub *g, mr_machine *m)
{
	size_t consumed = 0;
	while (consumed < g->rx_len) {
		size_t hash, end;
		unsigned checksum = 0;
		int hi, lo;
		char packet[GDB_RX_SIZE];
		if (g->rx[consumed] == '+' || g->rx[consumed] == '-') {
			consumed++;
			continue;
		}
		if ((unsigned char)g->rx[consumed] == 3) {
			consumed++;
			if (g->state != GDB_STOPPED) stop_for_interrupt(g, m);
			continue;
		}
		if (g->rx[consumed] != '$') {
			consumed++;
			continue;
		}
		for (hash = consumed + 1; hash < g->rx_len && g->rx[hash] != '#'; hash++)
			checksum += (unsigned char)g->rx[hash];
		if (hash + 2 >= g->rx_len) break;
		hi = hex_value(g->rx[hash + 1]);
		lo = hex_value(g->rx[hash + 2]);
		end = hash + 3;
		if (hi < 0 || lo < 0
		    || (checksum & 0xffu) != (unsigned)((hi << 4) | lo)) {
			if (!g->no_ack && send_all(g->client, "-", 1) < 0) {
				disconnect_client(g);
				return;
			}
			consumed = end;
			continue;
		}
		if (!g->no_ack && send_all(g->client, "+", 1) < 0) {
			disconnect_client(g);
			return;
		}
		if (hash - consumed - 1 >= sizeof(packet)) {
			disconnect_client(g);
			return;
		}
		memcpy(packet, g->rx + consumed + 1, hash - consumed - 1);
		packet[hash - consumed - 1] = 0;
		handle_packet(g, m, packet);
		if (g->client == MR_INVALID_SOCKET) return;
		consumed = end;
	}
	if (consumed) {
		g->rx_len -= consumed;
		memmove(g->rx, g->rx + consumed, g->rx_len);
	}
	if (g->rx_len == sizeof(g->rx)) disconnect_client(g);
}

int mr_gdb_init(struct mr_machine *machine, int port)
{
	struct mr_gdb_stub *g;
	struct sockaddr_in address;
	int one = 1;
#ifdef _WIN32
	WSADATA data;
#endif
	g = (struct mr_gdb_stub *)calloc(1, sizeof(*g));
	if (!g) {
		fprintf(stderr, "GDB: out of memory\n");
		return -1;
	}
	g->listener = MR_INVALID_SOCKET;
	g->client = MR_INVALID_SOCKET;
#ifdef _WIN32
	if (WSAStartup(MAKEWORD(2, 2), &data) != 0) {
		fprintf(stderr, "GDB: WSAStartup failed\n");
		free(g);
		return -1;
	}
	g->winsock_started = 1;
#endif
	g->listener = socket(AF_INET, SOCK_STREAM, 0);
	if (g->listener == MR_INVALID_SOCKET) goto socket_error;
	setsockopt(g->listener, SOL_SOCKET, SO_REUSEADDR, (const char *)&one,
		   sizeof(one));
#ifndef _WIN32
#ifdef SO_NOSIGPIPE
	setsockopt(g->listener, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
#endif
	memset(&address, 0, sizeof(address));
	address.sin_family = AF_INET;
	address.sin_port = htons((unsigned short)port);
	address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (bind(g->listener, (struct sockaddr *)&address, sizeof(address)) < 0
	    || listen(g->listener, 1) < 0 || set_nonblocking(g->listener) < 0)
		goto socket_error;
	machine->gdb = g;
	printf("GDB server listening on 127.0.0.1:%d\n", port);
	fflush(stdout);
	return 0;

socket_error:
#ifdef _WIN32
	fprintf(stderr, "GDB: socket setup failed (%d)\n", WSAGetLastError());
#else
	perror("GDB socket setup");
#endif
	if (g->listener != MR_INVALID_SOCKET) MR_CLOSE_SOCKET(g->listener);
#ifdef _WIN32
	if (g->winsock_started) WSACleanup();
#endif
	free(g);
	return -1;
}

void mr_gdb_free(struct mr_machine *machine)
{
	struct mr_gdb_stub *g = machine->gdb;
	if (!g) return;
	disconnect_client(g);
	if (g->listener != MR_INVALID_SOCKET) MR_CLOSE_SOCKET(g->listener);
#ifdef _WIN32
	if (g->winsock_started) WSACleanup();
#endif
	free(g);
	machine->gdb = NULL;
}

/* Whether the CPU may run its next instruction. *active: the debugger sent
 * something. */
static int poll_once(struct mr_machine *machine, int *active)
{
	struct mr_gdb_stub *g = machine->gdb;
	int wait_ms = g->state == GDB_STOPPED ? GDB_WAIT_MS : 0;
	*active = 0;
	if (g->state == GDB_CONTINUE && (++g->polls & (GDB_POLL_STEPS - 1)))
		goto run;
	if (g->client == MR_INVALID_SOCKET) {
		if (socket_readable(g->listener, wait_ms) > 0) {
			struct sockaddr_in peer;
#ifdef _WIN32
			int length = sizeof(peer);
#else
			socklen_t length = sizeof(peer);
#endif
			g->client = accept(g->listener, (struct sockaddr *)&peer, &length);
			if (g->client != MR_INVALID_SOCKET) {
				int one = 1;
				/* Each reply is small and awaited: without this, Nagle's
				   algorithm holds one until the last is acknowledged,
				   which on Linux takes a delayed ACK (40 ms a step) */
				setsockopt(g->client, IPPROTO_TCP, TCP_NODELAY,
					   (const char *)&one, sizeof(one));
#ifndef _WIN32
#ifdef SO_NOSIGPIPE
				setsockopt(g->client, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
#endif
				*active = 1;
				g->no_ack = 0;
				g->detached = 0;
				g->state = GDB_STOPPED;
				g->has_last_breakpoint = 0;
				g->rx_len = 0;
				printf("GDB client connected\n");
				fflush(stdout);
			}
		}
		if (g->client == MR_INVALID_SOCKET) goto run;
	}

	if (socket_readable(g->client, wait_ms) > 0) {
		size_t available = sizeof(g->rx) - g->rx_len;
#ifdef _WIN32
		int n = recv(g->client, g->rx + g->rx_len, (int)available, 0);
#else
		ssize_t n = recv(g->client, g->rx + g->rx_len, available, 0);
#endif
		if (n <= 0) {
			disconnect_client(g);
			goto run;
		}
		*active = 1;
		g->rx_len += (size_t)n;
		process_input(g, machine);
	}
run:
	if (g->state == GDB_STOPPED) return 0;
	/* A single step is the program's next instruction, not the start of an
	 * interrupt handler: interrupts wait for the program to continue */
	machine->cpu.hold = g->state == GDB_STEP;
	if (g->state == GDB_CONTINUE) {
		uint32_t pc = physical_pc(machine);
		if (g->skip_breakpoint_once) {
			if (pc == g->skip_breakpoint) {
				g->skip_breakpoint_once = 0;
				return 1;
			}
			g->skip_breakpoint_once = 0;
		}
		if (breakpoint_find(g, pc) >= 0) {
			stop_for_breakpoint(g, machine);
			return 0;
		}
	}
	return 1;
}

int mr_gdb_poll(struct mr_machine *machine)
{
	int i, active, run = 1;
	if (!machine->gdb) return 1;
	for (i = 0; i < GDB_WAIT_PACKETS; i++) {
		run = poll_once(machine, &active);
		if (run || !active) break;
	}
	return run;
}

void mr_gdb_after_step(struct mr_machine *machine, int steps)
{
	struct mr_gdb_stub *g = machine->gdb;
	if (!g || g->client == MR_INVALID_SOCKET) return;
	if (machine->sh_exit >= 0) {
		char packet[8];
		snprintf(packet, sizeof(packet), "W%02x", machine->sh_exit & 255);
		g->state = GDB_STOPPED;
		reply(g, packet);
		return;
	}
	if (g->state == GDB_STEP) {
		(void)steps;
		send_stop(g, machine, 5, 0);
	}
}

