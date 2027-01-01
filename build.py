#!/usr/bin/env python3
"""Make a bootable, talking Apple II disk from a version 3 Z-machine story.

usage: build.py STORY.z3 -o OUTPUT.dsk

The interpreter comes from a disk image of The Lurking Horror, and Textalker
3.1.3 from a DOS 3.3 disk image.  See README.md.
"""
import argparse, hashlib, pathlib, struct, subprocess, sys, tempfile

HERE = pathlib.Path(__file__).resolve().parent
SECTOR, TRACKS = 256, 35
# DOS 3.3 order image: physical sector -> position in the track
DOS_ORDER = [0, 7, 14, 6, 13, 5, 12, 4, 11, 3, 10, 2, 9, 1, 8, 15]
# Infocom's interleave: interpreter's sector number -> physical sector.  (This
# is also in the boot sector, at $0835.)
INTERLEAVE = [0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15]

TERP_BASE, TERP_SECTORS = 0x0800, 33          # tracks 0, 1 and track 2 sector 0
TERP_SHA = "0943bc239954d74d7941b0fcf9e886a916c634bd610bfe16e76f982ad79b343f"
TT_BASE, TT_ZERO_PAGE = 0xD000, 0xFE          # the zero page isn't stored
TT_SHA = "9bf638e0b2cdabc12cb681d8e4fb15e03fdf85aae494b1d47cd959415ce96579"
STORY_TRACK = 5
STORY_MAX = (TRACKS - STORY_TRACK) * 16 * SECTOR


def fail(msg):
    sys.exit("build.py: " + msg)


def position(n):
    """Byte offset in the image of the interpreter's n'th sector."""
    track, sector = divmod(n, 16)
    return (track * 16 + DOS_ORDER[INTERLEAVE[sector]]) * SECTOR


def dos33_read(img, name):
    """Contents of a binary file on a DOS 3.3 disk."""
    def ts(t, s):
        return img[(t * 16 + s) * SECTOR:][:SECTOR]
    vtoc = ts(17, 0)
    t, s = vtoc[1], vtoc[2]
    while t:
        cat = ts(t, s)
        for e in range(11, 256, 35):
            entry = cat[e:e + 35]
            if entry[0] in (0, 0xFF):
                continue
            if bytes(b & 0x7F for b in entry[3:33]).decode("ascii").rstrip() != name:
                continue
            data, lt, ls = b"", entry[0], entry[1]
            while lt:
                lst = ts(lt, ls)
                for i in range(12, 256, 2):
                    if lst[i]:
                        data += ts(lst[i], lst[i + 1])
                lt, ls = lst[1], lst[2]
            return data[4:4 + struct.unpack_from("<H", data, 2)[0]]
        t, s = cat[1], cat[2]
    fail(f"{name} not found on the Textalker disk")


def check(what, data, want):
    if hashlib.sha256(data).hexdigest() != want:
        fail(f"{what} is not the version these patches were written for")


def assemble(listing=None):
    with tempfile.TemporaryDirectory() as tmp:
        obj, out = pathlib.Path(tmp, "talk.o"), pathlib.Path(tmp, "talk.bin")
        cmd = ["ca65", HERE / "src" / "talk.s", "-o", obj]
        if listing:
            cmd += ["-l", listing]
        try:
            subprocess.run(cmd, check=True)
            subprocess.run(["ld65", "-t", "none", obj, "-o", out], check=True)
        except FileNotFoundError:
            fail("ca65 and ld65 are needed; install cc65")
        except subprocess.CalledProcessError:
            fail("assembly failed")
        return out.read_bytes()


def apply(patches, terp, tt, verbose):
    pos = 0
    while pos < len(patches):
        addr, n = struct.unpack_from("<HH", patches, pos)
        new = patches[pos + 4:pos + 4 + n]
        pos += 4 + n
        mem, base = (tt, TT_BASE) if addr >= TT_BASE else (terp, TERP_BASE)
        at = addr - base
        if at < 0 or at + n > len(mem):
            fail(f"patch at ${addr:04X} is out of range")
        if verbose:
            print(f"${addr:04X}: {mem[at:at + n][:24].hex(' ')}\n    -> {new[:24].hex(' ')}")
        mem[at:at + n] = new


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    p.add_argument("story", help="version 3 story file")
    p.add_argument("-o", "--output", required=True, help="disk image to write (.dsk, DOS order)")
    p.add_argument("--terp-disk", default=HERE / "source-disks" / "lurking_horror.dsk")
    p.add_argument("--textalker-disk", default=HERE / "source-disks" / "textalker.dsk")
    p.add_argument("--listing", help="write an assembly listing of the patches")
    p.add_argument("-v", "--verbose", action="store_true", help="show each patch")
    a = p.parse_args()

    story = pathlib.Path(a.story).read_bytes()
    if len(story) < 64 or story[0] != 3:
        fail(f"{a.story} is not a version 3 story file"
             + (f" (it's version {story[0]})" if story and story[0] in range(1, 9) else ""))
    if len(story) > STORY_MAX:
        # Padding after the end doesn't matter
        used = struct.unpack_from(">H", story, 0x1A)[0] * 2
        if used and used <= STORY_MAX:
            story = story[:STORY_MAX]
        else:
            fail(f"the story is {len(story)} bytes; at most {STORY_MAX} will fit")

    src = pathlib.Path(a.terp_disk).read_bytes()
    terp = bytearray(b"".join(src[position(n):][:SECTOR] for n in range(TERP_SECTORS)))
    check("the interpreter on " + str(a.terp_disk), terp, TERP_SHA)
    tt = bytearray(dos33_read(pathlib.Path(a.textalker_disk).read_bytes(), "TEXTALKER.OBJ"))
    check("TEXTALKER.OBJ on " + str(a.textalker_disk), tt, TT_SHA)
    tt = tt.ljust(0x3000, b"\0")

    apply(assemble(a.listing), terp, tt, a.verbose)
    pages = [tt[i:i + SECTOR] for i in range(0, len(tt), SECTOR)]
    zero = pages.pop(TT_ZERO_PAGE - (TT_BASE >> 8))
    assert not any(zero)

    image = bytearray(TRACKS * 16 * SECTOR)
    contents = bytes(terp) + b"".join(pages)
    assert len(contents) == STORY_TRACK * 16 * SECTOR
    contents += story
    contents += bytes(-len(contents) % SECTOR)
    for n in range(len(contents) // SECTOR):
        image[position(n):position(n) + SECTOR] = contents[n * SECTOR:][:SECTOR]
    pathlib.Path(a.output).write_bytes(image)
    print(f"{a.output}: {len(story)} byte story, {STORY_MAX - len(story)} bytes free")


if __name__ == "__main__":
    main()
