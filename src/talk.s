; talk.s - make Infocom's Apple II ZIP interpreter (version M) talk, using
; Textalker 3.1.3 and an Echo II.
;
; This assembles to a list of patches, not to a program.  Each patch is
;       .word address, length       followed by `length` bytes
; and build.py applies them to pristine copies of the interpreter ($0800-$28FF)
; and of TEXTALKER.OBJ ($D000-$FFFF).  build.py checks both originals by hash
; first, so the addresses below can be trusted.  The last record isn't a patch,
; but the decompressor; see there for how the disk is loaded.
;
; Labels for the original interpreter code (S1275 and so on) follow Eric
; Smith's disassembly, zip-late.asm in https://github.com/brouhaha/a2zip

        .setcpu "6502"
        .feature string_escapes

; Replace everything from `start` up to (not including) `end`.  Space left
; over is filled with NOPs, or with zeros for free-space areas.
.macro  PATCH   start, end
        .word   start, end-start
        .org    start
        .define PATCH_END end
.endmacro
.macro  ENDPATCH fill
        .assert * <= PATCH_END, error, "patch does not fit"
        .ifblank fill
        .res    PATCH_END - *, $EA
        .else
        .res    PATCH_END - *, fill
        .endif
        .undefine PATCH_END
.endmacro

; --- Monitor ROM and hardware ---------------------------------------------
CH      = $24                   ; cursor column
BASL    = $28                   ; address of the cursor's line
CSWL    = $36                   ; character output vector
KSWL    = $38                   ; character input vector
KBD     = $C000                 ; bit 7 set: a key is waiting
KBDSTRB = $C010                 ; access to accept it
RDC3ROM = $C017                 ; bit 7 clear: 80-column firmware is present
ROMIN   = $C08A                 ; read ROM, language card protected
ROMINWR = $C089                 ; read ROM, write language card (read twice)
LCBANK1 = $C08B                 ; read and (read twice) write language card
ROMID   = $FBB3                 ; $EA = II Plus, $06 = IIe and later
VTAB    = $FC22
HOME    = $FC58
RDKEY   = $FD0C
KEYIN   = $FD1B
COUT    = $FDED
COUT1   = $FDF0
BELL    = $FF3A
IDROUT  = $FE1F                 ; returns carry clear on a IIGS

; --- Interpreter ----------------------------------------------------------
bootslt = $60                   ; 16 * slot that we booted from
argcnt  = $81                   ; number of operands of this instruction
args    = $82                   ; their values, 2 bytes each
nlocals = $91                   ; Z90+1: local variables in the called routine
zchar   = $E2                   ; last character given to putc
zbufhi  = $ED                   ; high byte of read_sector's destination
linebuf = $0200                 ; output line buffer, also the input buffer
getkey  = $11D8                 ; S11c5: get an ASCII character in A
putc    = $1253                 ; S1275: print ASCII char in A; keeps X and Y
msgout  = $12F8                 ; msg_out: print Y characters at A:X
locals  = $3100                 ; local variables of the current routine
getbyte = $2348                 ; S2336: get the next byte of Z-code
newline = $151C                 ; op_new_line
putline = $155C                 ; S156f: print the line buffer

; --- Startup ---------------------------------------------------------------
PACKAT  = $6000                 ; where tracks 1 to 3 are loaded.  The story goes
PACKLEN = 48                    ; here later.

; --- Textalker ------------------------------------------------------------
TTOUT   = $D006                 ; character output (after PHA, card switched in)
TTIN    = $D009                 ; character input (likewise)
TTFIND  = $FCD6                 ; find the speech hardware
TT80COL = $FD83                 ; nonzero: machine may be in 80-column mode
TTIIE   = $FD84                 ; nonzero: IIe or later
TTIIGS  = $FD85                 ; nonzero: IIGS
TTCOUNT = $FD9E                 ; number of characters waiting to be spoken
TTWORD  = $FD9C                 ; nonzero: in the middle of a word
TTWSTRT = $FDA6                 ; where that word starts
TTRATE  = $FFB1                 ; 0: expanded (slow), $FF: compressed (fast)
TTFRAME = $FFC9                 ; frames left in this phoneme

