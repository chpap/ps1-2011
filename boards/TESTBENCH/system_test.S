#
# Program for system_tb.sv: runs from the ROM socket and tries every part of the
# system board. It writes a step number to port 80h before each step. At the end it
# writes AAh, or FFh as soon as something is wrong.
#
        .code16
        .arch   i286                    # or as makes 386 long jumps
        .intel_syntax noprefix
        .text

        .equ    ROM_SEG, 0xF000         # this file is the upper 64 KB of the ROM
        .equ    RESUME, 0x0500          # RAM: which step a CPU reset goes on with
        .equ    TICKS, 0x0502           # RAM: interrupts counted by the handlers
        .equ    CLOCKS, 0x0504
        .equ    NMIS, 0x0506
        .equ    KEYS, 0x0508            # RAM: bytes from the keyboard, then the mouse
        .equ    KEY_COUNT, 0x050E
        .equ    SERIAL, 0x0512          # RAM: byte from the serial port, and 1 if there is one
        .equ    PRINTER, 0x0514
        .equ    DISKETTE, 0x0516        # RAM: interrupts of the diskette controller
        .equ    SECTOR, 0x3000          # RAM: a sector from the diskette
        .equ    BUFFER, 0x1001          # an odd address on purpose

        .macro  STEP n
        mov     al, \n
        out     0x80, al
        .endm

        .macro  WAIT_CARD
        out     0xED, al                # a port with nothing on it
        .endm

start:  cli
        xor     ax, ax
        mov     ds, ax
        mov     es, ax
        mov     ss, ax
        mov     sp, 0x4000
        cld

        # After a CPU reset the RAM still says where to go on
        in      al, 0x70                # only to have a read of a write-only port
        cmp     word ptr [RESUME], 0x1234
        je      after_shutdown
        cmp     word ptr [RESUME], 0x9ABC
        jne     cold
        jmp     after_8042

fail:   mov     al, 0xFF
        out     0x80, al
        hlt
        jmp     fail

cold:
        #
        # 1: RAM. Words, bytes and a word at an odd address
        #
        STEP    0x01
        mov     di, 0x0600
        mov     word ptr [di], 0x1234
        mov     byte ptr [di+1], 0x56
        cmp     word ptr [di], 0x5634
        jne     fail
        mov     byte ptr [di], 0x78
        cmp     word ptr [di], 0x5678
        jne     fail
        mov     word ptr [di+3], 0x9ABC
        cmp     byte ptr [di+3], 0xBC
        jne     fail
        cmp     byte ptr [di+4], 0x9A
        jne     fail
        cmp     word ptr [di+3], 0x9ABC
        jne     fail
        # 512 KB until setup register 103h says more: the last word is separate from the
        # first, and past it reads FFFF
        mov     word ptr [0], 0x1111
        mov     ax, 0x7000
        mov     es, ax
        mov     word ptr es:[0xFFFE], 0x2222
        cmp     word ptr [0], 0x1111
        jne     fail
        mov     ax, 0x8000
        mov     es, ax
        mov     word ptr es:[0], 0x3333
        cmp     word ptr es:[0], 0xFFFF
        jne     fail
        cmp     word ptr [0], 0x1111
        jne     fail

        jmp     1f
fail0:  jmp     fail

        # The cache holds one word of each of these three, which are 4 KB apart
1:      mov     word ptr [0x2000], 0xA0A0
        mov     word ptr [0x3000], 0xB1B1
        mov     word ptr [0x2FFE], 0xC2C2
        cmp     word ptr [0x2000], 0xA0A0
        jne     fail0
        cmp     word ptr [0x3000], 0xB1B1
        jne     fail0
        mov     byte ptr [0x2001], 0x5A         # not in the cache now
        mov     byte ptr [0x3001], 0xA5         # in the cache
        cmp     word ptr [0x3000], 0xA5B1
        jne     fail0
        cmp     word ptr [0x2000], 0x5AA0
        jne     fail0
        cmp     word ptr [0x3000], 0xA5B1
        jne     fail0

        # 8 KB of different words, twice the cache
        mov     ax, 0x2000
        mov     es, ax
        sub     di, di
        mov     cx, 0x1000
        mov     ax, 0x1357
1:      stosw
        add     ax, 0x1F3D
        loop    1b
        sub     di, di
        mov     cx, 0x1000
        mov     ax, 0x1357
