#!/usr/bin/env python3
"""Emit a goburping.py supported_versions_to_bytes line for one built version.

Given the vanilla binary, its `objdump -d` text, the address of the verifyServerCertificate
jump that the patch flipped, and the version, build the match/patch byte pair:

  2 bytes before the jump + the 6-byte jne + as many whole following instructions as needed
  so the pattern occurs EXACTLY ONCE in the binary.

Uniqueness matters: goburping patches every occurrence, so a too-short (ambiguous) pattern
corrupts unrelated jumps (e.g. Go 1.26's 8-byte form matches 10 sites).
"""
import sys

def parse_objdump(path):
    """Return (flat_bytes, addr->first_flat_index, list_of_instruction_byte_lists)."""
    flat, pos, instrs = [], {}, []
    for line in open(path):
        parts = line.rstrip("\n").split("\t")
        if len(parts) < 2:
            continue
        addr = parts[0].strip().rstrip(":")
        if not addr or any(c not in "0123456789abcdef" for c in addr):
            continue
        try:
            bs = [int(x, 16) for x in parts[1].split()]
        except ValueError:
            continue
        if len(parts) >= 3 and parts[2].strip():          # new instruction
            pos[addr] = len(flat); instrs.append([addr, bs])
        else:                                              # continuation of previous
            if instrs:
                instrs[-1][1].extend(bs)
        flat.extend(bs)
    return flat, pos, instrs

def main():
    binary, objdump, addr, version = sys.argv[1:5]
    flat, pos, instrs = parse_objdump(objdump)
    if addr not in pos:
        sys.exit(f"[!] address {addr} not found in disassembly")
    idx = pos[addr]
    if flat[idx] != 0x0f or flat[idx + 1] != 0x85:
        sys.exit(f"[!] instruction at {addr} is not a 0f 85 jne")

    data = open(binary, "rb").read()
    ti = next(i for i, ins in enumerate(instrs) if ins[0] == addr)  # instruction index of the jump
    follow = [ins[1] for ins in instrs[ti + 1:]]                    # following instructions' bytes

    patt = bytes(flat[idx - 2:idx + 6])                            # 2 prefix + 6 jump
    k = 0
    while data.count(patt) > 1 and k < len(follow) and k < 6:
        patt += bytes(follow[k]); k += 1
    if data.count(patt) != 1:
        print(f"[!] WARNING: pattern still matches {data.count(patt)} sites -- not unique, "
              f"patching would corrupt the binary", file=sys.stderr)

    old = bytearray(patt); new = bytearray(patt); new[3] = 0x84    # jne 85 -> je 84
    esc = lambda b: "".join(f"\\x{x:02x}" for x in b)
    minor = version.split(".")[1] if "." in version else version
    minor = "".join(c for c in minor if c.isdigit())
    print(f'    "{minor}": [[b"{esc(old)}", b"{esc(new)}"]],')

if __name__ == "__main__":
    main()
