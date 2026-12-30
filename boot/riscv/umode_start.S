/* DitOS / boot/riscv/umode_start.S
 * Real bare-metal RV32 U-mode privilege separation & ecall syscall isolation.
 * Zero Linux, zero libc, zero external OS.
 *
 * 1. Configures M-mode trap handler (mtvec) handling U-mode ecall (mcause=8),
 *    access faults (mcause=1,5,7), page faults (mcause=12,13,15), and illegal
 *    instructions (mcause=2).
 * 2. Configures RV32 PMP (pmpaddr0=0xFFFFFFFF, pmpcfg0=0x1F, NAPOT RWX) required
 *    by QEMU virt before dropping from M-mode to U-mode (mstatus.MPP=0, mret).
 * 3. In hardware U-mode:
 *    - SYS_PING (a7=1): allowed by pure-Dit dit_f5(1, 0)==1 -> returns a0=42
 *    - Kernel-only syscall (a7=120): blocked by dit_f5(120, 0)==0 -> returns a0=-1
 *    - SYS_EXIT (a7=93, a0=0): prints UMODE_ISOLATION_VERIFIED and halts cleanly
 */
.section .text.boot
.global _start

.equ UART_BASE,          0x10000000

/* Syscall numbers */
.equ SYS_PING,           1
.equ SYS_KERNEL_ONLY,    120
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

    /* Install M-mode direct trap vector */
    la t0, trap_vector
    csrw mtvec, t0

    /* Configure PMP region 0: NAPOT RWX over entire 32-bit address space */
    li t0, 0xFFFFFFFF
    csrw pmpaddr0, t0
    li t0, PMP_NAPOT_RWX
    csrw pmpcfg0, t0

    la a0, msg_pmp_ok
    call uart_puts

    /* Save kernel stack top in mscratch; switch sp to dedicated U-mode stack */
    la t0, _stack_top
    csrw mscratch, t0
    la sp, user_stack_top

    /* Drop from M-mode to U-mode: mstatus.MPP = 00, mepc = user_entry, mret */
    li t0, MSTATUS_MPP_MASK
    csrc mstatus, t0
    la t0, user_entry
    csrw mepc, t0

    la a0, msg_drop_u
    call uart_puts

    mret

/* --- Hardware U-mode Entry --- */
.align 4
user_entry:
    /* 1. Allowed syscall: SYS_PING (a7=1) must return a0=42 */
    li a0, 0
    li a7, SYS_PING
    ecall
    li t0, 42
    bne a0, t0, user_fail_ping

    /* 2. Blocked kernel-only syscall (a7=120) must return a0=-1 */
    li a0, 0
    li a7, SYS_KERNEL_ONLY
    ecall
    li t0, -1
    bne a0, t0, user_fail_deny

    /* 3. Clean exit syscall: SYS_EXIT (a7=93, a0=0) */
    li a0, 0
    li a7, SYS_EXIT
    ecall

user_spin:
    j user_spin

user_fail_ping:
    li a0, 1
    li a7, SYS_EXIT
    ecall
    j user_spin

user_fail_deny:
    li a0, 2
    li a7, SYS_EXIT
    ecall
    j user_spin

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

    /* Fault / unexpected trap handling */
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

    /* Validate syscall ID against pure-Dit os_mmu_hw.dt: dit_f5(a7, ring=0) */
    lw a0, 28(sp)          /* syscall_id = saved a7 */
    li a1, 0               /* ring_mode = 0 (user) */
    call dit_f5            /* returns 1 if allowed, 0 if blocked */
    beqz a0, syscall_deny

    lw t0, 28(sp)          /* reload syscall_id */
    li t1, SYS_PING
    beq t0, t1, do_sys_ping

    li t1, SYS_EXIT
    beq t0, t1, do_sys_exit

syscall_deny:
    la a0, msg_sys_deny
    call uart_puts
    li t0, -1
    sw t0, 0(sp)           /* return a0 = -1 (DENY) to U-mode */
    j trap_return

do_sys_ping:
    la a0, msg_sys_ping
    call uart_puts
    li t0, 42
    sw t0, 0(sp)           /* return a0 = 42 to U-mode */
    j trap_return

do_sys_exit:
    lw t0, 0(sp)           /* U-mode exit status in saved a0 */
    bnez t0, exit_fail
    la a0, msg_verified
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
msg_boot:       .asciz "DitOS U-mode Isolation RV32: booting in M-mode...\r\n"
msg_pmp_ok:     .asciz "[ok] mtvec installed, PMP0 NAPOT RWX configured (0xFFFFFFFF / 0x1F)\r\n"
msg_drop_u:     .asciz "[ok] Dropping to U-mode (mstatus.MPP=0, mret -> user_entry)\r\n"
msg_sys_ping:   .asciz "[ok] mcause=8 U-mode ecall a7=1 (SYS_PING) -> dit_f5=1 -> return a0=42\r\n"
msg_sys_deny:   .asciz "[ok] mcause=8 U-mode ecall a7=120 (blocked) -> dit_f5=0 -> return a0=-1\r\n"
msg_verified:   .asciz "UMODE_ISOLATION_VERIFIED\r\n"
msg_exit_fail:  .asciz "[FAIL] U-mode syscall check returned unexpected value\r\n"
msg_trap_fault: .asciz "[FAIL] unexpected access/page/illegal fault trap\r\n"
msg_trap_other: .asciz "[FAIL] unexpected trap mcause\r\n"