; Values for `route`, which says where output goes
BOTH    = $00
SCREEN  = $40                   ; don't speak it
SPEECH  = $80                   ; don't show it

FLUSH   = $80                   ; makes Textalker speak what it has; invisible

;===========================================================================
; Patches to the interpreter, in address order
;===========================================================================

; The rest of the boot sector, which stays in memory at $0800.
        PATCH   $0845, $0900

; --- Type-ahead -----------------------------------------------------------
;
; The Apple II remembers only the last key pressed.  As it comes, Textalker
; looks at the keyboard once per phoneme while it's speaking, so anyone typing
; at a normal speed, and having each character spoken, would lose some.  So
; keys that are typed during speech are put in a queue.
;
; As usual with Textalker, pressing a key stops the speech, except for the
; space bar.  Control-X stops it without being taken as input.  Once stopped,
; it stays silent until the next time that the program wants a key.
;
; Other control keys stay where they are for Textalker to find.

queue   = $0300                 ; unused since the boot
QMAX    = 32

; Look for a key.  Keeps X and Y.
poll:   bit     noqueue
        bmi     @none
        lda     KBD
        bpl     @none
        cmp     #$98            ; Control-X
        beq     @stop
        cmp     #$A0
        bcs     @add
        cmp     #$8D
        beq     @add
        cmp     #$88            ; left arrow
        bne     @none
@add:   stx     pollx
        ldx     queued
        cpx     #QMAX
        bcs     @full
        sta     queue,x
        inc     queued
        bit     KBDSTRB
        ldx     pollx
        cmp     #$A0
        beq     @none
@stop:  bit     KBDSTRB
        lda     #$80
        sta     hush
@none:  rts
@full:  ldx     pollx
        rts

; The rest of `ttin`, for when speech was stopped or keys are in the queue.
; The character to put back on the screen at the cursor is on the stack.
ttin2:  lda     #0
        sta     hush
        ldx     queued
        bne     @key
        jmp     TTIN            ; no key: it was Control-X
@key:   lda     ROMIN
        pla
        ldy     CH
        sta     (BASL),y
        lda     queue
        pha
        ldx     #0
@shift: lda     queue+1,x
        sta     queue,x
        inx
        cpx     queued
        bcc     @shift
        dec     queued
        beq     @last
        ldx     queued          ; stay quiet if there's more than spaces left
@look:  lda     queue-1,x
        cmp     #$A0
        bne     @more
        dex
        bne     @look
        beq     @last
@more:  lda     #$80
        sta     hush
@last:  pla
        rts

; --- Hooks for the patches below -------------------------------------------

msgsay: jsr     msgout
        jmp     flush

softnl: lda     #$80
        sta     soft
        jmp     newline

premore:
        jsr     flush
        bit     KBDSTRB         ; drop any key that was used to stop the speech
        lda     #0
        sta     queued
        sta     hush
        rts

statbeg:
        jsr     putline
        lda     #SCREEN
        sta     route
        rts

statend:
        lda     #BOTH
        sta     route
        jmp     VTAB

; --- Variables -------------------------------------------------------------
queued: .byte   0               ; number of keys in the queue
hush:   .byte   0               ; bit 7: no speech until the next input
noqueue:
        .byte   0               ; bit 7: leave the keyboard alone
pollx:  .byte   0
        ENDPATCH 0

; The story now starts on track 4 instead of 3, to make room for Textalker.
        PATCH   $0DB2, $0DB3
        .byte   4
        ENDPATCH

; Backspace during input: speak the character being deleted.
        PATCH   $12B1, $12BF
        jsr     erase
        jmp     $1295           ; continue after the call to putc
        ENDPATCH

; Textalker reads out square brackets, but not parentheses.
        PATCH   $0FCF, $0FD7
        .byte   "(RETURN)"
        ENDPATCH
        PATCH   $1576, $157C
        .byte   "(MORE)"
        ENDPATCH

; End of session, or internal error: rather than hanging, let the user review
; the screen.
        PATCH   $1485, $1488
        jmp     finished
        ENDPATCH

; Word wrap: mark this newline as one that shouldn't be heard.
        PATCH   $1502, $1505
        jsr     softnl
        ENDPATCH

