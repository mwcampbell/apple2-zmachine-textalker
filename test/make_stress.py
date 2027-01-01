#!/usr/bin/env python3
"""Write talktest.inf: a game nearly as large as a disk can hold, for checking
disk reads, paging and long text.  usage: make_stress.py OUT.inf [STRINGS]"""
import sys
n = int(sys.argv[2]) if len(sys.argv) > 2 else 1240
W = ("brass lantern grue passage twisty hollow marble staircase copper thimble "
     "velvet raven orchard quartz ladder whisper").split()
def calls():
    """Call routines that have 0 to 5 local variables, with 0 to 3 arguments."""
    r = "".join(f"[ Loc{n} {' '.join('abcde'[:n])}; return {'+'.join(['1000'] + [f'{v}*{m}' for v, m in zip('abcde', (1, 10, 100, 1, 1))][:n])}; ];\n" for n in range(6))
    r += "[ CallsSub p q r bad f x; p = 1111; q = 2222; r = 3333;\n"
    for n in range(6):
        for args in range(4):
            want = 1000 + sum((7, 80, 900)[:min(n, args)])
            r += f"  f = Loc{n}; x = f({', '.join('789'[:args])}); if (x ~= {want} || p ~= 1111 || q ~= 2222 || r ~= 3333) bad = 1;\n"
    return r + '  if (bad) "Calls are WRONG."; "Calls are right."; ];\n'
def line(i):
    return f"Entry {i}: the {W[i % 16]} {W[i * 7 // 16 % 16]} beside the {W[i * 5 % 13]} {W[(i * 11 + 3) % 16]} weighs {i * 37 % 1000} grams, more or less, says the {W[(i * 3 + 1) % 16]}."
if __name__ == "__main__":
    out = open(sys.argv[1], "w")
    out.write('''Constant Story "Talk Test";
Constant Headline "^A test game for the talking interpreter.^";
Constant STATUSLINE_SCORE; Statusline score;
Constant INITIAL_LOCATION_VALUE = Hall;
Constant MAX_SCORE = 0;
Constant NUM_ENTRIES = %d;
Include "globals.h"; Include "puny.h";
Object Hall "Test Hall"
  with description "Mr. Smith (or ~Smitty~) paid $3.50 for this hall. ~Was it worth it?~ he asked. Yes! It was; at least, that's what Dr. Jones said: one long, winding, comma-filled, never-ending, breathless, run-on sentence can go on for quite some time without any full stop at all and still, somehow, need to be read aloud without being cut off in the middle of a word, which would be confusing to anybody listening.",
  has light;
[ Initialise; print "^Ready.^"; ];
[ EntriesSub i n; i = 7; for (n = 0: n < 60: n++) { print (string) entries-->i, "^"; i = (i + 389) %% NUM_ENTRIES; } ];
[ ChecksumSub; @verify ?ok; "Checksum is WRONG."; .ok; "Checksum is right."; ];
[ WideSub; print "Begin aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa end.^"; ];
%sVerb meta 'entries' * -> Entries;
Verb meta 'checksum' * -> Checksum;
Verb meta 'wide' * -> Wide;
Verb meta 'calls' * -> Calls;
Array entries -->
''' % (n, calls()))
    for i in range(n): out.write(f'  "{line(i)}"\n')
    out.write(";\n")