1:      scasw
        jne     fail0
        add     ax, 0x1F3D
        loop    1b

        # 2.5 MB: 640 KB, and RAM at 1 MB. Then the second 128 KB off
        mov     al, 5
        mov     dx, 0x103
        call    setup_write
        mov     ax, 0x9000
        mov     es, ax
        mov     word ptr es:[0xFFFE], 0x4444
        cmp     word ptr es:[0xFFFE], 0x4444
        jne     fail0
        cmp     word ptr [0], 0x1111
        jne     fail0
        mov     ax, 0xFFFF
        mov     es, ax
        mov     word ptr es:[0x0010], 0x5555    # 100000. The 8042 has A20 on
        cmp     word ptr es:[0x0010], 0x5555
        jne     fail0
        cmp     word ptr [0], 0x1111
        jne     fail0
        mov     al, 0x1D
        mov     dx, 0x104
        call    setup_write
        mov     ax, 0x2000
        mov     es, ax
        cmp     word ptr es:[0], 0xFFFF
        jne     fail0
        mov     al, 0x1F
        call    setup_write
        cmp     word ptr es:[0], 0x1357
        jne     fail0
        # Without the RAM of the board the card is there, with 2 MB
        mov     al, 0x07
        mov     dx, 0x105
        call    setup_write
        mov     ax, 0xFFFF
        mov     es, ax
        cmp     word ptr es:[0x0010], 0x5555
        jne     fail0
        mov     al, 0x0F
        call    setup_write
        mov     al, 0
        mov     dx, 0x103
        call    setup_write

        # The setup registers as POST tests them, and not there with the setup off
        mov     al, 0x20
        out     0x94, al
        in      al, 0x94
        and     al, 0xA0
        cmp     al, 0x20
        jne     fail0
        mov     dx, 0x102
        mov     al, 0x60
        out     dx, al
        in      al, dx
        cmp     al, 0x68
        jne     fail0
        mov     dx, 0x105
        in      al, dx
        cmp     al, 0x0F
        jne     fail0
        mov     al, 0xA0
        out     0x94, al
        in      al, dx
        cmp     al, 0xFF
        jne     fail0
        in      al, 0x91                        # no fixed disk controller
        test    al, 0x01
        jnz     fail0

        #
        # 2: the ROM at 0E0000
        #
        STEP    0x02
        mov     ax, 0xE000
        mov     es, ax
        cmp     word ptr es:[0], 0xA55A
        jne     fail
        cmp     byte ptr es:[1], 0xA5
        jne     fail

        #
        # 3: DMA page registers: bytes, and words that become two byte cycles
        #
        STEP    0x03
        mov     al, 0x5A
        out     0x84, al
        mov     al, 0xA5
        out     0x85, al
        in      al, 0x84
        cmp     al, 0x5A
        jne     fail1
        in      al, 0x85
        cmp     al, 0xA5
        jne     fail1
        in      ax, 0x84
        cmp     ax, 0xA55A
        jne     fail1
        mov     ax, 0x1357
        out     0x88, ax
        in      al, 0x89
        cmp     al, 0x13
        jne     fail1
        in      al, 0x88
        cmp     al, 0x57
        jne     fail1
        mov     ax, 0x2468              # odd port
        out     0x8D, ax
        in      ax, 0x8D
        cmp     ax, 0x2468
        jne     fail1
        jmp     step4
fail1:  jmp     fail

        #
        # 4: A20. The bench has pulled the 8042's pin low, so port 92h decides
        #
step4:  STEP    0x04
        mov     word ptr [0x0510], 0xBEEF
        mov     ax, 0xFFFF
        mov     es, ax
        cmp     word ptr es:[0x0520], 0xBEEF    # wraps to 000510
        jne     fail1
        in      al, 0x92
        or      al, 0x02
        out     0x92, al
        cmp     word ptr es:[0x0520], 0xFFFF    # 100510, nothing there
        jne     fail1
        in      al, 0x92
        and     al, 0x03
        cmp     al, 0x02
        jne     fail1

        #
        # 5: setup RAM and calendar. They start as set up: a good battery, no errors in
        # 0Eh, and the check code of the BIOS (2385) over 10h to 31h
        #
        STEP    0x05
        mov     al, 0x0D
        call    cmos_read
        cmp     al, 0x80
        jne     fail1
        mov     al, 0x0E
        call    cmos_read
        cmp     al, 0x00
        jne     fail1
        mov     al, 0x2E                # a diskette starts before the ROM
        call    cmos_read
        cmp     al, 0x01
        jne     fail1
        mov     al, 0x37
        call    cmos_read
        cmp     al, 0x19
        jne     fail1
        mov     dx, 0xFFFF
        xor     ax, ax
        mov     cl, 4
        mov     bl, 0x10
1:      mov     al, bl
        call    cmos_read
        xor     dh, al
        mov     al, dh
        rol     ax, cl
        xor     dx, ax
        rol     ax, 1
        xchg    dh, dl
        xor     dx, ax
        ror     ax, cl
        and     al, 0xE0
        xor     dx, ax
        ror     ax, 1
        xor     dh, al
        inc     bl
        cmp     bl, 0x32
        jne     1b
        mov     al, 0x32
        call    cmos_read
        cmp     al, dh
        jne     fail1
        mov     al, 0x33
        call    cmos_read
        cmp     al, dl
        jne     fail1

        mov     ax, 0x5A20
        call    cmos_write
        mov     ax, 0xC321
        call    cmos_write
        mov     al, 0x20
        call    cmos_read
        cmp     al, 0x5A
        jne     fail1
        mov     al, 0x21
        call    cmos_read
        cmp     al, 0xC3
        jne     fail1
        # The password area disappears once port 92h bit 3 is set
        mov     ax, 0x7738
        call    cmos_write
        mov     al, 0x38
        call    cmos_read
        cmp     al, 0x77
        jne     fail1
        in      al, 0x92
        or      al, 0x08
        out     0x92, al
        mov     al, 0x38
        call    cmos_read
        cmp     al, 0xFF
        jne     fail1
        mov     al, 0x20
        call    cmos_read
        cmp     al, 0x5A
        jne     fail1

        #
        # 6: interrupts. The timer comes through the first 8259A and the
        # clock/calendar through both
        #
        STEP    0x06
        mov     word ptr [TICKS], 0
        mov     word ptr [CLOCKS], 0
        mov     word ptr [NMIS], 0
        mov     word ptr [0x08*4], offset timer_int
        mov     word ptr [0x08*4+2], ROM_SEG
        mov     word ptr [0x70*4], offset clock_int
        mov     word ptr [0x70*4+2], ROM_SEG
        mov     word ptr [0x02*4], offset nmi_int
        mov     word ptr [0x02*4+2], ROM_SEG

        call    pic_init
        in      al, 0x21
        cmp     al, 0xFA
        jne     fail2
        in      al, 0xA1
        cmp     al, 0xFE
        jne     fail2

        mov     al, 0x30                # half a count, then the control word again:
        out     0x43, al                # the next byte is the low one, as in POST 47
        mov     al, 0x12
        out     0x40, al
        mov     al, 0x30
        out     0x43, al
        mov     al, 0x55
        out     0x40, al
        mov     al, 0xAA
        out     0x40, al
        mov     cx, 20
1:      loop    1b
        mov     al, 0x00
        out     0x43, al
        in      al, 0x40
        in      al, 0x40
        cmp     al, 0xAA
        jne     fail2

        mov     al, 3                   # past the end it goes on from FFFF, as POST 4C
        out     0x40, al                # needs, with the output high
        xor     al, al
        out     0x40, al
        mov     cx, 20
1:      loop    1b
        mov     al, 0x00
        out     0x43, al
        in      al, 0x40
        in      al, 0x40
        cmp     al, 0xFF
        jne     fail2
        mov     al, 0x0A                # the interrupt request is there
        out     0x20, al
        in      al, 0x20
        test    al, 0x01
        jz      fail2

        mov     al, 0x34                # timer 0, mode 2, every 200 periods
        out     0x43, al
        mov     al, 200
        out     0x40, al
        xor     al, al
        out     0x40, al
        sti
1:      hlt
        cmp     word ptr [TICKS], 5
        jb      1b

        mov     ax, 0x280A              # clock/calendar, 256 Hz. Its crystal runs fast in the
                                        # bench, so 1024 Hz would leave no time but for the handler
        call    cmos_write
        mov     ax, 0x420B
        call    cmos_write
        mov     al, 0x0C
        call    cmos_read
2:      hlt
        cmp     word ptr [CLOCKS], 3
        jb      2b

        # Ctrl+Alt+Del leaves the BIOS in the middle of the keyboard interrupt, with no end
        # of interrupt. The first command word has to clear that, or the keyboard is dead
        cli
        mov     word ptr [0x70*4], offset endless_int
        mov     al, 0x0C
        call    cmos_read
        mov     ax, [CLOCKS]
        sti
3:      hlt
        cmp     word ptr [CLOCKS], ax
        je      3b
        cli
        mov     al, 0x0B                # what is in service
        out     0x20, al
        out     0xA0, al
        in      al, 0x20
        cmp     al, 0x04
        jne     fail2
        in      al, 0xA0
        cmp     al, 0x01
        jne     fail2
        call    pic_init
        mov     al, 0x0B
        out     0x20, al
        out     0xA0, al
        in      al, 0x20
        cmp     al, 0x00
        jne     fail2
        in      al, 0xA0
        cmp     al, 0x00
        jne     fail2

        mov     ax, 0x020B
        call    cmos_write
        jmp     step7