; [MORE]: say everything up to this point first, then wait for a key through
; RDKEY so that Textalker's screen review works here.
        PATCH   $153A, $153D
        jsr     premore
        ENDPATCH
        PATCH   $1546, $154E
        jsr     RDKEY
        ENDPATCH

; Printing the line buffer.
        PATCH   $1567, $156A
        jsr     say
        ENDPATCH

; Status line: it is redrawn every turn, so don't speak it.
        PATCH   $157C, $157F
        jsr     statbeg
        ENDPATCH
        PATCH   $16FC, $16FF
        jsr     statend
        ENDPATCH

; Startup.  The 80-column question used to be here; the answer is now always
; no, and the space is used for loading Textalker and asking about the speech
; rate instead.  Restarting the game doesn't come through here.
;
; This used to read the rest of the interpreter, from track 1.  Now, tracks 1 to
; 3 have the decompressor, the rest of the interpreter, and Textalker.
        PATCH   $1758, $1760
        lda     #>PACKAT
        sta     zbufhi
        lda     #PACKLEN
        sta     $8E             ; sector count
        ENDPATCH

        PATCH   $1723, $173D
ask:    .byte   "Fast speech? (Y/N) >"
asklen  = * - ask
        ENDPATCH 0

        PATCH   $1773, $1775    ; not a IIe: was BNE to "no 80 columns"
        bne     hook
        ENDPATCH

        PATCH   $177D, $17BE
hook:   jsr     PACKAT          ; now there's something at $1800 and $D000
        jsr     starttt
        jsr     HOME
        ldx     #<ask
        lda     #>ask
        ldy     #asklen
        jsr     msgout
@key:   jsr     getkey
        and     #$DF            ; accept lower case
        cmp     #'N'
        beq     @done           ; Textalker starts out slow
        cmp     #'Y'
        beq     @fast
        jsr     BELL
        jmp     @key
@fast:  lda     LCBANK1         ; The same as Control-E C, but that would be
        lda     LCBANK1         ; ignored if more keys have been typed
        lda     #$FF
        sta     TTRATE
        lda     ROMIN
@done:
        ENDPATCH

; "The story is loading ...": say it now, not when the story starts.
        PATCH   $17EA, $17ED
        jsr     msgsay
        ENDPATCH

; The story has loaded.  Forget any keys typed since the last question, such as
; Return after Y or N: they would silence the whole introduction.
        PATCH   $18AA, $18AD
        jsr     begin
        ENDPATCH

; Main loop: look for a key before each instruction.  Otherwise, keys that are
; typed after the response has been spoken, but before the prompt, are lost.
        PATCH   $18C0, $18C3
        jsr     nextop
        ENDPATCH

;===========================================================================
; New code, in what was unused space at the end of the interpreter
;===========================================================================
; A call with more arguments than the routine has local variables is supposed to
; ignore the extra ones.  This interpreter stored them anyway, over variables
; that belong to the caller.  ZILF's library makes calls like that on every turn.
        PATCH   $20C1, $20EB
setargs: lda    nlocals
        asl
        sta     nlocals-1       ; Z90, which is free by now
        ldx     #0
@arg:   dec     argcnt          ; the first operand is the routine
        beq     @done
        cpx     nlocals-1
        bcs     @done
        lda     args+2,x
        sta     locals,x
        lda     args+3,x
        sta     locals+1,x
        inx
        inx
        bne     @arg            ; always
@done:
        ENDPATCH

        PATCH   $273A, $2900

; --- The bridge between the interpreter and Textalker ---------------------
; These replace the routines that TEXTALKER.RAM patches into DOS.  They have
; to be in main memory, because they switch the ROM in and out.

ttout:  pha                     ; CSWL points here
        jsr     poll
        bit     hush
        bmi     @quiet
        bit     route
        bvs     @show
        lda     LCBANK1
        jmp     TTOUT
@quiet: bit     route           ; was it only for speech?
        bmi     @drop
@show:  pla
        jmp     COUT1
@drop:  pla
        rts

ttscr:  lda     ROMIN           ; Textalker exits here to show a character
        pla
        bit     route
        bmi     @hide
        jmp     COUT1
