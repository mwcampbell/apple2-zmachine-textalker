# Talking Infocom interpreter for the Apple II

Builds bootable Apple II floppies that load Textalker 3.1.3 and speak a
version 3 Z-machine game through an Echo II card. The interpreter is Infocom's
own (ZIP "Apple II Version M"), taken from a *Lurking Horror* disk image.
Textalker is taken from a DOS 3.3 disk image.

## Files not included

These are copyrighted, so they aren't in this repository, and need to be
supplied separately:

| File | What it is |
| --- | --- |
| `source-disks/lurking_horror.dsk` | *The Lurking Horror* for the Apple II, with the Version M interpreter |
| `source-disks/textalker.dsk` | Any DOS 3.3 disk containing Textalker 3.1.3, as `TEXTALKER.OBJ` |
| `roms/apple2e/` | MAME's ROMs for the enhanced Apple IIe, only needed to run in MAME |

Both disks are 143,360-byte images in DOS order. `build.py` checks the
interpreter and Textalker themselves, not the whole disks. To use disk images
with other names or locations, see `--terp-disk` and `--textalker-disk`.

## Use

Needs Python 3 and cc65 (`apt install cc65`).

    ./build.py game.z3 -o game.dsk
    mame apple2ee -rompath roms -sl4 echoii -flop1 game.dsk

The Echo can be in any slot except the one with the disk controller. In MAME,
slot 4 is a good choice: otherwise MAME puts a Mockingboard there, which needs
an extra ROM, `sc01a.bin`. With no Echo, the game runs silently.

On boot, it asks "Fast speech? (Y/N)", and waits for one of those two keys.
Restarting the game doesn't ask again. Control-E C and Control-E E change the
speed at any later prompt.

`build.py -v` shows each patch.

Stories can be up to 126,976 bytes (124K) and must be version 3. To compile an
Inform 6 game with PunyInform: `inform -v3 -~S +path/to/PunyInform/lib game.inf`

## Keys

| Key | What it does |
| --- | --- |
| Any key except space | Stops the speech until the next prompt. The key is kept as input. |
| Control-X | Stops the speech, and is not kept as input |
| Control-S | Pauses; any key continues (Textalker then skips the rest of that sentence) |
| Control-L | Textalker's review mode, at any prompt or during speech; Escape leaves it. The status line is line A. |
| Control-E, then a letter | Textalker commands: C faster, E slower, M more punctuation, S some punctuation, and so on |

The status line isn't spoken by itself, because it is redrawn every turn.

## How it works

`src/talk.s` assembles to a list of patches, with comments on each one.
`build.py` checks the original interpreter and `TEXTALKER.OBJ` by hash, applies
the patches, and lays out the disk:

| Track | Contents |
| --- | --- |
| 0 | Boot sector and first part of the interpreter, `$0800`-`$17FF` |
| 1 to 3 | Decompressor, then the rest of the interpreter, `$1800`-`$28FF`, and Textalker, `$D000`-`$FFFF`, both compressed |
| 4 to 34 | Story (on Infocom's disks, it starts on track 3) |

Tracks 1 to 3 are loaded at `$6000`, where part of the story goes later, so the
decompressor doesn't use any memory once the game starts. Without compression,
the story would have to start on track 5. `lz.py` is the compressor, and
describes the format, which is a variation on Einar Saukas's
[ZX0](https://github.com/einar-saukas/ZX0).

Changes to the interpreter:

- The 80-column question is gone, replaced by the one about speech. First, that
  code now unpacks Textalker into the language card, which this interpreter
  never uses, and hooks it up. This does what `TEXTALKER.RAM` does, except that
  the bank switching routines are in the interpreter's memory instead of DOS's.
- Textalker pauses at every carriage return, so it isn't sent the ones that
  come from word wrap. It's told to speak at the end of each sentence instead.
- Keys typed while the story is loading are dropped. Otherwise, pressing Return
  after Y or N would silence the introduction.
- Backspace speaks the character that it deletes.
- Calling a routine with more arguments than it accepts is now safe: the extra
  ones are ignored, as the Z-machine standard says. Infocom's code overwrote the
  caller's variables instead, which stopped games made with ZILF's library with
  "Internal error 04".
- `[MORE]` and the end of the game read the keyboard through the monitor, so
  that review mode works there. Brackets are now parentheses, which Textalker
  doesn't read out.
- Keys typed while it's speaking or thinking go into a queue. Otherwise, fast
  typing loses letters, because the Apple II only remembers one key.

Changes to Textalker, besides those needed for the above:

- Review mode saved `$EB` and `$EC` but restored both to `$EC`, which the
  interpreter uses for disk reads.
- One review command stored a value in DOS at `$AA5B`, which is now in the
  middle of the story.
- It no longer looks for an Echo in the slot that it booted from. A disk
  controller can look like one, and then it waits forever.

Labels like `S1275` refer to Eric Smith's disassembly of the interpreter,
`zip-late.asm` in <https://github.com/brouhaha/a2zip>.

## Tests

`test/run_mame.py` runs a disk in MAME without a display, following a script of
keystrokes, and logs each thing that Textalker is given to say. It can also
record the sound. `test/make_stress.py` writes a game that fills the disk, and
`test/check_stress.py` checks a log of it; `test/stress.txt` is the script.
`test/check_unpack.py` runs the decompressor in a 6502 emulator, and needs py65
(`pip install py65`).
(In the logs, a lower case `f` is a mark that Textalker adds between syllables.)

## License

The code in this repository is dedicated to the public domain under
[CC0 1.0](LICENSE). That doesn't cover Infocom's interpreter, Textalker, or
games, which belong to their respective owners. Disks made with `build.py`
contain all three.