fail2:  jmp     fail

        #
        # 7: timer 1 moves the refresh bit, and timer 2 counts behind its gate
        #
step7:  STEP    0x07
        mov     al, 0x54                # timer 1, mode 2, every 18 periods
        out     0x43, al
        mov     al, 18
        out     0x41, al
        mov     bx, 4                   # bit 4 has to change four times
        mov     cx, 2000
        in      al, 0x61
        and     al, 0x10
        mov     ah, al
1:      in      al, 0x61
        and     al, 0x10
        cmp     al, ah
        loope   1b
        je      fail2
        mov     ah, al
        dec     bx
        jnz     1b

        mov     al, 0xB0                # timer 2, mode 0: output rises at the end
        out     0x43, al
        mov     al, 0x40
        out     0x42, al
        xor     al, al
        out     0x42, al
        in      al, 0x61
        test    al, 0x20
        jnz     fail2
        mov     al, 0x01                # gate on
        out     0x61, al
        mov     cx, 2000
1:      in      al, 0x61
        test    al, 0x20
        loopz   1b
        jz      fail2
        mov     al, 0x00
        out     0x61, al

        #
        # 8: NMI from an adapter card. The bench pulls IO CH CK low when it sees a
        # write to port 2F0h
        #
        STEP    0x08
        mov     al, 0x0F                # bit 7 low lets NMI through
        out     0x70, al
        mov     dx, 0x2F0
        out     dx, al
        mov     cx, 100
1:      cmp     word ptr [NMIS], 1
        loopne  1b
        jne     fail2
        mov     al, 0x8F
        out     0x70, al

        #
        # 9: DMA. The bench is an adapter card. A write to port 2F1h starts channel 3
        # to memory, 2F2h channel 3 from memory, 2F3h channel 5 to memory. It sends
        # 40h, 41h... and wants the same back.
        #
        STEP    0x09
        mov     al, 0xC0                # channel 4: cascade
        out     0xD6, al
        xor     al, al
        out     0xD4, al

        mov     cx, 7
        mov     al, 0x47                # channel 3, single, to memory
        call    dma_3
        mov     dx, 0x2F1
        out     dx, al
        call    dma_wait
        mov     si, BUFFER
        mov     ah, 0x40
        mov     cx, 7
1:      lodsb
        cmp     al, ah
        jne     fail3
        inc     ah
        loop    1b

        mov     al, 0x4B                # and back
        call    dma_3
        mov     dx, 0x2F2
        out     dx, al
        call    dma_wait
        mov     dx, 0x2F4               # the card counts wrong bytes
        in      al, dx
        cmp     al, 0
        jne     fail3

        # Channel 5: words to 021000, so page 02 and word address 0800h
        mov     al, 0x45
        out     0xD6, al
        out     0xD8, al
        xor     al, al
        out     0xC4, al
        mov     al, 0x08
        out     0xC4, al
        mov     al, 0x02
        out     0x8B, al
        mov     al, 3
        out     0xC6, al
        xor     al, al
        out     0xC6, al
        mov     al, 0x01
        out     0xD4, al
        mov     dx, 0x2F3
        out     dx, al
        mov     cx, 2000
1:      in      al, 0xD0
        test    al, 0x02
        loopz   1b
        jz      fail3
        mov     ax, 0x2000
        mov     es, ax
        cmp     word ptr es:[0x1000], 0x4140
        jne     fail3
        cmp     word ptr es:[0x1006], 0x4746
        jne     fail3
        jmp     step10
fail3:  jmp     fail

        #
        # 10: protected mode, and out of it with a shutdown. The interrupt table is
        # empty, so the breakpoint cannot be delivered, nor can the faults after it
        #
step10: STEP    0x10
        mov     word ptr [RESUME], 0x1234
        lgdt    cs:[gdt_pointer]
        lidt    cs:[no_idt]
        mov     ax, 1
        lmsw    ax
        .byte   0xEA
        .word   offset protected, 0x08
protected:
        mov     ax, 0x10
        mov     es, ax                  # base 020000
        cmp     word ptr es:[0x1000], 0x4140
        jne     1f
        mov     ax, 0x18                # the ROM at FC0000, for DOS
        mov     es, ax
        cmp     word ptr es:[0], 0xC33C
        jne     1f
        int3
1:      jmp     1b                      # the bench stops waiting

after_shutdown:
        smsw    ax
        test    al, 1
        jnz     fail3

        #
        # 11: bit 0 of port 92h does not reset the CPU, as it does in a PS/2
        #
        STEP    0x11
        in      al, 0x92
        and     al, 0x0B
        cmp     al, 0x0A                # the shutdown reset only the CPU
        jne     fail3
        or      al, 0x01
        out     0x92, al
        mov     cx, 100
1:      loop    1b
        in      al, 0x92
        and     al, 0x0B
        cmp     al, 0x0A
        jne     fail3

        #
        # 12: the 8042: self test, keyboard, mouse and their interrupts
        #
        STEP    0x12
        mov     al, 0xAA
        call    kbc_command
        call    kbc_read
        cmp     al, 0x55
        jne     fail3
        mov     word ptr [KEY_COUNT], 0
        mov     word ptr [0x09*4], offset keyboard_int
        mov     word ptr [0x09*4+2], ROM_SEG
        mov     word ptr [0x74*4], offset mouse_int
        mov     word ptr [0x74*4+2], ROM_SEG
        mov     al, 0xF9                # keyboard and cascade
        out     0x21, al
        mov     al, 0xEF                # mouse
        out     0xA1, al
        mov     al, 0x60                # both on, with interrupts and translation
        call    kbc_command
        mov     al, 0x47
        call    kbc_data
        sti
        mov     al, 0xFF                # reset the keyboard: it answers FA AA
        call    kbc_data
        mov     bx, 2
        call    wait_keys
        cmp     word ptr [KEYS], 0xAAFA
        jne     fail4
        mov     al, 0xD4                # turn the mouse on: FA
        call    kbc_command
        mov     al, 0xF4
        call    kbc_data
        mov     bx, 3
        call    wait_keys
        cmp     byte ptr [KEYS+2], 0xFA
        jne     fail4
        cli
        jmp     step13
fail4:  jmp     fail

        #
        # 13: the 8042 gates A20 and resets the CPU
        #
step13: STEP    0x13
        in      al, 0x92
        and     al, 0xFC
        out     0x92, al
        mov     word ptr [0x0510], 0xBEEF
        mov     ax, 0xFFFF
        mov     es, ax
        cmp     word ptr es:[0x0520], 0xFFFF
        jne     fail4
        mov     al, 0xD1
        call    kbc_command
        mov     al, 0xDD
        call    kbc_data
        call    kbc_wait
        WAIT_CARD
        cmp     word ptr es:[0x0520], 0xBEEF
        jne     fail4
        mov     al, 0xD1
        call    kbc_command
        mov     al, 0xDF
        call    kbc_data
        call    kbc_wait
        WAIT_CARD
        cmp     word ptr es:[0x0520], 0xFFFF
        jne     fail4
        mov     word ptr [RESUME], 0x9ABC
        mov     al, 0xFE
        call    kbc_command
1:      jmp     1b

after_8042:
        in      al, 0x64                # the system flag is still what step 12 wrote
        test    al, 0x04
        jz      fail4

        #
        # 14: the serial port, in its loop and with its interrupt, and then to the bench,
        # which sends the byte back plus 1
        #
        STEP    0x14
        mov     dx, 0x3FF
        mov     al, 0x5A
        out     dx, al
        in      al, dx
        cmp     al, 0xFF                # off
        jne     fail5
        mov     dx, 0x102
        mov     al, 0x95                # on, and the parallel port at 3BCh
        call    setup_write
        mov     word ptr [0x0C*4], offset serial_int
        mov     word ptr [0x0C*4+2], ROM_SEG
        mov     word ptr [0x0F*4], offset printer_int
        mov     word ptr [0x0F*4+2], ROM_SEG
        mov     word ptr [SERIAL], 0
        mov     word ptr [PRINTER], 0
        mov     al, 0x6F                # serial and parallel
        out     0x21, al
        mov     dx, 0x3FB
        mov     al, 0x83
        out     dx, al
        mov     dx, 0x3F8
        mov     ax, 1                   # 115385 baud
        out     dx, ax                  # a word: both halves of the divisor
        mov     dx, 0x3FB
        mov     al, 0x03
        out     dx, al
        mov     dx, 0x3FC
        mov     al, 0x18                # loop, interrupt on
        out     dx, al
        mov     dx, 0x3F9
        mov     al, 0x01
        out     dx, al
        sti
        mov     dx, 0x3F8
        mov     al, 0xA7
        out     dx, al
        call    wait_serial
        cmp     al, 0xA7
        jne     fail5
        mov     dx, 0x3FC
        mov     al, 0x0B
        out     dx, al
        mov     dx, 0x3FE               # CTS, DSR and DCD are on
        in      al, dx
        and     al, 0xF0
        cmp     al, 0xB0
        jne     fail5
        mov     dx, 0x3F8
        mov     al, 0x41
        out     dx, al
        call    wait_serial
        cmp     al, 0x42
        jne     fail5
        jmp     step15
fail5:  jmp     fail

        #
        # 15: the parallel port, at each of its addresses. The bench is a printer that
        # answers a strobe, and that sends C6h when it may
        #
step15: STEP    0x15
        mov     bx, offset parallel_table
        mov     cx, 3
1:      mov     dx, 0x102
        mov     al, cs:[bx]             # with extended mode on
        call    setup_write
        mov     dx, cs:[bx+1]
        add     dx, 2
        mov     al, 0                   # drive the pins
        out     dx, al
        sub     dx, 2
        mov     al, 0x36
        out     dx, al
        in      al, dx
        cmp     al, 0x36
        jne     fail5
        inc     dx
        in      al, dx
        and     al, 0xF8
        cmp     al, 0x78                # busy, as nothing is in the connector
        jne     fail5
        inc     dx
        mov     al, 0x20                # read the pins
        out     dx, al
        sub     dx, 2
        in      al, dx
        cmp     al, 0xC6
        jne     fail5
        add     bx, 3
        loop    1b
        in      al, dx                  # and not at two addresses
        mov     dx, 0x3BC
        in      al, dx
        cmp     al, 0xFF
        jne     fail5
        mov     dx, 0x27A
        mov     al, 0x11                # interrupt on, strobe
        out     dx, al
        mov     al, 0x10
        out     dx, al
        sub     cx, cx
1:      cmp     word ptr [PRINTER], 1
        loopne  1b
        jne     fail5
        cli

        #
        # 16: the video: on, off, on, asleep, its memory by bytes and words, and that it is 8
        # bits wide. The bench looks for the syncs
        #
        STEP    0x16
        mov     ax, 0xA000
        mov     es, ax
        mov     dx, 0x3CC
        in      al, dx
        cmp     al, 0x00                # a reset leaves it on
        jne     fail6
        mov     dx, 0x3C3
        mov     al, 0
        out     dx, al
        mov     dx, 0x3CC
        in      al, dx
        cmp     al, 0xFF                # not enabled
        jne     fail6
        mov     dx, 0x3C3
        mov     al, 1
        out     dx, al
        mov     al, 0x80                # setup of the VGA only
        out     0x94, al
        mov     dx, 0x102
        in      al, dx
        cmp     al, 0x01
        jne     fail6
        mov     al, 0xA0
        out     0x94, al
        mov     dx, 0x3C2
        mov     al, 0x67
        out     dx, al
        mov     dx, 0x3C4
        mov     ax, 0x0300
        out     dx, ax
        mov     ax, 0x0F02
        out     dx, ax
        mov     ax, 0x0604
        out     dx, ax
        mov     dx, 0x3CE
        mov     ax, 0x0506
        out     dx, ax
        mov     ax, 0xFF08
        out     dx, ax
        mov     word ptr es:[0], 0x1234
        mov     word ptr es:[0xFFFE], 0x5678
        mov     byte ptr es:[1], 0x9A
        cmp     word ptr es:[0], 0x9A34
        jne     fail6
        cmp     word ptr es:[0xFFFE], 0x5678
        jne     fail6
        mov     dx, 0x3C8               # one color of the DAC
        mov     al, 0x40
        out     dx, al
        inc     dx
        mov     al, 0x15
        out     dx, al
        mov     al, 0x2A
        out     dx, al
        mov     al, 0x3F
        out     dx, al
        mov     dx, 0x3C7
        mov     al, 0x40
        out     dx, al
        mov     dx, 0x3C9
        in      al, dx
        in      al, dx
        cmp     al, 0x2A
        jne     fail6
        mov     dx, 0x3D4               # syncs like those of 80 x 25 text
        mov     si, offset crtc_table
        mov     cx, 25
        sub     ax, ax
1:      mov     ah, cs:[si]
        inc     si
        out     dx, ax
        inc     al
        loop    1b
        jmp     step17
fail6:  jmp     fail

        #
        # 17: the diskette: reset, recalibrate, and the first sector over DMA into RAM and
        # into the video memory
        #
step17: STEP    0x17
        mov     word ptr [0x0E*4], offset diskette_int
        mov     word ptr [0x0E*4+2], ROM_SEG
        mov     word ptr [DISKETTE], 0
        mov     al, 0xBF
        out     0x21, al
        sti
        mov     dx, 0x3F2
        mov     al, 0x18
        out     dx, al
        mov     al, 0x1C
        out     dx, al
        call    wait_diskette
        mov     al, 0x08                # sense interrupt status
        call    fdc_write
        call    fdc_read
        cmp     al, 0xC0
        jne     fail6
        call    fdc_read
        mov     dx, 0x3F7
        mov     al, 0
        out     dx, al
1:      in      al, dx                  # until the SD card is there: steps clear the change
        test    al, 0x80
        jnz     2f
        mov     al, 0x0F
        call    fdc_write
        mov     al, 0
        call    fdc_write
        mov     al, 1
        call    fdc_write
        call    wait_diskette
        mov     al, 0x08
        call    fdc_write
        call    fdc_read
        call    fdc_read
        mov     al, 0x07
        call    fdc_write
        mov     al, 0
        call    fdc_write
        call    wait_diskette
        mov     al, 0x08
        call    fdc_write
        call    fdc_read
        call    fdc_read
        mov     dx, 0x3F7
        jmp     1b
2:      sub     bl, bl                  # page 0
        mov     bp, SECTOR
        call    read_sector
        mov     si, SECTOR
        call    sector_sum
        mov     bx, ax
        cmp     ax, 0
        je      fail7
        push    bx
        mov     bl, 0x0A                # page A, the video memory
        mov     bp, 0x4000
        call    read_sector
        mov     ax, 0xA000
        mov     ds, ax
        mov     si, 0x4000
        call    sector_sum
        sub     bx, bx
        mov     ds, bx
        pop     bx
        cmp     ax, bx
        jne     fail7
        cli
        jmp     done
fail7:  jmp     fail

done:   STEP    0xAA
        hlt
        jmp     fail4


        # The first sector of drive A to BP in page BL
read_sector:
        mov     al, 0x46
        out     0x0B, al
        out     0x0C, al
        mov     ax, bp
        out     0x04, al
        mov     al, ah
        out     0x04, al
        mov     al, bl
        out     0x81, al
        mov     al, 0xFF
        out     0x05, al
        mov     al, 0x01
        out     0x05, al
        mov     al, 0x02
        out     0x0A, al
        mov     si, offset read_command
        mov     cx, 9
1:      mov     al, cs:[si]
        inc     si
        call    fdc_write
        loop    1b
        call    wait_diskette
        call    fdc_read
        mov     ah, al
        mov     cx, 6
1:      call    fdc_read
        loop    1b
        cmp     ah, 0
        jne     fail7
        ret

        # Of the 512 bytes at DS:SI, in AX, with the place of each byte in it
sector_sum:
        sub     ax, ax
        mov     cx, 512
1:      rol     ax, 1
        add     al, [si]
        inc     si
        loop    1b
        ret

wait_diskette:
        push    cx
        sub     cx, cx
1:      cmp     word ptr ss:[DISKETTE], 0
        loope   1b
        je      fail7
        mov     word ptr ss:[DISKETTE], 0
        pop     cx
        ret

fdc_write:
        push    dx
        push    ax
        mov     dx, 0x3F4
1:      in      al, dx
        and     al, 0xC0
        cmp     al, 0x80
        jne     1b
        pop     ax
        inc     dx
        out     dx, al
        pop     dx
        ret

fdc_read:
        push    dx
        mov     dx, 0x3F4
1:      in      al, dx
        and     al, 0xC0
        cmp     al, 0xC0
        jne     1b
        inc     dx
        in      al, dx
        pop     dx
        ret

diskette_int:
        push    ax
        inc     word ptr ss:[DISKETTE]
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret

read_command:
        .byte   0xE6, 0, 0, 0, 1, 2, 18, 0x1B, 0xFF

crtc_table:
        .byte   0x5F, 0x4F, 0x50, 0x82, 0x55, 0x81, 0xBF, 0x1F, 0x00, 0x4F, 0x0D, 0x0E, 0x00
        .byte   0x00, 0x00, 0x00, 0x9C, 0x0E, 0x8F, 0x28, 0x1F, 0x96, 0xB9, 0xA3, 0xFF

        # AL to the setup register DX
setup_write:
        push    ax
        mov     al, 0x20
        out     0x94, al
        pop     ax
        out     dx, al
        push    ax
        mov     al, 0xA0
        out     0x94, al
        pop     ax
        ret

kbc_command:
        call    kbc_wait
        out     0x64, al
        ret

kbc_data:
        call    kbc_wait
        out     0x60, al
        ret

kbc_wait:
        push    ax
1:      in      al, 0x64
        test    al, 0x02
        jnz     1b
        pop     ax
        ret

kbc_read:
        in      al, 0x64
        test    al, 0x01
        jz      kbc_read
        in      al, 0x60
        ret

        # Until BX bytes have come
wait_keys:
        sub     cx, cx
1:      cmp     word ptr [KEY_COUNT], bx
        jae     2f
        loop    1b
        jmp     fail
2:      ret

        # The next byte of the serial port in AL
wait_serial:
        sub     cx, cx
1:      cmp     byte ptr [SERIAL+1], 0
        loope   1b
        je      1f
        mov     al, [SERIAL]
        mov     byte ptr [SERIAL+1], 0
        ret
1:      jmp     fail

serial_int:
        push    ax
        push    dx
        mov     dx, 0x3F8
        in      al, dx
        mov     ah, 1
        mov     ss:[SERIAL], ax
        mov     al, 0x20
        out     0x20, al
        pop     dx
        pop     ax
        iret

endless_int:                            # no end of interrupt
        inc     word ptr ss:[CLOCKS]
        iret

printer_int:
        push    ax
        inc     word ptr ss:[PRINTER]
        mov     al, 0x20
        out     0x20, al
        pop     ax
        iret

parallel_table:                         # 102h, and the address that it gives
        .byte   0x15
        .word   0x3BC
        .byte   0x35
        .word   0x378
        .byte   0x55
        .word   0x278

pic_init:
        mov     al, 0x11
        out     0x20, al
        out     0xA0, al
        mov     al, 0x08
        out     0x21, al
        mov     al, 0x70
        out     0xA1, al
        mov     al, 0x04
        out     0x21, al
        mov     al, 0x02
        out     0xA1, al
        mov     al, 0x01
        out     0x21, al
        out     0xA1, al
        mov     al, 0xFA                # timer and cascade
        out     0x21, al
        mov     al, 0xFE                # clock/calendar
        out     0xA1, al
        ret

mouse_int:
        push    ax
        mov     al, 0x20
        out     0xA0, al
        jmp     1f
keyboard_int:
        push    ax
1:      push    bx
        in      al, 0x60
        mov     bx, ss:[KEY_COUNT]
        and     bx, 3
        mov     ss:[KEYS+bx], al
        inc     word ptr ss:[KEY_COUNT]
        mov     al, 0x20
        out     0x20, al
        pop     bx
        pop     ax
        iret


        # AH = value, AL = address. NMI stays masked
cmos_write:
        or      al, 0x80
        out     0x70, al
        WAIT_CARD
        mov     al, ah
        out     0x71, al
        ret

cmos_read:
        or      al, 0x80
        out     0x70, al
        WAIT_CARD
        in      al, 0x71
        ret

        # AL = mode of channel 3, CX = bytes
dma_3:  out     0x0B, al
        out     0x0C, al
        mov     al, BUFFER & 0xFF
        out     0x06, al
        mov     al, BUFFER >> 8
        out     0x06, al
        xor     al, al
        out     0x82, al
        mov     al, 7 - 1
        out     0x07, al
        xor     al, al
        out     0x07, al
        mov     al, 0x03
        out     0x0A, al
        ret

dma_wait:
        mov     cx, 2000
1:      in      al, 0x08
        test    al, 0x08
        loopz   1b
        jz      1f
        ret
1:      jmp     fail

timer_int:
        push    ax
        inc     word ptr cs:[0]         # no effect, this is ROM
        push    ds
        xor     ax, ax
        mov     ds, ax
        inc     word ptr [TICKS]
        mov     al, 0x20
        out     0x20, al
        pop     ds
        pop     ax
        iret

clock_int:
        push    ax
        inc     word ptr ss:[CLOCKS]
        mov     al, 0x0C
        call    cmos_read
        mov     al, 0x20
        out     0xA0, al
        out     0x20, al
        pop     ax
        iret

nmi_int:
        push    ax
        inc     word ptr ss:[NMIS]
        mov     al, 0x08                # clears the channel check
        out     0x61, al
        pop     ax
        iret

        .balign 8
gdt:    .word   0, 0, 0, 0
        .word   0xFFFF, 0x0000, 0x9B0F, 0       # 08: code, 0F0000
        .word   0xFFFF, 0x0000, 0x9302, 0       # 10: data, 020000
        .word   0xFFFF, 0x0000, 0x93FC, 0       # 18: data, FC0000
gdt_pointer:
        .word   31, offset gdt, 0xFF0F
no_idt: .word   0, 0, 0xFF00

        .org    0xFFF0
        .byte   0xEA                    # jmp F000:start
        .word   offset start, ROM_SEG
        .org    0x10000