@hide:  rts

ttdone: lda     ROMIN           ; Textalker exits here if it's not to be shown
        pla
        rts

ttin:   pha                     ; KSWL points here
        jsr     poll
        lda     LCBANK1
        lda     LCBANK1
        lda     queued
        ora     hush
        beq     @wait
        lda     #0              ; don't say what hasn't been said yet
        sta     TTCOUNT
        sta     TTWORD
        sta     TTWSTRT
        jmp     ttin2
@wait:  jmp     TTIN

ttkey:  lda     ROMIN           ; Textalker exits here to get a key
        pla
        jmp     KEYIN

ttreset:                        ; reset vector for the language card.  Only a
        lda     ROMIN           ; II Plus would use it; a IIe resets to ROM.
        jmp     ($FFFC)

ttint:  rti                     ; NMI and IRQ vectors for the language card

; --- Startup ----------------------------------------------------------------

; Textalker has been unpacked into the language card.  Hook it up, as
; TEXTALKER.RAM would.
starttt:
        lda     ROMINWR
        lda     ROMINWR
        jsr     setid
        lda     LCBANK1
        lda     LCBANK1
        jsr     TTFIND
        lda     ROMIN
        lda     #<ttout
        sta     CSWL
        lda     #>ttout
        sta     CSWL+1
        lda     #<ttin
        sta     KSWL
        lda     #>ttin
        sta     KSWL+1
        rts

; Set the flags that tell Textalker about this machine.  Called with ROM
; switched in for reading and the language card for writing.
setid:  lda     ROMID
        cmp     #$EA
        beq     @done
        sta     TTIIE           ; any nonzero value will do
        sec
        jsr     IDROUT
        bcs     @notgs
        lda     #1
        sta     TTIIGS
@notgs: lda     RDC3ROM
        bmi     @done
        lda     #1
        sta     TT80COL
@done:  rts

; --- Output ----------------------------------------------------------------

; Print one character of the line buffer.  Textalker speaks whenever it gets a
; carriage return, and pauses there, so it mustn't see the ones that come from
; word wrap.  Instead, it's told to speak at the end of each sentence.
; Keeps X and Y, like putc, which it stands in for.
say:    cmp     #$8D
        bne     @char
        bit     soft
        bpl     @hard
        lda     #SCREEN         ; wrapped line: newline on the screen...
        sta     route
        lda     #$8D
        jsr     putc
        lda     #SPEECH         ; ...but just a space in the speech
        sta     route
        lda     #' '
        jsr     @char
        lda     #BOTH
        sta     route
        sta     soft
        rts
@hard:  jsr     putc
        jmp     clrsay

@char:  cmp     #' '
        bne     @put
        lda     count           ; Textalker speaks a character by itself as a
        beq     @lead           ; letter, so don't start with a space: the
        lda     #' '            ; prompt "> " would be "greater than, space"
@put:   jsr     putc
        inc     count
        lda     zchar
        cmp     #' '
        beq     @space
        cmp     #'>'            ; Textalker speaks these two right away if
        beq     @prompt         ; they come first
        cmp     #']'
        beq     @prompt
@other: stx     savex
        ldx     #punctn-1
@find:  cmp     punct,x
        beq     @found
        dex
        bpl     @find
        bmi     @plain          ; always
@found: cpx     #closers
        bcc     @x              ; closing quote etc.: no change
        cpx     #enders
        bcs     @end            ; end of sentence
        lda     count           ; comma etc.: a good place to break up a
        cmp     #100            ; sentence, but only if it's a long one
        bcs     @end
@plain: lda     #0
        beq     @set            ; always
@end:   lda     #$FF
@set:   sta     ended
@x:     ldx     savex
        rts

@lead:  bit     route
        bmi     @rts            ; it was only for Textalker
        lda     #SCREEN
        sta     route
        lda     #' '
        jsr     putc
        lda     #BOTH
        sta     route
@rts:   rts

@prompt:
        lda     count
        cmp     #1
        beq     clrsay
        bne     @other          ; always (the character no longer matters)

