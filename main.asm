; ============================================================
;  TINY COMPUTER  v1.0 (with 256-byte interrupt-driven UART RX buffer)
;  A complete programming system for the ATmega328P (Arduino UNO),
;  written in pure AVR assembly: no C, no libraries, no PC compiler.
; ============================================================
.device ATmega328P

; ---- hardware registers (data-space addresses unless the name ends in _IO) ----
.equ UCSR0A = 0xC0
.equ UCSR0B = 0xC1
.equ UCSR0C = 0xC2
.equ UBRR0L = 0xC4
.equ UBRR0H = 0xC5
.equ UDR0   = 0xC6
.equ SPL_IO  = 0x3D
.equ SPH_IO  = 0x3E
.equ SREG_IO = 0x3F
.equ TCCR1A = 0x80
.equ TCCR1B = 0x81
.equ OCR1AH = 0x89
.equ OCR1AL = 0x88
.equ TIFR1_IO = 0x16
.equ ADMUX  = 0x7C
.equ ADCSRA = 0x7A
.equ ADCL   = 0x78
.equ ADCH   = 0x79
.equ PINB_IO  = 0x03
.equ DDRB_IO  = 0x04
.equ PORTB_IO = 0x05
.equ PIND_IO  = 0x09
.equ DDRD_IO  = 0x0A
.equ PORTD_IO = 0x0B
.equ EECR_IO  = 0x1F
.equ EEDR_IO  = 0x20
.equ EEARL_IO = 0x21
.equ EEARH_IO = 0x22

; ---- settings ----
.equ BUFSIZE  = 64          ; typed line buffer
.equ WORDMAX  = 7           ; longest word kept by the word splitter
.equ NVARS    = 26          ; variables a..z (16-bit signed)
.equ PROG     = 0x0200      ; program memory in SRAM
.equ PROGSIZE = 512
.equ NCMD     = 14          ; number of commands
.equ MAGIC    = 0xA5        ; marks a valid program in EEPROM
.equ W = 30                 ; Snake board width
.equ H = 15                 ; Snake board height
.equ TICK = 31249           ; Snake step: 125 ms (16 MHz / 64 = 250 kHz)
.equ WINSCORE = 200

.cseg
.org 0x0000
        rjmp    reset
.org 0x0024                             ; ATmega328P USART_RX interrupt vector
        rjmp    usart_rx_isr

.org 0x0034
; ---- UART RX Complete ISR: buffers up to 255 bytes in page-aligned rxbuf ----
usart_rx_isr:
        push    r16
        in      r16, SREG_IO
        push    r16
        push    r17
        push    r30
        push    r31
        lds     r16, UDR0
        lds     r30, rx_head
        mov     r17, r30
        inc     r17
        lds     r31, rx_tail
        cp      r17, r31
        breq    rx_isr_done             ; buffer full: drop byte
        ldi     r31, high(rxbuf)
        st      Z, r16
        sts     rx_head, r17
rx_isr_done:
        pop     r31
        pop     r30
        pop     r17
        pop     r16
        out     SREG_IO, r16
        pop     r16
        reti

; ------------------------------------------------------------
reset:
        ldi     r16, high(0x08FF)
        out     SPH_IO, r16
        ldi     r16, low(0x08FF)
        out     SPL_IO, r16

        clr     r16
        sts     rx_head, r16
        sts     rx_tail, r16

        clr     r16                     ; UART 115200 baud, 8N1 + RX interrupt
        sts     UBRR0H, r16
        ldi     r16, 16
        sts     UBRR0L, r16
        ldi     r16, (1<<1)             ; U2X0
        sts     UCSR0A, r16
        ldi     r16, (1<<7)|(1<<4)|(1<<3) ; RXCIE0 | RXEN0 | TXEN0
        sts     UCSR0B, r16
        ldi     r16, (1<<2)|(1<<1)
        sts     UCSR0C, r16

        clr     r16                     ; Timer1: one flag every 125 ms (used by Snake)
        sts     TCCR1A, r16
        ldi     r16, high(TICK)
        sts     OCR1AH, r16
        ldi     r16, low(TICK)
        sts     OCR1AL, r16
        ldi     r16, (1<<3)|(1<<1)|(1<<0)
        sts     TCCR1B, r16

        clr     r15
        ldi     r16, 0xA7               ; random generator seed (never zero)
        sts     sdl, r16
        ldi     r16, 0x1D
        sts     sdh, r16

        ldi     r26, low(vars)          ; SRAM is random after power-up: clear variables
        ldi     r27, high(vars)
        ldi     r16, NVARS*2
        clr     r17
rs_clr:
        st      X+, r17
        dec     r16
        brne    rs_clr

        ldi     r16, low(PROG)          ; empty program
        sts     p_end, r16
        ldi     r16, high(PROG)
        sts     p_end+1, r16
        clr     r16
        sts     running, r16
        sts     stopflag, r16
        sts     jumpflag, r16
        sts     errflag, r16

        sei                             ; enable UART RX interrupt

        ldi     r30, low(banner*2)
        ldi     r31, high(banner*2)
        rcall   print
        rcall   ee_load                 ; a saved program is loaded at power-up
        brcs    shell
        ldi     r30, low(loaded_msg*2)
        ldi     r31, high(loaded_msg*2)
        rcall   print
        rcall   print_num
        rcall   print_bytes

; ------------------------------------------------------------
; the shell: read a line, store it (if it starts with a number) or run it
shell:
        clr     r16
        sts     running, r16
        sts     stopflag, r16
        ldi     r30, low(prompt*2)
        ldi     r31, high(prompt*2)
        rcall   print
        rcall   readline
        ldi     r26, low(buf)
        ldi     r27, high(buf)
        rcall   skip_spaces
        ld      r16, X
        tst     r16
        breq    shell                   ; empty line
        mov     r18, r16
        subi    r18, '0'
        cpi     r18, 10
        brsh    sh_exec                 ; not a digit: a command
        rcall   parse_here              ; program line:  N) text
        ld      r16, X+
        cpi     r16, ')'
        brne    sh_bad
        tst     r25
        brne    sh_bad
        tst     r24
        breq    sh_bad
        mov     r22, r24
        rcall   skip_spaces
        rcall   store_line
        rjmp    shell
sh_bad:
        rcall   error
        rjmp    shell
sh_exec:
        rcall   exec_line
        rjmp    shell

; ------------------------------------------------------------
; exec_line: run one statement; X = its text
exec_line:
        clr     r16
        sts     errflag, r16
        rcall   skip_spaces
        ld      r16, X
        tst     r16
        breq    ex_ret
        cpi     r16, '#'                ; comment
        breq    ex_ret
        rcall   read_word
        tst     r16
        breq    ex_ret
        ldi     r30, low(cmd_table*2)
        ldi     r31, high(cmd_table*2)
        rcall   find_word
        tst     r16
        breq    ex_err
        dec     r16
        cpi     r16, NCMD
        brsh    ex_err
        rcall   dispatch
        lds     r16, errflag
        tst     r16
        breq    ex_ret
