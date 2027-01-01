"""Compress data for the decompressor in src/talk.s (see `unpack` there).

The format is a variation on Einar Saukas's ZX0.  The data is a series of
blocks, starting with literals.  Numbers are in Elias gamma code.

  literals        length, bytes
  0  repeat       length: copy from the same distance back as last time
  1  match        high part of distance, low byte, length - 1

After literals, one bit chooses between the last two.  After either of those, a
0 bit means literals, and a 1 bit means a match.  The high part of the distance
is (distance - 1) // 128 + 1, and the low byte is the remaining 7 bits followed
by the first bit of the length.  A high part of 255 marks the end.

No length or other number is more than 255, so that the decompressor can keep
each in a byte.  That also means that it can't store data with more than 255
bytes in a row that don't repeat anything; code and text are never like that.
"""

MAXLEN = 255
MAXDIST = 253 * 128
END = 255
UNREACHABLE = (float("inf"), None, 0, 0, None)


def gamma_bits(n):
    return 2 * n.bit_length() - 1


def parse(data):
    """Find the cheapest series of blocks: a list of (kind, length, distance)."""
    n = len(data)
    gamma = [0] + [gamma_bits(i) for i in range(1, MAXLEN + 1)]
    # A state is (cost in bits, kind, length, distance, previous state), after
    # `i` bytes.  any_end[i] is the best of all, and match_end[i] the best that
    # can be followed by literals.
    start = (0, None, 0, 0, None)
    any_end, match_end = [start], [start]
    last = {}           # distance: (position, state) of the last copy using it
    run = {}            # distance: length of the current match, `last` before it
    seen = [[] for _ in range(256)]
    lit_from = [0]      # positions where a run of literals might best start
    for i in range(n):
        end = i + 1
        best = None
        here = seen[data[i]]
        new_run = {}
        # cheapest way to end here with a match of up to each length
        cheapest, cheapest_len = [None, None], [0, 0]
        for p in reversed(here):
            dist = i - p
            if dist > MAXDIST:
                break
            length, earlier = run.get(dist) or (0, last.get(dist))
            length += 1
            new_run[dist] = length, earlier
            state = None
            if length <= MAXLEN and earlier:
                # literals since the last copy from this distance, then a repeat
                at, before = earlier
                lits = end - length - at
                if 0 < lits <= MAXLEN:
                    cost = before[0] + 1 + gamma[lits] + 8 * lits + 1 + gamma[length]
                    state = (cost, "repeat", length, dist, (None, "literals", lits, 0, before))
            if length > 1:
                top = min(length, MAXLEN)
                while len(cheapest) <= top:
                    size = len(cheapest)
                    cost = any_end[end - size][0] + gamma[size - 1]
                    if cheapest[-1] is None or cost <= cheapest[-1]:
                        cheapest.append(cost)
                        cheapest_len.append(size)
                    else:
                        cheapest.append(cheapest[-1])
                        cheapest_len.append(cheapest_len[-1])
                cost = cheapest[top] + 1 + gamma[(dist - 1) // 128 + 1] + 7
                if state is None or cost < state[0]:
                    size = cheapest_len[top]
                    state = (cost, "match", size, dist, any_end[end - size])
            if state:
                last[dist] = (end, state)
                if best is None or state[0] < best[0]:
                    best = state
        run = new_run
        here.append(i)

        lits = None
        for at in lit_from:
            size = end - at
            if size <= MAXLEN:
                before = match_end[at]
                cost = before[0] + 1 + gamma[size] + 8 * size
                if lits is None or cost < lits[0]:
                    lits = (cost, "literals", size, 0, before)
        match_end.append(best)
        any_end.append(min(best or UNREACHABLE, lits or UNREACHABLE, key=lambda s: s[0]))
        if best:
            # Starting later never costs more than starting earlier, if it's
            # cheaper even without counting the saving in gamma code
            lit_from = [at for at in lit_from
                        if end - at < MAXLEN and match_end[at][0] + 8 * (end - at) < best[0]]
            lit_from.append(end)
    blocks = []
    state = any_end[n]
    if state[0] == UNREACHABLE[0]:
        raise ValueError("more than 255 bytes in a row that don't repeat anything")
    while state[4] is not None:
        blocks.append(state[1:4])
        state = state[4]
    return blocks[::-1]


class Writer:
    def __init__(self):
        self.out, self.at, self.free = bytearray(), 0, 0

    def bit(self, b):
        if not self.free:
            self.at, self.free = len(self.out), 8
            self.out.append(0)
        self.free -= 1
        self.out[self.at] |= b << self.free

    def gamma(self, n, first_bit_done=False):
        """0 and then the next bit of the number, for each bit; then 1."""
        for k in range(n.bit_length() - 2, -1, -1):
            if not first_bit_done:
                self.bit(0)
            first_bit_done = False
            self.bit(n >> k & 1)
        if not first_bit_done:
            self.bit(1)


def compress(data):
    w, pos, previous = Writer(), 0, None
    for kind, length, dist in parse(data):
        if kind == "literals":
            if previous:
                w.bit(0)
            w.gamma(length)
            w.out += data[pos:pos + length]
        elif kind == "repeat":
            w.bit(0)
            w.gamma(length)
        else:
            w.bit(1)
            w.gamma((dist - 1) // 128 + 1)
            w.out.append((dist - 1) % 128 << 1 | (length == 2))
            w.gamma(length - 1, first_bit_done=True)
        previous = kind
        pos += length
    assert pos == len(data)
    w.bit(1)
    w.gamma(END)
    return bytes(w.out)