@space: bit     ended
        bmi     flush
        lda     count           ; Textalker's buffer holds 240, including marks
        cmp     #160            ; that it adds to some words.  Don't let it
        bcs     flush           ; fill up in the middle of a word.
        rts

punct:  .byte   "\"')"
closers = * - punct
        .byte   ",;:-"
enders  = * - punct
        .byte   ".!?"
punctn  = * - punct

; Have Textalker speak what it has now.  Keeps X and Y.
flush:  lda     #FLUSH
        jsr     COUT
clrsay: lda     #0
        sta     count
        sta     ended
        rts

; --- Input -----------------------------------------------------------------

; Erase the character at linebuf+Y, which is the last one on the screen, and
; speak it.  (A single character is spoken when the next key is asked for.)
erase:  lda     #SCREEN
        sta     route
        lda     #$08
        jsr     putc
        lda     #' '
        jsr     putc
        lda     #$08
        jsr     putc
        lda     #SPEECH
        sta     route
        lda     linebuf,y
        jsr     putc
        lda     #BOTH
        sta     route
        rts

begin:  jsr     premore
        jmp     HOME

nextop: bit     KBD
        bpl     :+
        jsr     poll
:       jmp     getbyte

finished:
        jsr     RDKEY
        jmp     finished

; --- Variables -------------------------------------------------------------
route:  .byte   BOTH            ; where output goes
soft:   .byte   0               ; bit 7: the line buffer ends in a soft newline
ended:  .byte   0               ; bit 7: speak at the next space
count:  .byte   0               ; characters since Textalker last spoke
savex:  .byte   0
        ENDPATCH 0

;===========================================================================
; Patches to Textalker
;===========================================================================

; Helpers for the keyboard patches below.  They take the place of Textalker's
; PR#0 handler ($D003), which is never called here.
        PATCH   $D682, $D6E0
; Textalker calls this before each phoneme, in place of LDA KBD.  Returns with
; the key in A, or a positive number if there isn't one.
ttstop: jsr     poll
        bit     hush
        bpl     :+
        lda     #$98            ; any key that means stop
        rts
:       lda     KBD
        rts

; This is called for each frame of a phoneme (25 milliseconds), in place of
; $E893.  It cuts the phoneme short if the speech should stop.
ttfram: jsr     $E893
        bit     hush
        bpl     :+
        lda     #0
        sta     TTFRAME
:       rts

; Textalker's "get status of speech chip", where it spends most of its time
ttstat: jsr     poll
        lda     $FD87           ; what we replaced
        jmp     $FCB6

; This is called for each character while converting text to phonemes, which
; takes a while for a long sentence.
ttconv: pha
        jsr     poll
        pla
        jmp     $E256

; This comes after Textalker's input routine has spoken what was left, and
; before it waits for a key.  Some may have been queued in the meantime.
ttnext: lda     queued
        ora     hush
        beq     :+
        jmp     ttin2
:       jmp     $D08E

; Textalker's review mode reads the keyboard by itself.
review: lda     #$80
        sta     noqueue
        jsr     $D0CA
        lda     #0
        sta     noqueue
        rts

; Textalker calls this with $80 + 16 * slot, to try each slot in turn.  Don't
; try the disk controller: it can look like an Echo.
ttslot: pha
        eor     #$80
        cmp     bootslt
        beq     @skip
        pla
        sta     $FCB0           ; what we replaced
        rts
@skip:  pla
        pla
        pla
        rts
        ENDPATCH

; Before waiting for a key, see `ttnext`.  What was here discards Control-X,
; which `poll` has already done.  This also skips the code that says the
; character under the cursor after a backspace: here that would always be a
; blank, and `erase` has already said the right thing.
        PATCH   $D056, $D063
        jmp     ttnext
        ENDPATCH

; A review mode command stores the cursor column in a DOS variable ($AA5B).
; There's no DOS; that address is in the middle of the story.
        PATCH   $D389, $D38C
        ENDPATCH