ex_err:
        rjmp    error
ex_ret:
        ret

dispatch:                               ; r16 = command number - 1
        ldi     r30, low(jtab)
        ldi     r31, high(jtab)
        add     r30, r16
        clr     r17
        adc     r31, r17
        ijmp                            ; the handler's ret returns to exec_line
jtab:
        rjmp    do_set
        rjmp    do_print
        rjmp    do_pin
        rjmp    do_wait
        rjmp    do_goto
        rjmp    do_if
        rjmp    do_run
        rjmp    do_list
        rjmp    do_new
        rjmp    do_save
        rjmp    do_load
        rjmp    do_snake
        rjmp    do_end
        rjmp    do_help

; seterr: remember that this statement failed (the message is printed by exec_line)
seterr:
        ldi     r16, 1
        sts     errflag, r16
        ret

; error: print "?" (and the line number while a program runs)
error:
        ldi     r30, low(err_msg*2)
        ldi     r31, high(err_msg*2)
        rcall   print
        lds     r16, running
        tst     r16
        breq    er_nl
        ldi     r30, low(in_msg*2)
        ldi     r31, high(in_msg*2)
        rcall   print
        lds     r30, p_cur
        lds     r31, p_cur+1
        ld      r24, Z
        clr     r25
        rcall   print_num
        ldi     r16, 1
        sts     stopflag, r16
er_nl:
        rjmp    newline

; ------------------------------------------------------------
; commands
; set <letter> <expression>
do_set:
        rcall   skip_spaces
        ld      r16, X+
        subi    r16, 'a'
        cpi     r16, NVARS
        brsh    set_bad
        mov     r3, r16
        ld      r16, X                  ; the name must be ONE letter
        subi    r16, 'a'
        cpi     r16, NVARS
        brlo    set_bad
        rcall   skip_spaces
        rcall   eval
        lds     r16, errflag
        tst     r16
        brne    set_ret
        mov     r16, r3
        rjmp    set_var
set_bad:
        rjmp    seterr
set_ret:
        ret

; print "text"  |  print "text";  |  print <expression>
do_print:
        rcall   skip_spaces
        ld      r16, X
        cpi     r16, '"'
        brne    pr_expr
        adiw    r26, 1
pr_str:
        ld      r16, X+
        tst     r16
        breq    pr_nl
        cpi     r16, '"'
        breq    pr_close
        rcall   tx
        rjmp    pr_str
pr_close:
        ld      r16, X
        cpi     r16, ';'                ; a semicolon keeps the cursor on the line
        breq    pr_ret
pr_nl:
        rjmp    newline
pr_expr:
        rcall   eval
        lds     r16, errflag
        tst     r16
        brne    pr_ret
        rcall   print_num
        rjmp    newline
pr_ret:
        ret

; pin <n> out|high|low        (n = 2..13, the numbers printed on the board)
do_pin:
        rcall   skip_spaces
        rcall   eval
        lds     r16, errflag
        tst     r16
        brne    pn_ret
        tst     r25                     ; reject high-byte overflow (>255 or <0)
        brne    pn_bad
        mov     r3, r24
        rcall   skip_spaces
        rcall   read_word
        tst     r16
        breq    pn_bad
        ldi     r30, low(pin_table*2)
        ldi     r31, high(pin_table*2)
        rcall   find_word
        tst     r16
        breq    pn_bad
        mov     r2, r16
        mov     r24, r3
        clr     r25
        rcall   pin_mask                ; r17 = mask, r18 = 0 port D / 1 port B
        brcs    pn_bad
        mov     r16, r2
        cpi     r16, 1
        breq    pn_out
        cpi     r16, 2
        breq    pn_high
        ; low
        com     r17
        tst     r18
        brne    pn_low_b
        in      r16, PORTD_IO
        and     r16, r17
        out     PORTD_IO, r16
        ret
pn_low_b:
        in      r16, PORTB_IO
        and     r16, r17
        out     PORTB_IO, r16
        ret
pn_out:
        tst     r18
        brne    pn_out_b
        in      r16, DDRD_IO
        or      r16, r17
        out     DDRD_IO, r16
        ret
pn_out_b:
        in      r16, DDRB_IO
        or      r16, r17
        out     DDRB_IO, r16
        ret
pn_high:
        tst     r18
        brne    pn_high_b
        in      r16, PORTD_IO
        or      r16, r17
        out     PORTD_IO, r16
        ret
pn_high_b:
        in      r16, PORTB_IO
        or      r16, r17
        out     PORTB_IO, r16
        ret
pn_bad:
        rjmp    seterr
pn_ret:
        ret

; pin_mask: r25:r24 = pin number -> r17 = bit mask, r18 = port (0 = D, 1 = B); carry = invalid
pin_mask:
        tst     r25
        brne    pm_bad
        cpi     r24, 14
        brsh    pm_bad
        cpi     r24, 2                  ; pins 0 and 1 are the serial line
        brlo    pm_bad
        clr     r18
        mov     r19, r24
        cpi     r24, 8
        brlo    pm_shift
        inc     r18
        subi    r19, 8
pm_shift:
        ldi     r17, 1
pm_loop:
        tst     r19
        breq    pm_ok
        lsl     r17
        dec     r19
        rjmp    pm_loop
pm_ok:
        clc
        ret
pm_bad:
        sec
        ret

; wait <milliseconds>
do_wait:
        rcall   skip_spaces
        rcall   eval
        lds     r16, errflag
        tst     r16
        brne    wt_ret
        sbrc    r25, 7                  ; ignore negative durations
        ret
wt_loop:
        mov     r16, r24
        or      r16, r25
        breq    wt_ret
        lds     r16, stopflag
        tst     r16
        brne    wt_ret
        rcall   ctrl_c_check
        ldi     r22, low(3990)          ; about 1 ms of counting
        ldi     r23, high(3990)
wt_1ms:
        subi    r22, 1
        sbci    r23, 0
        brne    wt_1ms
        sbiw    r24, 1
        rjmp    wt_loop
wt_ret:
        ret

; ctrl_c_check: a Ctrl-C (byte 3) from the terminal sets the break flag
ctrl_c_check:
        rcall   rx_try
        brcs    cc_ret
        cpi     r16, 3
        brne    cc_ret
        ldi     r16, 3
        sts     stopflag, r16
cc_ret:
        ret

; goto <line>
do_goto:
        rcall   skip_spaces
        rcall   eval
        lds     r16, errflag
        tst     r16
        brne    gt_ret
        tst     r25
        brne    gt_bad
        tst     r24
        breq    gt_bad
        rjmp    goto_line
gt_bad:
        rjmp    seterr
gt_ret:
        ret

; goto_line: r24 = line number. In a program: jump. At the prompt: run from there.
goto_line:
        lds     r16, running
        tst     r16
        breq    gl_start
        sts     jline, r24
        ldi     r16, 1
        sts     jumpflag, r16
        ret
