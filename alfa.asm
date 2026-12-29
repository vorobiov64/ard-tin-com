; ============================================================
; main.asm  -  Day 0
; ATmega328P (Arduino UNO), 16 MHz, pure assembly, no includes
; Goal: UART driver + prompt + line editor (echo, backspace)
; ============================================================

; ---- hardware registers (data-space addresses, from the datasheet) ----
.equ UCSR0A = 0xC0          ; UART status:  bit7 RXC0, bit5 UDRE0, bit1 U2X0
.equ UCSR0B = 0xC1          ; UART control: bit4 RXEN0, bit3 TXEN0
.equ UCSR0C = 0xC2          ; UART format:  bit2:1 = 11 -> 8 data bits
.equ UBRR0L = 0xC4          ; baud rate, low byte
.equ UBRR0H = 0xC5          ; baud rate, high byte
.equ UDR0   = 0xC6          ; UART data register
.equ SPL_IO = 0x3D          ; stack pointer low  (I/O address)
.equ SPH_IO = 0x3E          ; stack pointer high (I/O address)

.equ BUFSIZE = 64           ; line buffer size in SRAM

.device ATmega328P
.cseg
.org 0x0000
        rjmp    reset

; ------------------------------------------------------------
reset:
        ; stack pointer = top of SRAM (0x08FF)
        ; A stack is a memory area used by the microcontroller to temporarily store information. Result Stack Pointer = 0x08FF
        ldi     r16, high(0x08FF)
        out     SPH_IO, r16
        ldi     r16, low(0x08FF)
        out     SPL_IO, r16

        ; !!! UART: 115200 baud with U2X0=1 -> UBRR = 16
        ; or 117647 baud, cuz Baud rate = 16,000,000 / (8 × (16 + 1)) = 117647 baud...interesting question...we can speed it up, but lohnt es das? 
        clr     r16                     ; Clear Register  => r16 = 0
        sts     UBRR0H, r16             ; Stores zero in the high byte of the baud-rate register.
        ldi     r16, 16                 ; Loads decimal 16 into r16.
        sts     UBRR0L, r16             ; => UBRR0 = 16
        ; here we go. double-speed mode for USART BAUD-RATE GENERATOR. (1<<1) means “shift 1 one position to the left” -> result is 2 (binary 00000010)
        ldi     r16, (1<<1)             ; Bit 1 is U2X0.
        sts     UCSR0A, r16             ; double-speed mode is enabled.
        ; Enabling transmission and reception
        ldi     r16, (1<<4)|(1<<3)      ; RXEN0 | TXEN0  (1<<4) = 00010000 (1<<3) = 00001000
        sts     UCSR0B, r16             ; result 00011000 -- writes this value into the UART control register. So RXEN0: Receiving, TXEN0: Transmitting.
        ; Now the microcontroller can receive and transmit serial data.

        ldi     r16, (1<<2)|(1<<1)      ; JUST OR
        sts     UCSR0C, r16             ; 8N1 ( 8 data bits. 1 stop bit. No parity.)
        
        ; banner
        ldi     r30, low(msg*2)         ; Z = byte address of the string (r31:r30)
        ldi     r31, high(msg*2)        ; Multiplying by 2 converts the address into the format required by LPM.
        rcall   print                   ; 
        
        ldi     r30, low(hello*2)
        ldi     r31, high(hello*2)
        rcall   print

main_loop:
        ldi     r30, low(prompt*2)      ; Loads the address of the prompt string into the Z pointer.
        ldi     r31, high(prompt*2)     
        rcall   print                   ; Displays the prompt on the computer.
        rcall   readline                ; This function waits for keyboard input and stores the characters in SRAM.
        rcall   show_line               ; Displays the complete line stored in SRAM.
        rjmp    main_loop               ; Jumps back to the beginning of the main loop.

; ------------------------------------------------------------
; tx: send the byte in r16 (waits until the UART is ready)
tx:
        lds     r17, UCSR0A
        sbrs    r17, 5                  ; UDRE0 set = ready -> skip the jump
        rjmp    tx
        sts     UDR0, r16
        ret

; rx: wait for a byte, return it in r16
rx:
        lds     r17, UCSR0A
        sbrs    r17, 7                  ; RXC0 set = byte arrived
        rjmp    rx
        lds     r16, UDR0
        ret

; print: send the zero-terminated string from FLASH at Z
print:
        lpm     r16, Z+
        tst     r16
        breq    print_end
        rcall   tx
        rjmp    print
print_end:
        ret

; newline: send CR LF
newline:
        ldi     r16, 13
        rcall   tx
        ldi     r16, 10
        rcall   tx
        ret

; ------------------------------------------------------------
; readline: read a line into buf (SRAM), zero-terminated
; r18 = number of characters typed, X (r27:r26) = write pointer
readline:
        ldi     r26, low(buf)
        ldi     r27, high(buf)
        clr     r18
rl_loop:
        rcall   rx
        cpi     r16, 13                 ; Enter
        breq    rl_done
        cpi     r16, 8                  ; Backspace
        breq    rl_back
        cpi     r16, 127                ; Delete (many terminals send this)
        breq    rl_back
        cpi     r18, BUFSIZE-1          ; buffer full? ignore the key
        brsh    rl_loop
        st      X+, r16                 ; store and advance pointer
        inc     r18
        rcall   tx                      ; echo the character
        rjmp    rl_loop
rl_back:
        tst     r18                     ; nothing to delete?
        breq    rl_loop
        dec     r18
        sbiw    r26, 1                  ; pointer one step back
        ldi     r16, 8                  ; cursor left
        rcall   tx
        ldi     r16, ' '                ; erase character
        rcall   tx
        ldi     r16, 8                  ; cursor left again
        rcall   tx
        rjmp    rl_loop
rl_done:
        clr     r16
        st      X, r16                  ; end-of-string marker
        rjmp    newline                 ; (tail call: newline's ret returns for us)

; show_line: print the zero-terminated string stored in buf (SRAM)
show_line:
        ldi     r26, low(buf)
        ldi     r27, high(buf)
sl_loop:
        ld      r16, X+
        tst     r16
        breq    sl_end
        rcall   tx
        rjmp    sl_loop
sl_end:
        rjmp    newline

; ------------------------------------------------------------
; strings in flash (each must have an EVEN number of bytes)
msg:    .db "AVR ready", 13, 10, 0      ; 9 + 3 = 12 bytes
prompt: .db "> ", 0, 0                  ; 2 + 2 = 4 bytes
hello:  .db "hello world", 13, 10, 0
; ------------------------------------------------------------
; SRAM variables. 328P SRAM starts at 0x0100.
.dseg
.org 0x0100
buf:    .byte BUFSIZE
