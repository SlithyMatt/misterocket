#!/usr/bin/env python3
"""Exercise mremu's GDB Remote Serial Protocol stub."""

import os
import socket
import subprocess
import sys
import time


def read_exact(connection, length):
    data = b""
    while len(data) < length:
        chunk = connection.recv(length - len(data))
        if not chunk:
            raise RuntimeError("GDB connection closed")
        data += chunk
    return data


def read_packet(connection):
    if read_exact(connection, 1) != b"$":
        raise RuntimeError("expected an RSP packet")
    payload = bytearray()
    while True:
        char = read_exact(connection, 1)
        if char == b"#":
            break
        payload += char
    checksum = int(read_exact(connection, 2), 16)
    if sum(payload) & 0xff != checksum:
        raise RuntimeError("bad response checksum")
    return payload.decode("ascii")


def exchange(connection, command):
    payload = command.encode("ascii")
    checksum = sum(payload) & 0xff
    connection.sendall(b"$" + payload + b"#" + ("%02x" % checksum).encode())
    if read_exact(connection, 1) != b"+":
        raise RuntimeError("stub rejected packet %s" % command)
    return read_packet(connection)


def main():
    if len(sys.argv) != 3:
        raise RuntimeError("usage: gdbstub.py MREMU PROGRAM.R88")

    with socket.socket() as reservation:
        reservation.bind(("127.0.0.1", 0))
        port = reservation.getsockname()[1]

    process = subprocess.Popen(
        [os.path.abspath(sys.argv[1]), "--headless", "--no-save", "--gdb",
         str(port), os.path.abspath(sys.argv[2])],
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    connection = None
    try:
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            if process.poll() is not None:
                raise RuntimeError("mremu exited: %s" % process.communicate()[0])
            try:
                connection = socket.create_connection(("127.0.0.1", port), 0.25)
                break
            except OSError:
                time.sleep(0.02)
        if connection is None:
            raise RuntimeError("mremu did not open its GDB port")

        connection.settimeout(3)
        supported = exchange(
            connection,
            "qSupported:multiprocess+;swbreak+;hwbreak+;vContSupported+;"
            "QStartNoAckMode+")
        if "swbreak+" not in supported:
            raise RuntimeError("stub did not advertise software breakpoints")

        registers = bytes.fromhex(exchange(connection, "g"))
        if len(registers) != 60:
            raise RuntimeError("expected 60 register bytes, got %d" % len(registers))

        pc = int.from_bytes(registers[10:12], "little")
        old_pc = pc
        if not exchange(connection, "s").startswith("T05"):
            raise RuntimeError("single-step did not return a stop reply")
        registers = bytes.fromhex(exchange(connection, "g"))
        pc = int.from_bytes(registers[10:12], "little")
        if pc == old_pc:
            raise RuntimeError("single-step did not advance the PC")

        page = int.from_bytes(registers[44 + 2 * (pc >> 13):
                                       46 + 2 * (pc >> 13)], "little")
        address = page * 0x2000 + (pc & 0x1fff)
        response = exchange(connection, "Z0,%x,1" % address)
        if response != "OK":
            raise RuntimeError("could not insert software breakpoint at 0x%x: %s"
                               % (address, response))
        if "swbreak:" not in exchange(connection, "c"):
            raise RuntimeError("continue did not stop at the breakpoint")
        if exchange(connection, "z0,%x,1" % address) != "OK":
            raise RuntimeError("could not remove software breakpoint")
        print("ok")
        return 0
    finally:
        if connection is not None:
            connection.close()
        if process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (OSError, RuntimeError, ValueError) as error:
        print(error, file=sys.stderr)
        sys.exit(1)
