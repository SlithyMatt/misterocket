"""Check mremu's CPU against the ROCKET88 instruction docs.

Runs rtl/rocket88/tools/check_doc_examples.py's checks (every example in
rtl/rocket88/doc, with its `; A = $42, carry = 1` comments, and every cycle
count in the docs' opcode tables) on tests/cputrace instead of the Verilog
core.

    python3 tests/cpu_docs.py <path to cputrace>
"""
import glob
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROCKET88 = os.path.join(HERE, "..", "..", "rtl", "rocket88")
sys.path.insert(0, os.path.join(ROCKET88, "tools"))
import check_doc_examples as cde  # noqa: E402

TRACE = os.path.abspath(sys.argv[1])


def run(mem, stop, workdir, max_clocks=20000):
    hex_path = os.path.join(workdir, "prog.hex")
    with open(hex_path, "w") as f:
        for addr in sorted(mem):
            f.write("@%04x %02x\n" % (addr, mem[addr]))
    out = subprocess.run([TRACE, "+hex=" + hex_path, "+stop=%04x" % stop, "+max=%d" % max_clocks],
                         capture_output=True, text=True, check=True).stdout
    return out.splitlines()


cde.run = run


def main():
    workdir = os.path.join(HERE, "out")
    os.makedirs(workdir, exist_ok=True)
    total = bad = 0
    for path in sorted(glob.glob(os.path.join(cde.ROOT, "doc", "*.md"))):
        for start, lines in cde.code_blocks(path):
            total += 1
            try:
                failures = cde.check_block(lines, workdir, start)
            except cde.AsmError as e:
                failures = ["assembly error: %s" % e]
            if failures:
                bad += 1
                print("FAIL %s:%d" % (os.path.basename(path), start))
                for f in failures:
                    print("     " + f)
    timed, cycle_failures = cde.check_cycles(workdir)
    for f in cycle_failures:
        print("FAIL " + f)
    if bad or cycle_failures:
        print("%d of %d doc examples FAILED, %d of %d cycle counts FAILED" % (
            bad, total, len(cycle_failures), timed))
        sys.exit(1)
    print("ok" if total and timed else "nothing checked")


if __name__ == "__main__":
    main()