gl_start:
        rjmp    run_from

; if <expr> <cmp> <expr> goto <line>      cmp:  =  <  >  <=  >=  <>
do_if:
        rcall   skip_spaces
        rcall   eval
        lds     r16, errflag
        tst     r16
        breq    if_ok1
        ret
if_ok1:
        push    r24
        push    r25
        rcall   skip_spaces
        ld      r16, X+
        clr     r2                      ; r2 = comparison code
        cpi     r16, '='
        breq    if_cmp_ok               ; 0  =
        ldi     r17, 1
        cpi     r16, '<'
        brne    if_gt
        ld      r16, X                  ; < <= <>
        cpi     r16, '='
        brne    if_lt2
        adiw    r26, 1
        ldi     r17, 3
        rjmp    if_set
if_lt2:
        cpi     r16, '>'
        brne    if_set
        adiw    r26, 1
        ldi     r17, 5
        rjmp    if_set
if_gt:
        cpi     r16, '>'
        brne    if_bad_pop
        ldi     r17, 2
        ld      r16, X
        cpi     r16, '='
        brne    if_set
        adiw    r26, 1
        ldi     r17, 4
if_set:
        mov     r2, r17
if_cmp_ok:
        rcall   skip_spaces
        rcall   eval                    ; right side -> r25:r24
        pop     r23                     ; left side -> r23:r22
        pop     r22
        lds     r16, errflag
        tst     r16
        brne    if_ret
        mov     r16, r2                 ; dispatch BEFORE cp/cpc so flags stay intact
        cpi     r16, 0
        breq    if_eq
        cpi     r16, 1
        breq    if_lt
        cpi     r16, 2
        breq    if_gtc
        cpi     r16, 3
        breq    if_le
        cpi     r16, 4
        breq    if_ge
        ; 5: <>
        cp      r22, r24
        cpc     r23, r25
        brne    if_true
        ret
if_eq:
        cp      r22, r24
        cpc     r23, r25
        breq    if_true
        ret
if_lt:
        cp      r22, r24
        cpc     r23, r25
        brlt    if_true
        ret
if_ge:
        cp      r22, r24
        cpc     r23, r25
        brge    if_true
        ret
if_gtc:                                 ; left > right  <=>  right < left
        cp      r24, r22
        cpc     r25, r23
        brlt    if_true
        ret
if_le:                                  ; left <= right <=> right >= left
        cp      r24, r22
        cpc     r25, r23
        brge    if_true
        ret
if_true:
        rcall   skip_spaces
        rcall   read_word
        tst     r16
        breq    if_bad
        ldi     r30, low(cmd_table*2)
        ldi     r31, high(cmd_table*2)
        rcall   find_word
        cpi     r16, 5                  ; the word must be "goto"
        brne    if_bad
        rjmp    do_goto
if_bad_pop:
        pop     r16
        pop     r16
if_bad:
        rjmp    seterr
if_ret:
        ret

; run
do_run:
        lds     r16, running
        tst     r16
        brne    run_bad
        clr     r24
        rjmp    run_from
run_bad:
        rjmp    seterr

; run_from: r24 = first line (0 = the first line of the program)
run_from:
        ldi     r16, 1
        sts     running, r16
        clr     r16
        sts     stopflag, r16
        sts     jumpflag, r16
        tst     r24
        brne    rf_find
        ldi     r30, low(PROG)
        ldi     r31, high(PROG)
        rjmp    rf_set
rf_find:
        mov     r16, r24
        rcall   find_line
        brcc    rf_set
        rjmp    rf_noline
rf_set:
        sts     p_cur, r30
        sts     p_cur+1, r31
rf_loop:
        lds     r26, p_cur
        lds     r27, p_cur+1
        lds     r24, p_end
        lds     r25, p_end+1
        cp      r26, r24
        cpc     r27, r25
        brlo    rf_exec
        rjmp    rf_done                 ; ran past the last line
rf_exec:
        adiw    r26, 1                  ; skip the line number: X = the text
        movw    r30, r26
rf_scan:
        ld      r16, Z+
        tst     r16
        brne    rf_scan
        sts     p_next, r30             ; Z is now the start of the next line
        sts     p_next+1, r31
        rcall   exec_line
        lds     r16, stopflag
        tst     r16
        brne    rf_stop
        rcall   ctrl_c_check
        lds     r16, stopflag
        tst     r16
        brne    rf_stop
        lds     r16, jumpflag
        tst     r16
        breq    rf_next
        clr     r16
        sts     jumpflag, r16
        lds     r16, jline
        rcall   find_line
        brcs    rf_noline
        sts     p_cur, r30
        sts     p_cur+1, r31
        rjmp    rf_loop
rf_next:
        lds     r16, p_next
        sts     p_cur, r16
        lds     r16, p_next+1
        sts     p_cur+1, r16
        rjmp    rf_loop
rf_noline:
        ldi     r30, low(noline_msg*2)
        ldi     r31, high(noline_msg*2)
        rcall   print
        rjmp    rf_done
rf_stop:
        cpi     r16, 3
        brne    rf_done
        ldi     r30, low(break_msg*2)
        ldi     r31, high(break_msg*2)
        rcall   print
rf_done:
        clr     r16
        sts     running, r16
        ret

; end
do_end:
        lds     r16, running
        tst     r16
        breq    end_ret
        ldi     r16, 2
        sts     stopflag, r16
end_ret:
        ret

; new
do_new:
        ldi     r16, low(PROG)
        sts     p_end, r16
        ldi     r16, high(PROG)
        sts     p_end+1, r16
        ret

; list
do_list:
        ldi     r26, low(PROG)
        ldi     r27, high(PROG)
ls_loop:
        lds     r24, p_end
        lds     r25, p_end+1
        cp      r26, r24
        cpc     r27, r25
        brsh    ls_done
        ld      r24, X+
        clr     r25
        rcall   print_num
        ldi     r16, ')'
        rcall   tx
        ldi     r16, ' '
        rcall   tx
ls_text:
        ld      r16, X+
        tst     r16
        breq    ls_eol
        rcall   tx
        rjmp    ls_text
ls_eol:
        rcall   newline
        rjmp    ls_loop
ls_done:
        ret

; save / load: the program lives in EEPROM as  [MAGIC][length low][length high][bytes...]
do_save:
        lds     r24, p_end
        lds     r25, p_end+1
        subi    r24, low(PROG)
        sbci    r25, high(PROG)         ; r25:r24 = program length
        clr     r30
        clr     r31
        ldi     r16, MAGIC
        rcall   ee_write
        mov     r16, r24
        rcall   ee_write
        mov     r16, r25
        rcall   ee_write
        ldi     r26, low(PROG)
        ldi     r27, high(PROG)
sv_loop:
        mov     r16, r24
        or      r16, r25
        breq    sv_done
        ld      r16, X+
        rcall   ee_write
        sbiw    r24, 1
        rjmp    sv_loop
sv_done:
        ldi     r30, low(saved_msg*2)
        ldi     r31, high(saved_msg*2)
        rjmp    print

