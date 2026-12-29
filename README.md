# ard-tin-com

A standalone, interactive line-numbered interpreter for the ATmega328P (Arduino UNO), written in pure AVR assembly—no C, no Arduino core, no PC-side compiler. Flash it once, connect over serial at `115200 8N1`, and you get a prompt where you can run commands directly, store/edit programs in SRAM, save one program to EEPROM, poke pins/ADC, and play terminal Snake.

---

## What It Is (and Isn't)

- **Is:** A single-file AVR assembly firmware (`~4 KB` of Flash, assembling with `avra` 1.4.x) that turns an UNO into a self-hosted 16-bit integer programming environment.
- **Is not:** A compiler, a bytecode VM, a full BASIC implementation, or a multi-file OS. Programs are stored as raw NUL-terminated ASCII lines and re-parsed on every iteration.

---

## Build, Flash, and Connect

Requires `avra`, `avrdude`, and a serial terminal that supports ANSI/VT100 escapes (for `snake`), such as `picocom` or `screen`.

```bash
# Assemble (produces main.hex and v01.lst)
avra -l v01.lst main.asm

# Flash over USB via the UNO's Optiboot bootloader
avrdude -p m328p -c arduino -P /dev/ttyACM0 -b 115200 -U flash:w:main.hex:i

# Connect (opening the port resets the UNO)
picocom -b 115200 /dev/ttyACM0
# Exit picocom: Ctrl-A, Ctrl-X