; Keyboard handling; see `poll`.
        PATCH   $D0BF, $D0C2
        jsr     review
        ENDPATCH
        PATCH   $D5F4, $D5F7
        jsr     review
        ENDPATCH
        PATCH   $E211, $E214
        jsr     ttconv
        ENDPATCH
        PATCH   $E763, $E766
        jsr     ttstop
        ENDPATCH
        PATCH   $E793, $E795    ; always stop when told to
        ENDPATCH
        PATCH   $E7DA, $E7DD
        jsr     ttfram
        ENDPATCH
        PATCH   $FCB3, $FCB6
        jmp     ttstat
        ENDPATCH

        PATCH   $FD3A, $FD3D
        jsr     ttslot
        ENDPATCH

; The exits that used to go to the routines TEXTALKER.RAM put in DOS.
        PATCH   $D3B7, $D3BA
        jmp     ttkey
        ENDPATCH
        PATCH   $D66F, $D675
        jmp     ttdone
        jmp     ttscr
        ENDPATCH

; Textalker bug: it saves $EB and $EC but restores both into $EC.  Those are in
; use by the interpreter's disk code.
        PATCH   $D8AA, $D8AB
        .byte   $EB
        ENDPATCH

        PATCH   $FFFA, $10000
        .word   ttint, ttreset, ttint
        ENDPATCH

;===========================================================================
; Decompressor.  build.py puts this at the start of track 1, followed by the
; compressed data: first $1800-$28FF, and then $D000-$FFFF.
;===========================================================================
; The format is described in lz.py.  The variables are in part of the zero page
; that the interpreter clears later.
src     = $80                   ; next byte of compressed data
dst     = $82                   ; where the next byte goes
from    = $84                   ; where a match is being copied from
dist    = $86                   ; distance back, minus 1
bits    = $88                   ; bits not used yet, then a 1, then zeros

        .word   PACKAT, packed - PACKAT
        .org    PACKAT
        lda     LCBANK1         ; read and write the language card
        lda     LCBANK1
        lda     #<packed
        sta     src
        lda     #>packed
        sta     src+1
        ldx     #$18
        jsr     unpack
        ldx     #$D0
        jsr     unpack
        lda     ROMIN
        rts

; Get a bit in the carry; keeps A and X.  This is most of the work, so it isn't
; a subroutine.
.macro  getbit
        asl     bits
        bne     *+5
        jsr     refill
.endmacro

; Unpack to page X.  Y is 0 except while copying.
unpack: stx     dst+1
        ldy     #0
        sty     dst
        lda     #$80
        sta     bits

@lits:  jsr     gamma
@lit:   lda     (src),y
        sta     (dst),y
        iny
        dex
        bne     @lit
        tya
        clc
        adc     src
        sta     src
        bcc     :+
        inc     src+1
:       jsr     advance
        getbit
        bcs     @match
        jsr     gamma           ; repeat

@copy:  lda     dst             ; from = dst - dist - 1
        clc
        sbc     dist
        sta     from
        lda     dst+1
        sbc     dist+1
        sta     from+1
@byte:  lda     (from),y
        sta     (dst),y
        iny
        dex
        bne     @byte
        jsr     advance
        getbit
        bcc     @lits

@match: jsr     gamma           ; high part of the distance, plus 1
        inx
        beq     done            ; it was 255
        dex
        dex
        txa
        lsr
        sta     dist+1
        tya                     ; 0
        ror
        sta     dist
        jsr     nextbyt
        lsr                     ; the carry is the first bit of the length
        php
        ora     dist
        sta     dist
        plp
        jsr     gamma2
        inx
        bne     @copy           ; always

; dst += Y, Y = 0
advance:
        tya
        clc
        adc     dst
        sta     dst
        bcc     :+
        inc     dst+1
:       ldy     #0
        rts

; Get a number in X.  gamma2 is for when the first bit is already in the carry.
gamma:  getbit
gamma2: lda     #1
@next:  bcs     @end
        getbit
        rol
        getbit
        jmp     @next
@end:   tax
done:   rts

; `bits` is empty: get 8 more, and put the first in the carry.  Keeps A and X.
refill: pha
        jsr     nextbyt
        rol                     ; the 1 that marked the end comes back in
        sta     bits
        pla
        rts

; Get a byte in A; keeps X and the carry
nextbyt:
        lda     (src),y
        inc     src
        bne     :+
        inc     src+1
:       rts
packed:
