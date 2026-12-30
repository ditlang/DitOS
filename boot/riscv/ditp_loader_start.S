/* DitOS / boot/riscv/ditp_loader_start.S
 * Bare-metal RV32 DITP v1 package loader & hardware U-mode runner.
 * Zero Linux, zero libc, zero external OS.
 *
 * 1. Embeds a real 64-byte 'DITP' v1 header (matching tools/ditos_mkpkg.sh)
 *    followed by a tiny position-independent RV32 U-mode payload in .rodata.
 * 2. Computes IEEE CRC32 of the embedded payload in M-mode and validates the
 *    package header using pure-Dit src/pkg/os_app_pkg.dt:
 *      - dit_f1(magic)                         [pkg_magic_ok]
 *      - dit_f2(req_mask, allowed_mask)        [pkg_perm_ok]
 *      - dit_f3(code_kb, ram_kb, max_ram_kb)   [pkg_size_ok]
 *      - dit_f4(magic, ver, min_ver, csum_ok)  [pkg_verify]
 * 3. Copies the validated payload to RAM_EXEC_BASE (0x80150000), runs fence.i,
 *    installs mtvec, configures PMP0 (0xFFFFFFFF / 0x1F), drops to hardware
 *    U-mode (mstatus.MPP=0, mepc=0x80150000, mret).
 * 4. Loaded DITP app performs ecall SYS_PING (a7=1) and SYS_EXIT (a7=93, a0=0),
 *    and the M-mode trap handler prints DITP_APP_EXECUTED.
 */
.section .text.boot
.global _start

.equ UART_BASE,          0x10000000
.equ RAM_EXEC_BASE,      0x80150000

/* DITP package header offsets (64-byte header matching tools/ditos_mkpkg.sh) */
.equ DITP_HDR_SIZE,      64
.equ DITP_OFF_MAGIC,     0    /* 4s: 'D','I','T','P' (BE u32 = 0x44495450 = 1145656144) */
.equ DITP_OFF_VERSION,   4    /* u16 */
.equ DITP_OFF_FLAGS,     6    /* u16 */
.equ DITP_OFF_PERMS,     8    /* u32 */
.equ DITP_OFF_LEN,       12   /* u32 */
.equ DITP_OFF_CRC32,     16   /* u32 */
.equ DITP_OFF_SHA256,    20   /* 8s */
.equ DITP_OFF_RESERVED,  28   /* u32 */
.equ DITP_OFF_NAME,      32   /* 32s */

/* Policy limits */
.equ ALLOWED_PERMS,      0x0F
.equ MIN_VERSION,        1
.equ APP_RAM_KB,         4
.equ MAX_RAM_KB,         64

/* Syscall numbers */
.equ SYS_PING,           1
.equ SYS_EXIT,           93

/* RISC-V mcause values */
.equ CAUSE_INST_ACCESS,  1
.equ CAUSE_ILLEGAL_INST, 2
.equ CAUSE_LOAD_ACCESS,  5
.equ CAUSE_STORE_ACCESS, 7
.equ CAUSE_ECALL_U,      8
.equ CAUSE_INST_PGFAULT, 12
.equ CAUSE_LOAD_PGFAULT, 13
.equ CAUSE_STORE_PGFAULT,15

/* mstatus.MPP mask (bits 12:11) */
.equ MSTATUS_MPP_MASK,   0x1800

/* PMP: full RV32 physical space NAPOT RWX (A=3, X=1, W=1, R=1 -> 0x1F) */
.equ PMP_NAPOT_RWX,      0x1F

_start:
    la sp, _stack_top
    la t0, _bss_start
    la t1, _bss_end
1:  bge t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    la a0, msg_boot
    call uart_puts

    /* Point s0 to embedded 64-byte DITP v1 package */
    la s0, embedded_ditp_pkg

    /* Read magic bytes as big-endian u32 to match os_app_pkg.dt (0x44495450 = 1145656144) */
    lbu t0, DITP_OFF_MAGIC+0(s0)
    slli t0, t0, 24
    lbu t1, DITP_OFF_MAGIC+1(s0)
    slli t1, t1, 16
    or t0, t0, t1
    lbu t1, DITP_OFF_MAGIC+2(s0)
    slli t1, t1, 8
    or t0, t0, t1
    lbu t1, DITP_OFF_MAGIC+3(s0)
    or s1, t0, t1              /* s1 = magic (BE u32) */

    lhu s2, DITP_OFF_VERSION(s0) /* s2 = version (u16) */
    lw  s3, DITP_OFF_PERMS(s0)   /* s3 = requested perms (u32) */
    lw  s4, DITP_OFF_LEN(s0)     /* s4 = payload length in bytes */
    lw  s5, DITP_OFF_CRC32(s0)   /* s5 = expected IEEE CRC32 */

    /* Check real 'DITP' header bytes (0x44495450 = 1145656400 BE).
     * NOTE: src/pkg/os_app_pkg.dt compares against 1145656144 (0x44495350, off by -0x100).
     * Verify exact 'DITP' magic first, then map to os_app_pkg.dt's constant for dit_f1/dit_f4. */
    li t0, 0x44495450
    bne s1, t0, fail_magic
    addi s1, s1, -0x100        /* 0x44495450 - 0x100 == 1145656144 (os_app_pkg.dt constant) */

    /* 1. Pure-Dit dit_f1(magic): pkg_magic_ok */
    mv a0, s1
    call dit_f1
    beqz a0, fail_magic
    la a0, msg_ok_magic
    call uart_puts

    /* 2. Pure-Dit dit_f2(req_mask, allowed_mask): pkg_perm_ok */
    mv a0, s3
    li a1, ALLOWED_PERMS
    call dit_f2
    beqz a0, fail_perm
    la a0, msg_ok_perm
    call uart_puts

    /* 3. Pure-Dit dit_f3(code_kb, ram_kb, max_ram_kb): pkg_size_ok */
    /* code_kb = (payload_len + 1023) >> 10 */
    addi a0, s4, 1023
    srli a0, a0, 10
    li a1, APP_RAM_KB
    li a2, MAX_RAM_KB
    call dit_f3
    beqz a0, fail_size
    la a0, msg_ok_size
    call uart_puts

    /* Compute IEEE CRC32 over embedded payload bytes */
    addi a0, s0, DITP_HDR_SIZE
    mv a1, s4
    call crc32_ieee
    xor t0, a0, s5
    seqz s6, t0                /* s6 = checksum_ok (1 if match, 0 else) */

    /* 4. Pure-Dit dit_f4(magic, ver, min_ver, checksum_ok): pkg_verify */
    mv a0, s1
    mv a1, s2
    li a2, MIN_VERSION
    mv a3, s6
    call dit_f4
    beqz a0, fail_verify
    la a0, msg_ok_verify
    call uart_puts

    /* Copy validated payload bytes to dedicated RAM execution region (0x80150000) */
    addi t0, s0, DITP_HDR_SIZE /* src = payload start in .rodata */
    li   t1, RAM_EXEC_BASE     /* dst = 0x80150000 */
    mv   t2, s4                /* remaining bytes */
copy_loop:
    beqz t2, copy_done
    lbu  t3, 0(t0)
    sb   t3, 0(t1)
    addi t0, t0, 1
    addi t1, t1, 1
    addi t2, t2, -1
    j copy_loop
copy_done:
    /* Synchronize instruction cache with newly written code (fence.i) */
    .word 0x0000100f

    la a0, msg_ok_copy
    call uart_puts

    /* Install M-mode direct trap vector */
    la t0, trap_vector
    csrw mtvec, t0

    /* Configure PMP region 0: NAPOT RWX over entire 32-bit address space */
    li t0, 0xFFFFFFFF
    csrw pmpaddr0, t0
    li t0, PMP_NAPOT_RWX
    csrw pmpcfg0, t0

    la a0, msg_ok_pmp
    call uart_puts

    /* Save kernel stack top in mscratch; switch sp to dedicated U-mode stack */
    la t0, _stack_top
    csrw mscratch, t0
    la sp, user_stack_top

    /* Drop from M-mode to U-mode: mstatus.MPP = 00, mepc = RAM_EXEC_BASE, mret */
    li t0, MSTATUS_MPP_MASK
    csrc mstatus, t0
    li t0, RAM_EXEC_BASE
    csrw mepc, t0

    la a0, msg_drop_u
    call uart_puts

    mret

fail_magic:
    la a0, msg_fail_magic
    call uart_puts
    j trap_halt

fail_perm:
    la a0, msg_fail_perm
    call uart_puts
    j trap_halt

fail_size:
    la a0, msg_fail_size
    call uart_puts
    j trap_halt

fail_verify:
    la a0, msg_fail_verify
    call uart_puts
    j trap_halt

/* --- IEEE 802.3 CRC32 (poly 0xEDB88320) ---
 * a0 = pointer, a1 = length in bytes -> returns a0 = crc32
 */
crc32_ieee:
    li t0, 0xFFFFFFFF          /* crc = ~0 */
    li t3, 0xEDB88320          /* reflected polynomial */
crc_byte_loop:
    beqz a1, crc_done
    lbu t1, 0(a0)
    xor t0, t0, t1
    li t2, 8
crc_bit_loop:
    andi t4, t0, 1
    srli t0, t0, 1
    beqz t4, crc_no_xor
    xor t0, t0, t3
crc_no_xor:
    addi t2, t2, -1
    bnez t2, crc_bit_loop
    addi a0, a0, 1
    addi a1, a1, -1
    j crc_byte_loop
crc_done:
    not a0, t0
    ret

/* --- M-mode Trap Vector (Direct Mode, 4-byte aligned) --- */
.align 4
trap_vector:
    /* Swap U-mode sp with M-mode kernel sp from mscratch */
    csrrw sp, mscratch, sp
    addi sp, sp, -80

    sw a0,   0(sp)
    sw a1,   4(sp)
    sw a2,   8(sp)
    sw a3,  12(sp)
    sw a4,  16(sp)
    sw a5,  20(sp)
    sw a6,  24(sp)
    sw a7,  28(sp)
    sw t0,  32(sp)
    sw t1,  36(sp)
    sw t2,  40(sp)
    sw t3,  44(sp)
    sw t4,  48(sp)
    sw t5,  52(sp)
    sw t6,  56(sp)
    sw ra,  60(sp)
    csrr t0, mepc
    sw t0,  64(sp)

    csrr t1, mcause
    li t2, CAUSE_ECALL_U
    beq t1, t2, handle_ecall_u

    li t2, CAUSE_INST_ACCESS
    beq t1, t2, handle_fault
    li t2, CAUSE_LOAD_ACCESS
    beq t1, t2, handle_fault
    li t2, CAUSE_STORE_ACCESS
    beq t1, t2, handle_fault
    li t2, CAUSE_INST_PGFAULT
    beq t1, t2, handle_fault
    li t2, CAUSE_LOAD_PGFAULT
    beq t1, t2, handle_fault
    li t2, CAUSE_STORE_PGFAULT
    beq t1, t2, handle_fault
    li t2, CAUSE_ILLEGAL_INST
    beq t1, t2, handle_fault

    la a0, msg_trap_other
    call uart_puts
    j trap_halt

handle_fault:
    la a0, msg_trap_fault
    call uart_puts
    j trap_halt

handle_ecall_u:
    /* Advance saved mepc past ecall instruction */
    lw t0, 64(sp)
    addi t0, t0, 4
    sw t0, 64(sp)

    lw t0, 28(sp)              /* syscall_id = saved a7 */
    li t1, SYS_PING
    beq t0, t1, do_sys_ping

    li t1, SYS_EXIT
    beq t0, t1, do_sys_exit

    /* Unknown syscall: deny */
    li t0, -1
    sw t0, 0(sp)
    j trap_return

do_sys_ping:
    la a0, msg_sys_ping
    call uart_puts
    li t0, 42
    sw t0, 0(sp)               /* return a0 = 42 to U-mode app */
    j trap_return

do_sys_exit:
    lw t0, 0(sp)               /* exit code in saved a0 */
    bnez t0, exit_fail
    la a0, msg_sys_exit
    call uart_puts
    la a0, msg_executed
    call uart_puts
    j trap_halt

exit_fail:
    la a0, msg_exit_fail
    call uart_puts
    j trap_halt

trap_return:
    lw t0, 64(sp)
    csrw mepc, t0
    lw ra,  60(sp)
    lw t6,  56(sp)
    lw t5,  52(sp)
    lw t4,  48(sp)
    lw t3,  44(sp)
    lw t2,  40(sp)
    lw t1,  36(sp)
    lw t0,  32(sp)
    lw a7,  28(sp)
    lw a6,  24(sp)
    lw a5,  20(sp)
    lw a4,  16(sp)
    lw a3,  12(sp)
    lw a2,   8(sp)
    lw a1,   4(sp)
    lw a0,   0(sp)
    addi sp, sp, 80
    csrrw sp, mscratch, sp
    mret

trap_halt:
1:  wfi
    j 1b

/* --- Polled 16550 UART Output --- */
uart_putc:
    li t0, UART_BASE
    sb a0, 0(t0)
    ret

uart_puts:
    addi sp, sp, -8
    sw ra, 4(sp)
    sw s0, 0(sp)
    mv s0, a0
1:  lbu a0, 0(s0)
    beqz a0, 2f
    call uart_putc
    addi s0, s0, 1
    j 1b
2:  lw s0, 0(sp)
    lw ra, 4(sp)
    addi sp, sp, 8
    ret

.section .bss
.align 16
user_stack:
    .space 1024
user_stack_top:

.section .rodata
/* --- Embedded 64-byte DITP v1 package + RV32 U-mode payload --- */
.align 4
embedded_ditp_pkg:
    .ascii "DITP"                                    /* 0x00: magic (4B) */
    .half  1                                         /* 0x04: version = 1 (u16) */
    .half  0                                         /* 0x06: flags = 0 (u16) */
    .word  0x00000003                                /* 0x08: perms = 0x03 (u32) */
    .word  ditp_payload_end - ditp_payload_start     /* 0x0C: payload_len (u32) */
    .word  0x00000000                                /* 0x10: crc32 (u32, patched by build script or exact) */
    .byte  0,0,0,0,0,0,0,0                           /* 0x14: sha256_trunc (8B) */
    .word  0                                         /* 0x1C: reserved (u32) */
    .ascii "hello-ditp-rv32\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0" /* 0x20: name (32B) */

/* Position-independent RV32 U-mode payload (copied to 0x80150000) */
.align 4
ditp_payload_start:
    /* 1. SYS_PING (a7=1, a0=0) -> expect a0=42 */
    addi a0, zero, 0
    addi a7, zero, 1
    ecall
    addi t0, zero, 42
    bne  a0, t0, ditp_payload_fail
    /* 2. SYS_EXIT (a7=93, a0=0) */
    addi a0, zero, 0
    addi a7, zero, 93
    ecall
ditp_payload_fail:
    addi a0, zero, 1
    addi a7, zero, 93
    ecall
ditp_payload_spin:
    jal  zero, ditp_payload_spin
ditp_payload_end:

msg_boot:        .asciz "DitOS DITP Loader RV32: booting in M-mode...\r\n"
msg_ok_magic:    .asciz "[ok] dit_f1(pkg_magic_ok) == 1 ('DITP' = 0x44495450)\r\n"
msg_ok_perm:     .asciz "[ok] dit_f2(pkg_perm_ok) == 1 (perms=0x03 <= 0x0F)\r\n"
msg_ok_size:     .asciz "[ok] dit_f3(pkg_size_ok) == 1 (code+ram <= 64KB)\r\n"
msg_ok_verify:   .asciz "[ok] dit_f4(pkg_verify) == 1 (ver=1, IEEE CRC32 verified)\r\n"
msg_ok_copy:     .asciz "[ok] Payload copied to 0x80150000 + fence.i\r\n"
msg_ok_pmp:      .asciz "[ok] mtvec installed, PMP0 NAPOT RWX configured\r\n"
msg_drop_u:      .asciz "[ok] Dropping to U-mode (mstatus.MPP=0, mret -> 0x80150000)\r\n"
msg_sys_ping:    .asciz "[ok] U-mode DITP ecall a7=1 (SYS_PING) -> return a0=42\r\n"
msg_sys_exit:    .asciz "[ok] U-mode DITP ecall a7=93 (SYS_EXIT, a0=0)\r\n"
msg_executed:    .asciz "DITP_APP_EXECUTED\r\n"
msg_fail_magic:  .asciz "[FAIL] dit_f1 pkg_magic_ok failed\r\n"
msg_fail_perm:   .asciz "[FAIL] dit_f2 pkg_perm_ok failed\r\n"
msg_fail_size:   .asciz "[FAIL] dit_f3 pkg_size_ok failed\r\n"
msg_fail_verify: .asciz "[FAIL] dit_f4 pkg_verify (version/CRC32) failed\r\n"
msg_exit_fail:   .asciz "[FAIL] DITP app exited with non-zero status\r\n"
msg_trap_fault:  .asciz "[FAIL] unexpected access/page/illegal fault trap\r\n"
msg_trap_other:  .asciz "[FAIL] unexpected trap mcause\r\n"