do_load:
        rcall   ee_load
        brcs    load_bad
        ldi     r30, low(loaded_msg*2)
        ldi     r31, high(loaded_msg*2)
        rcall   print
        rcall   print_num
        rjmp    print_bytes
load_bad:
        rjmp    seterr

print_bytes:
        ldi     r30, low(bytes_msg*2)
        ldi     r31, high(bytes_msg*2)
        rjmp    print

do_help:
        ldi     r30, low(help_msg*2)
        ldi     r31, high(help_msg*2)
        rjmp    print

; ------------------------------------------------------------
; EEPROM
ee_write:                               ; Z = address, r16 = byte; Z advances
        sbic    EECR_IO, 1
        rjmp    ee_write
        out     EEARH_IO, r31
        out     EEARL_IO, r30
        out     EEDR_IO, r16
        cli                             ; keep 4-cycle EEMPE->EEPE window atomic
        sbi     EECR_IO, 2              ; master write enable ...
        sbi     EECR_IO, 1              ; ... then write, within 4 cycles
        sei
        adiw    r30, 1
        ret

ee_read:                                ; Z = address -> r16; Z advances
        sbic    EECR_IO, 1
        rjmp    ee_read
        out     EEARH_IO, r31
        out     EEARL_IO, r30
        sbi     EECR_IO, 0
        in      r16, EEDR_IO
        adiw    r30, 1
        ret

; ee_load: copy the saved program into SRAM. carry set = nothing valid saved.
; on success r25:r24 = length
ee_load:
        clr     r30
        clr     r31
        rcall   ee_read
        cpi     r16, MAGIC
        brne    el_bad
        rcall   ee_read
        mov     r24, r16
        rcall   ee_read
        mov     r25, r16
        cpi     r25, 3                  ; length must be 0..512
        brsh    el_bad
        cpi     r25, 2
        brne    el_len_ok
        tst     r24
        brne    el_bad
el_len_ok:
        movw    r20, r24
        ldi     r26, low(PROG)
        ldi     r27, high(PROG)
el_loop:
        mov     r16, r20
        or      r16, r21
        breq    el_done
        rcall   ee_read
        st      X+, r16
        subi    r20, 1
        sbci    r21, 0
        rjmp    el_loop
el_done:
        sts     p_end, r26
        sts     p_end+1, r27
        clc
        ret
el_bad:
        sec
        ret

; ------------------------------------------------------------
; program storage.  A line is  [number][text...][0];  lines are kept sorted.
; find_line: r16 = number -> Z = start of that line, carry set if there is none
find_line:
        ldi     r30, low(PROG)
        ldi     r31, high(PROG)
fl_loop:
        lds     r24, p_end
        lds     r25, p_end+1
        cp      r30, r24
        cpc     r31, r25
        brsh    fl_none
        ld      r17, Z
        cp      r17, r16
        breq    fl_found
        brsh    fl_none                 ; passed it: sorted, so it is not there
        adiw    r30, 1
fl_skip:
        ld      r17, Z+
        tst     r17
        brne    fl_skip
        rjmp    fl_loop
fl_found:
        clc
        ret
fl_none:
        sec
        ret

; find_insert: r16 = number -> Z = where a line with that number belongs
find_insert:
        ldi     r30, low(PROG)
        ldi     r31, high(PROG)
fi_loop:
        lds     r24, p_end
        lds     r25, p_end+1
        cp      r30, r24
        cpc     r31, r25
        brsh    fi_end
        ld      r17, Z
        cp      r16, r17
        brlo    fi_end
        adiw    r30, 1
fi_skip:
        ld      r17, Z+
        tst     r17
        brne    fi_skip
        rjmp    fi_loop
fi_end:
        ret

; delete_line: Z = start of a line: remove it, close the gap
delete_line:
        movw    r28, r30                ; Y = where the rest moves to
        adiw    r30, 1
dl_skip:
        ld      r17, Z+
        tst     r17
        brne    dl_skip                 ; Z = start of the next line
dl_move:
        lds     r24, p_end
        lds     r25, p_end+1
        cp      r30, r24
        cpc     r31, r25
        brsh    dl_fin
        ld      r17, Z+
        st      Y+, r17
        rjmp    dl_move
dl_fin:
        sts     p_end, r28
        sts     p_end+1, r29
        ret

; make_room: open r4+2 bytes at Z by moving the tail of the program up
make_room:
        mov     r16, r4
        subi    r16, -2
        lds     r24, p_end
        lds     r25, p_end+1
        movw    r28, r24
        clr     r17
        add     r28, r16
        adc     r29, r17
        sts     p_end, r28              ; Y = new end
        sts     p_end+1, r29
mr_loop:
        cp      r30, r24                ; copy backwards until we reach Z
        cpc     r31, r25
        brsh    mr_done
        sbiw    r24, 1
        sbiw    r28, 1
        push    r30
        push    r31
        movw    r30, r24
        ld      r17, Z
        movw    r30, r28
        st      Z, r17
        pop     r31
        pop     r30
        rjmp    mr_loop
mr_done:
        ret

; store_line: r22 = line number (1..255), X = text. Empty text deletes the line.
store_line:
        mov     r3, r22
        movw    r30, r26
        clr     r4
sl_len:
        ld      r16, Z+
        tst     r16
        breq    sl_lend
        inc     r4
        rjmp    sl_len
sl_lend:
        clr     r5                      ; r5 = size of existing line (0 if none)
        mov     r16, r3
        rcall   find_line
        brcs    sl_checked
        movw    r28, r30                ; Y = start of existing line
        adiw    r30, 1
        inc     r5
sl_olen:
        inc     r5
        ld      r16, Z+
        tst     r16
        brne    sl_olen
sl_checked:
        tst     r4
        brne    sl_checkfit
        tst     r5                      ; empty text: delete if present
        breq    sl_done
        movw    r30, r28
        rjmp    delete_line
sl_checkfit:
        lds     r24, p_end              ; check capacity BEFORE deleting old line
        lds     r25, p_end+1
        sub     r24, r5
        clr     r17
        sbc     r25, r17
        mov     r16, r4
        subi    r16, -2
        add     r24, r16
        adc     r25, r17
        ldi     r18, low(PROG+PROGSIZE+1)
        ldi     r19, high(PROG+PROGSIZE+1)
        cp      r24, r18
        cpc     r25, r19
        brlo    sl_fits
        ldi     r30, low(full_msg*2)
        ldi     r31, high(full_msg*2)
        rjmp    print
sl_fits:
        tst     r5
        breq    sl_nodel
        movw    r30, r28
        rcall   delete_line
sl_nodel:
        mov     r16, r3
        rcall   find_insert
        rcall   make_room
        mov     r16, r3
        st      Z+, r16
sl_cp:
        ld      r16, X+
        st      Z+, r16
        tst     r16
        brne    sl_cp
sl_done:
        ret

; ------------------------------------------------------------
; expressions:  operand { (+ - * / %) operand }   evaluated left to right
; operand = number | letter | read <ch> | in <pin> | rnd <n>
eval:
        rcall   operand
ev_loop:
        rcall   skip_spaces
        ld      r16, X
        cpi     r16, '+'
        breq    ev_op
        cpi     r16, '-'
        breq    ev_op
        cpi     r16, '*'
        breq    ev_op
        cpi     r16, '/'
        breq    ev_op
        cpi     r16, '%'
        breq    ev_op
        ret
ev_op:
        mov     r2, r16
        adiw    r26, 1
        movw    r4, r24                 ; left -> r5:r4
        rcall   skip_spaces
        rcall   operand                 ; right -> r25:r24
        movw    r22, r24                ; right -> r23:r22
        movw    r24, r4                 ; left  -> r25:r24
        mov     r16, r2
        cpi     r16, '+'
        breq    ev_add
        cpi     r16, '-'
        breq    ev_sub
        cpi     r16, '*'
        breq    ev_mul
        rcall   sdiv                    ; '/' or '%'
        rjmp    ev_loop
ev_add:
        add     r24, r22
        adc     r25, r23
        rjmp    ev_loop
ev_sub:
        sub     r24, r22
        sbc     r25, r23
        rjmp    ev_loop
ev_mul:                                 ; 16 x 16 -> low 16 bits, hardware 8x8 multiplier
        mul     r24, r22
        movw    r18, r0
        mul     r25, r22
        add     r19, r0
        mul     r24, r23
        add     r19, r0
        movw    r24, r18
        rjmp    ev_loop

; sdiv: r25:r24 / r23:r22 (signed). r2 = '/' -> quotient, '%' -> remainder
sdiv:
        mov     r16, r22
        or      r16, r23
        brne    sd_ok
        clr     r24                     ; division by zero
        clr     r25
        rjmp    seterr
sd_ok:
        clr     r18                     ; bit0: dividend negative, bit1: result negative
        sbrs    r25, 7
        rjmp    sd_1
        com     r25
        neg     r24
        sbci    r25, 0xFF
        ori     r18, 3
sd_1:
        sbrs    r23, 7
        rjmp    sd_2
        com     r23
        neg     r22
        sbci    r23, 0xFF
        ldi     r16, 2
        eor     r18, r16
sd_2:
        clr     r20                     ; unsigned 16-bit division, shift and subtract
        clr     r21
        ldi     r19, 16
sd_loop:
        lsl     r24
        rol     r25
        rol     r20
        rol     r21
        cp      r20, r22
        cpc     r21, r23
        brlo    sd_next
        sub     r20, r22
        sbc     r21, r23
        inc     r24
sd_next:
        dec     r19
        brne    sd_loop
        mov     r16, r2
        cpi     r16, '/'
        brne    sd_rem
        sbrs    r18, 1
        ret
        rjmp    sd_neg
sd_rem:
        movw    r24, r20
        sbrs    r18, 0
        ret
sd_neg:
        com     r25
        neg     r24
        sbci    r25, 0xFF
        ret

; operand: one value at X -> r25:r24
operand:
        ld      r16, X
        mov     r17, r16
        subi    r17, 'a'
        cpi     r17, NVARS
        brsh    op_num                  ; not a letter: a number
        movw    r30, r26
        ldd     r18, Z+1                ; the character after the letter
        subi    r18, 'a'
        cpi     r18, NVARS
        brlo    op_func                 ; two letters in a row: a function word
        adiw    r26, 1
        mov     r16, r17
        rjmp    get_var
op_num:
        rjmp    parse_here
op_func:
        rcall   read_word
        ldi     r30, low(fn_table*2)
        ldi     r31, high(fn_table*2)
        rcall   find_word
        tst     r16
        breq    op_bad
        push    r16
        rcall   skip_spaces
        rcall   operand                 ; the argument
        pop     r16
        cpi     r16, 1
        breq    fn_read
        cpi     r16, 2
        breq    fn_in
        ; rnd <n>: a random number 0 .. n-1
        mov     r18, r24
        tst     r25
        brne    op_bad
        tst     r18
        breq    op_zero
        rcall   rnd
        rcall   modr
        mov     r24, r16
        clr     r25
        ret
op_zero:
        clr     r24
        clr     r25
        ret
op_bad:
        clr     r24
        clr     r25
        rjmp    seterr

; read <channel>: ADC, 10 bits. 0..5 = A0..A5, 8 = the chip's temperature sensor
fn_read:
        tst     r25
        brne    op_bad
        cpi     r24, 9
        brsh    op_bad
        cpi     r24, 6
        brlo    fr_ok
        cpi     r24, 8
        brne    op_bad
fr_ok:
        ldi     r16, (1<<6)             ; reference = AVcc
        cpi     r24, 8
        brne    fr_ref
        ldi     r16, (1<<7)|(1<<6)      ; temperature sensor needs the 1.1 V reference
fr_ref:
        or      r16, r24
        sts     ADMUX, r16
        cpi     r24, 8
        brne    fr_conv
        ldi     r22, low(8000)          ; ~2 ms settling when switching to 1.1 V bandgap
        ldi     r23, high(8000)
fr_settle:
        subi    r22, 1
        sbci    r23, 0
        brne    fr_settle
fr_conv:
        rcall   adc_conv                ; first conversion: let it settle
        rcall   adc_conv
        lds     r24, ADCL
        lds     r25, ADCH
        ret
adc_conv:
        ldi     r16, (1<<7)|(1<<6)|7    ; enable, start, clock / 128
        sts     ADCSRA, r16
ac_wait:
        lds     r16, ADCSRA
        sbrc    r16, 6
        rjmp    ac_wait
        ret

; in <pin>: 1 if the pin reads high, else 0
fn_in:
        rcall   pin_mask
        brcs    op_bad
        tst     r18
        brne    fi_b
        in      r16, PIND_IO
        rjmp    fi_test
fi_b:
        in      r16, PINB_IO
fi_test:
        and     r16, r17
        clr     r25
        clr     r24
        breq    fi_done
        inc     r24
fi_done:
        ret

; get_var: r16 = index -> r25:r24 ;  set_var: r16 = index, value in r25:r24
get_var:
        ldi     r30, low(vars)
        ldi     r31, high(vars)
        lsl     r16
        add     r30, r16
        clr     r16
        adc     r31, r16
        ld      r24, Z+
        ld      r25, Z
        ret
set_var:
        ldi     r30, low(vars)
        ldi     r31, high(vars)
        lsl     r16
        add     r30, r16
        clr     r16
        adc     r31, r16
        st      Z+, r24
        st      Z, r25
        ret

; rnd: r16 = 8 random bits (16-bit shift-register generator); clobbers r24, r25
rnd:
        lds     r24, sdl
        lds     r25, sdh
        mov     r16, r24
        or      r16, r25
        brne    rnd_ok
        ldi     r24, 1                  ; never let the generator sit at zero
rnd_ok:
        lsr     r25
        ror     r24
        brcc    rnd_no
        ldi     r16, 0xB4
        eor     r25, r16
rnd_no:
        sts     sdl, r24
        sts     sdh, r25
        mov     r16, r25
        ret

; modr: r16 = r16 mod r18
modr:
        cp      r16, r18
        brlo    modr_end
        sub     r16, r18
        rjmp    modr
modr_end:
        ret

; ------------------------------------------------------------
; text handling
find_word:                              ; Z = table in flash (words ending in 0, table ends with an extra 0)
        clr     r19                     ; returns r16 = position of wbuf in the table (1..), 0 = none
fw_next:
        inc     r19
        lpm     r16, Z
        tst     r16
        breq    fw_none
        ldi     r28, low(wbuf)
        ldi     r29, high(wbuf)
fw_cmp:
        lpm     r16, Z+
        ld      r17, Y+
        cp      r16, r17
        brne    fw_skip
        tst     r16
        brne    fw_cmp
        mov     r16, r19
        ret
fw_skip:
        tst     r16
        breq    fw_next
fw_skip_loop:
        lpm     r16, Z+
        tst     r16
        brne    fw_skip_loop
        rjmp    fw_next
fw_none:
        clr     r16
        ret

skip_spaces:
        ld      r16, X
        cpi     r16, ' '
        brne    ss_end
        adiw    r26, 1
        rjmp    skip_spaces
ss_end:
        ret

read_word:                              ; copy one word from X into wbuf; r16 = its length
        ldi     r28, low(wbuf)
        ldi     r29, high(wbuf)
        clr     r18
rw_loop:
        ld      r16, X
        tst     r16
        breq    rw_end
        cpi     r16, ' '
        breq    rw_end
        adiw    r26, 1
        cpi     r18, WORDMAX
        brsh    rw_loop
        st      Y+, r16
        inc     r18
        rjmp    rw_loop
rw_end:
        clr     r16
        st      Y, r16
        mov     r16, r18
        ret

; parse_here: signed decimal number at X -> r25:r24 (X stops after the digits)
parse_here:
        clr     r24
        clr     r25
        clr     r21                     ; sign flag
        clr     r20                     ; digit counter
        ld      r16, X
        cpi     r16, '-'
        brne    pn_loop
        inc     r21
        adiw    r26, 1
pn_loop:
        ld      r16, X
        subi    r16, '0'
        cpi     r16, 10
        brsh    pn_end
        inc     r20
        adiw    r26, 1
        movw    r22, r24
        lsl     r24
        rol     r25
        lsl     r24
        rol     r25
        add     r24, r22
        adc     r25, r23
        lsl     r24
        rol     r25
        add     r24, r16
        clr     r16
        adc     r25, r16
        rjmp    pn_loop
pn_end:
        tst     r20
        breq    pn_err
        tst     r21
        breq    pn_ret2
        com     r24
        com     r25
        adiw    r24, 1
pn_ret2:
        ret
pn_err:
        rjmp    seterr

; print_num: signed 16-bit number in r25:r24
print_num:
        sbrs    r25, 7
        rjmp    prn_pos
        ldi     r16, '-'
        rcall   tx
        com     r24
        com     r25
        adiw    r24, 1
prn_pos:
        ldi     r30, low(powers*2)
        ldi     r31, high(powers*2)
        ldi     r20, 4
        clr     r19
prn_power:
        lpm     r22, Z+
        lpm     r23, Z+
        clr     r21
prn_sub:
        cp      r24, r22
        cpc     r25, r23
        brlo    prn_got
        sub     r24, r22
        sbc     r25, r23
        inc     r21
        rjmp    prn_sub
prn_got:
        tst     r21
        brne    prn_out
        tst     r19
        breq    prn_skip
prn_out:
        ldi     r16, '0'
        add     r16, r21
        rcall   tx
        inc     r19
prn_skip:
        dec     r20
        brne    prn_power
        ldi     r16, '0'
        add     r16, r24
        rjmp    tx

; ------------------------------------------------------------
; serial line
tx:
        lds     r17, UCSR0A
        sbrs    r17, 5
        rjmp    tx
        sts     UDR0, r16
        ret

; rx_try: non-blocking read from RX ring buffer -> r16; carry set if empty
rx_try:
        lds     r17, rx_tail
        lds     r16, rx_head
        cp      r17, r16
        breq    rxt_empty
        ldi     r31, high(rxbuf)
        mov     r30, r17
        ld      r16, Z
        inc     r17
        sts     rx_tail, r17
        clc
        ret
rxt_empty:
        sec
        ret

rx:
        inc     r15                     ; counts while we wait: human timing = random seed
        rcall   rx_try
        brcs    rx
        lds     r17, sdl
        add     r17, r15
        sts     sdl, r17
        ret

print:                                  ; zero-terminated string from FLASH at Z
        lpm     r16, Z+
        tst     r16
        breq    print_end
        rcall   tx
        rjmp    print
print_end:
        ret

newline:
        ldi     r16, 13
        rcall   tx
        ldi     r16, 10
        rcall   tx
        ret

readline:                               ; typed line -> buf (zero-terminated), with backspace
        ldi     r26, low(buf)
        ldi     r27, high(buf)
        clr     r18
rl_loop:
        rcall   rx
        cpi     r16, 13
        breq    rl_done
        cpi     r16, 8
        breq    rl_back
        cpi     r16, 127
        breq    rl_back
        cpi     r16, ' '                ; ignore other control characters (including LF)
        brlo    rl_loop
        cpi     r18, BUFSIZE-1
        brsh    rl_loop
        st      X+, r16
        inc     r18
        rcall   tx
        rjmp    rl_loop
rl_back:
        tst     r18
        breq    rl_loop
        dec     r18
        sbiw    r26, 1
        ldi     r16, 8
        rcall   tx
        ldi     r16, ' '
        rcall   tx
        ldi     r16, 8
        rcall   tx
        rjmp    rl_loop
rl_done:
        clr     r16
        st      X, r16
        rjmp    newline

; ------------------------------------------------------------
; Snake game (ANSI/VT100 terminal, 125 ms ticks via Timer1)
; WASD or arrow keys to steer, Q or Ctrl-C to quit. +10 per apple, win at WINSCORE.
do_snake:
        clr     r16
        sts     sn_score, r16
        sts     sn_dir, r16             ; 0=right, 1=down, 2=left, 3=up
        sts     sn_ndir, r16
        sts     sn_esc, r16
        sts     sn_tail, r16
        ldi     r16, 2
        sts     sn_head, r16

        ldi     r16, 13                 ; initial 3-cell snake centered on board
        sts     sx+0, r16
        ldi     r16, 14
        sts     sx+1, r16
        ldi     r16, 15
        sts     sx+2, r16
        ldi     r16, 7
        sts     sy+0, r16
        sts     sy+1, r16
        sts     sy+2, r16

        rcall   sn_draw_board

        ldi     r22, 13
        ldi     r23, 7
        ldi     r16, 'o'
        rcall   sn_put
        ldi     r22, 14
        ldi     r23, 7
        ldi     r16, 'o'
        rcall   sn_put
        ldi     r22, 15
        ldi     r23, 7
        ldi     r16, '@'
        rcall   sn_put

        rcall   sn_spawn_food
        ldi     r16, (1<<1)             ; clear pending Timer1 compare flag
        out     TIFR1_IO, r16

sn_tick:
sn_wait:
        rcall   sn_input
        brcc    sn_wchk
        rjmp    sn_quit_exit
sn_wchk:
        sbis    TIFR1_IO, 1             ; wait for 125 ms tick
        rjmp    sn_wait
        ldi     r16, (1<<1)
        out     TIFR1_IO, r16

        lds     r16, sn_ndir            ; lock in queued direction
        sts     sn_dir, r16

        lds     r18, sn_head            ; compute next head (r2, r3)
        ldi     r31, high(sx)
        mov     r30, r18
        ld      r2, Z
        ldi     r31, high(sy)
        ld      r3, Z

        lds     r16, sn_dir
        cpi     r16, 0
        breq    sn_d0
        cpi     r16, 1
        breq    sn_d1
        cpi     r16, 2
        breq    sn_d2
        dec     r3                      ; 3 = up
        rjmp    sn_dmove
sn_d0:
        inc     r2                      ; 0 = right
        rjmp    sn_dmove
sn_d1:
        inc     r3                      ; 1 = down
        rjmp    sn_dmove
sn_d2:
        dec     r2                      ; 2 = left
sn_dmove:
        mov     r16, r2                 ; wall check (unsigned catches -1 and W/H)
        cpi     r16, W
        brlo    sn_xok
        rjmp    sn_lose
sn_xok:
        mov     r16, r3
        cpi     r16, H
        brlo    sn_yok
        rjmp    sn_lose
sn_yok:
        clr     r4                      ; r4 = 1 if eating food this tick
        lds     r16, sn_fx
        cp      r16, r2
        brne    sn_chk_self
        lds     r16, sn_fy
        cp      r16, r3
        brne    sn_chk_self
        inc     r4
sn_chk_self:
        lds     r18, sn_tail
        tst     r4
        brne    sn_chk_all              ; eating: tail stays, check entire snake
        inc     r18                     ; moving: tail vacates, skip old tail
sn_chk_all:
        rcall   sn_hit_from
        brcc    sn_alive
        rjmp    sn_lose
sn_alive:
        tst     r4
        brne    sn_grow
        lds     r18, sn_tail            ; erase old tail and advance tail index
        ldi     r31, high(sx)
        mov     r30, r18
        ld      r22, Z
        ldi     r31, high(sy)
        ld      r23, Z
        ldi     r16, ' '
        rcall   sn_put
        lds     r16, sn_tail
        inc     r16
        sts     sn_tail, r16
sn_grow:
        lds     r18, sn_head            ; turn old head into body segment
        ldi     r31, high(sx)
        mov     r30, r18
        ld      r22, Z
        ldi     r31, high(sy)
        ld      r23, Z
        ldi     r16, 'o'
        rcall   sn_put

        lds     r18, sn_head            ; store and draw new head
        inc     r18
        sts     sn_head, r18
        ldi     r31, high(sx)
        mov     r30, r18
        st      Z, r2
        ldi     r31, high(sy)
        st      Z, r3
        mov     r22, r2
        mov     r23, r3
        ldi     r16, '@'
        rcall   sn_put

        tst     r4
        brne    sn_ate
        rjmp    sn_tick
sn_ate:
        lds     r16, sn_score
        subi    r16, -10
        sts     sn_score, r16
        rcall   sn_draw_score
        lds     r16, sn_score
        cpi     r16, WINSCORE
        brlo    sn_more
        rjmp    sn_win
sn_more:
        rcall   sn_spawn_food
        rjmp    sn_tick

sn_win:
        ldi     r22, 1
        ldi     r23, H+4
        rcall   ansi_pos
        ldi     r30, low(sn_show_cur*2)
        ldi     r31, high(sn_show_cur*2)
        rcall   print
        ldi     r30, low(sn_win_msg*2)
        ldi     r31, high(sn_win_msg*2)
        rjmp    print

sn_lose:
        ldi     r22, 1
        ldi     r23, H+4
        rcall   ansi_pos
        ldi     r30, low(sn_show_cur*2)
        ldi     r31, high(sn_show_cur*2)
        rcall   print
        ldi     r30, low(sn_over_msg*2)
        ldi     r31, high(sn_over_msg*2)
        rcall   print
        lds     r24, sn_score
        clr     r25
        rcall   print_num
        rjmp    newline

sn_quit_exit:
        ldi     r22, 1
        ldi     r23, H+4
        rcall   ansi_pos
        ldi     r30, low(sn_show_cur*2)
        ldi     r31, high(sn_show_cur*2)
        rjmp    print

; sn_draw_board: clear screen, hide cursor, draw score header and border
sn_draw_board:
        ldi     r30, low(sn_init_str*2)
        ldi     r31, high(sn_init_str*2)
        rcall   print
        rcall   sn_hline
        ldi     r20, H
sn_row:
        ldi     r16, '|'
        rcall   tx
        ldi     r21, W
sn_col:
        ldi     r16, ' '
        rcall   tx
        dec     r21
        brne    sn_col
        ldi     r16, '|'
        rcall   tx
        rcall   newline
        dec     r20
        brne    sn_row
sn_hline:
        ldi     r16, '+'
        rcall   tx
        ldi     r21, W
sn_hl_loop:
        ldi     r16, '-'
        rcall   tx
        dec     r21
        brne    sn_hl_loop
        ldi     r16, '+'
        rcall   tx
        rjmp    newline

; sn_spawn_food: place '*' on a random unoccupied cell
sn_spawn_food:
        rcall   rnd
        ldi     r18, W
        rcall   modr
        mov     r2, r16
        rcall   rnd
        ldi     r18, H
        rcall   modr
        mov     r3, r16
        rcall   sn_on_snake
        brcs    sn_spawn_food
        sts     sn_fx, r2
        sts     sn_fy, r3
        mov     r22, r2
        mov     r23, r3
        ldi     r16, '*'
        rjmp    sn_put

; sn_on_snake / sn_hit_from: test if (r2, r3) hits snake[r18..sn_head]; carry = hit
sn_on_snake:
        lds     r18, sn_tail
sn_hit_from:
        lds     r19, sn_head
sn_hloop:
        ldi     r31, high(sx)
        mov     r30, r18
        ld      r16, Z
        cp      r16, r2
        brne    sn_hnext
        ldi     r31, high(sy)
        ld      r16, Z
        cp      r16, r3
        breq    sn_hyes
sn_hnext:
        cp      r18, r19
        breq    sn_hno
        inc     r18
        rjmp    sn_hloop
sn_hyes:
        sec
        ret
sn_hno:
        clc
        ret

; sn_input: non-blocking WASD / arrow keys / Q / Ctrl-C; carry = quit
sn_input:
        inc     r15
        rcall   rx_try
        brcc    si_got
        rjmp    si_none
si_got:
        lds     r17, sdl
        add     r17, r15
        sts     sdl, r17
        cpi     r16, 3                  ; Ctrl-C
        breq    si_quit
        lds     r17, sn_esc
        cpi     r17, 1
        breq    si_esc1
        cpi     r17, 2
        breq    si_esc2
        cpi     r16, 27                 ; ESC starts an arrow sequence
        brne    si_key
        ldi     r17, 1
        sts     sn_esc, r17
        rjmp    si_none
si_esc1:
        clr     r17
        cpi     r16, '['
        brne    si_esc_set
        ldi     r17, 2
si_esc_set:
        sts     sn_esc, r17
        rjmp    si_none
si_esc2:
        clr     r17
        sts     sn_esc, r17
        ldi     r18, 3                  ; Up:    ESC [ A
        cpi     r16, 'A'
        breq    si_dir
        ldi     r18, 1                  ; Down:  ESC [ B
        cpi     r16, 'B'
        breq    si_dir
        ldi     r18, 0                  ; Right: ESC [ C
        cpi     r16, 'C'
        breq    si_dir
        ldi     r18, 2                  ; Left:  ESC [ D
        cpi     r16, 'D'
        breq    si_dir
        rjmp    si_none
si_key:
        ori     r16, 0x20               ; fold uppercase WASD/Q to lowercase
        cpi     r16, 'q'
        breq    si_quit
        ldi     r18, 3
        cpi     r16, 'w'
        breq    si_dir
        ldi     r18, 1
        cpi     r16, 's'
        breq    si_dir
        ldi     r18, 2
        cpi     r16, 'a'
        breq    si_dir
        ldi     r18, 0
        cpi     r16, 'd'
        breq    si_dir
        rjmp    si_none
si_dir:
        lds     r17, sn_dir             ; disallow 180-degree self-reversal
        eor     r17, r18
        cpi     r17, 2
        breq    si_none
        sts     sn_ndir, r18
si_none:
        clc
        ret
si_quit:
        sec
        ret

sn_draw_score:
        ldi     r22, 8
        ldi     r23, 1
        rcall   ansi_pos
        lds     r24, sn_score
        clr     r25
        rjmp    print_num

; sn_put: draw char r16 at playfield (x=r22, y=r23)
sn_put:
        push    r16
        subi    r22, -2                 ; col = x + 2
        subi    r23, -3                 ; row = y + 3
        rcall   ansi_pos
        pop     r16
        rjmp    tx

; ansi_pos: move cursor to 1-based (col=r22, row=r23)
ansi_pos:
        push    r22
        ldi     r16, 27
        rcall   tx
        ldi     r16, '['
        rcall   tx
        mov     r24, r23
        clr     r25
        rcall   print_num
        ldi     r16, ';'
        rcall   tx
        pop     r24
        clr     r25
        rcall   print_num
        ldi     r16, 'H'
        rjmp    tx

; ------------------------------------------------------------
; Flash tables and strings (every .db line is even-byte-aligned)
cmd_table:
        .db "set",0, "print",0, "pin",0, "wait",0, "goto",0
        .db "if",0, "run",0, "list",0, "new",0
        .db "save",0, "load",0, "snake",0, "end",0
        .db "help",0, 0

pin_table:
        .db "out",0, "high",0, "low",0, 0

fn_table:
        .db "read",0, "in",0, "rnd",0, 0, 0

powers:
        .dw 10000, 1000, 100, 10

banner:
        .db "TINY COMPUTER v1.0", 13, 10
        .db "type help", 13, 10, 0

prompt:
        .db "> ", 0, 0

loaded_msg:
        .db "loaded ", 0

bytes_msg:
        .db " bytes", 13, 10, 0, 0

saved_msg:
        .db "saved", 13, 10, 0

err_msg:
        .db "?", 0

in_msg:
        .db " in ", 0, 0

noline_msg:
        .db "? no line", 13, 10, 0

break_msg:
        .db "break", 13, 10, 0

full_msg:
        .db "memory full", 13, 10, 0

help_msg:
        .db "N) cmd     store line (1..255)", 13, 10
        .db "set a expr assign var a..z", 13, 10
        .db "print x    print expr or ", 34, "str", 34, 13, 10
        .db "pin n mode 2..13: out|high|low", 13, 10
        .db "wait ms    delay in ms", 13, 10
        .db "goto N     jump to line #N", 13, 10
        .db "if a<b goto N  cmp: = < > <= >= <>", 13, 10
        .db "run / list / new / end / snake", 13, 10
        .db "save / load   EEPROM storage", 13, 10
        .db "fn: read 0..5|8, in 2..13, rnd n", 13, 10, 0, 0

sn_init_str:
        .db 27, "[2J", 27, "[H", 27, "[?25lSCORE: 0 "
        .db "   WASD/arrows, Q quit", 13, 10, 0, 0

sn_show_cur:
        .db 27, "[?25h", 0, 0

sn_win_msg:
        .db "YOU WIN! Score: 200", 13, 10, 0

sn_over_msg:
        .db "GAME OVER! Score: ", 0, 0

; ------------------------------------------------------------
; SRAM layout (ATmega328P: 0x0100..0x08FF)
.dseg
.org 0x0100
vars:       .byte NVARS*2       ; 52 bytes: variables a..z
buf:        .byte BUFSIZE       ; 64 bytes: typed line buffer
wbuf:       .byte WORDMAX+1     ;  8 bytes: current word + NUL
p_end:      .byte 2             ; end pointer of stored program
p_cur:      .byte 2             ; current executing line pointer
p_next:     .byte 2             ; next executing line pointer
running:    .byte 1
stopflag:   .byte 1
jumpflag:   .byte 1
errflag:    .byte 1
jline:      .byte 1
sdl:        .byte 1             ; 16-bit LFSR seed
sdh:        .byte 1
rx_head:    .byte 1             ; UART RX ring buffer write index
rx_tail:    .byte 1             ; UART RX ring buffer read index
sn_head:    .byte 1             ; Snake ring buffer head index
sn_tail:    .byte 1             ; Snake ring buffer tail index
sn_dir:     .byte 1             ; active direction
sn_ndir:    .byte 1             ; queued direction
sn_fx:      .byte 1             ; food X
sn_fy:      .byte 1             ; food Y
sn_score:   .byte 1             ; score (0..WINSCORE)
sn_esc:     .byte 1             ; ANSI arrow parser state

; 0x0200..0x03FF = PROG (512 bytes, referenced by .equ PROG = 0x0200)

.org 0x0400
sx:         .byte 256           ; Snake X ring buffer (page-aligned)
sy:         .byte 256           ; Snake Y ring buffer (page-aligned)

.org 0x0600
rxbuf:      .byte 256           ; UART RX ring buffer (page-aligned)
; 0x0700..0x08FF = 512 bytes free for the hardware stack

        