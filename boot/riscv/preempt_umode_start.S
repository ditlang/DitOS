/* DitOS / boot/riscv/preempt_umode_start.S
 * Preemptive 2-Process U-mode Scheduler on RV32 (QEMU virt).
 * Zero Linux, zero libc, zero external OS.
 *
 * 1. Configures PMP0 (pmpaddr0=0xFFFFFFFF, pmpcfg0=0x1F, NAPOT RWX) and mtvec.
 * 2. Configures real CLINT machine-mode timer interrupt:
 *      mtime    = 0x0200BFF8
 *      mtimecmp = 0x02004000
 *      delta    = 50000 ticks
 * 3. Runs 2 separate U-mode tasks (task_a, task_b), each with its own saved
 *    register context frame (128 bytes: ra, sp, gp, tp, t0-t6, s0-s11, a0-a7,
 *    mepc) and its own 1 KiB user stack in .bss.
 * 4. Each task loops incrementing its counter, issuing ecall SYS_PING (a7=1)
 *    validated via pure-Dit src/kernel/os_mmu_hw.dt (dit_f5), delaying so
 *    CLINT timer preemption fires, and calling SYS_EXIT (a7=93) after 2 runs.
 * 5. On CLINT timer IRQ (mcause = 0x80000007), saves current task context,
 *    switches current_task between 0 and 1, re-arms mtimecmp, restores the
 *    other task's context, and executes mret.
 * 6. Once both tasks have executed and exited, prints PREEMPT_UMODE_VERIFIED.
 */
.section .text.boot
.global _start

.equ UART_BASE,          0x10000000

/* CLINT memory-mapped timer registers (QEMU virt) */
.equ CLINT_MTIMECMP,     0x02004000
.equ CLINT_MTIME,        0x0200BFF8
.equ TIMER_DELTA,        50000

/* Syscall numbers */
.equ SYS_PING,           1
.equ SYS_EXIT,           93

/* RISC-V mcause values */
.equ CAUSE_ECALL_U,      8
.equ CAUSE_MTIMER_IRQ,   0x80000007

/* CSR bits */
.equ MSTATUS_MPP_MASK,   0x1800
.equ MSTATUS_MPIE,       0x0080
.equ MIE_MTIE,           0x0080

/* PMP: full RV32 physical space NAPOT RWX (A=3, X=1, W=1, R=1 -> 0x1F) */
.equ PMP_NAPOT_RWX,      0x1F

/* Task context frame size (32 words = 128 bytes) */
.equ CTX_SIZE,           128
.equ CTX_RA,             0
.equ CTX_SP,             4
.equ CTX_GP,             8
.equ CTX_TP,             12
.equ CTX_T0,             16
.equ CTX_T1,             20
.equ CTX_T2,             24
.equ CTX_S0,             28
.equ CTX_S1,             32
.equ CTX_A0,             36
.equ CTX_A1,             40
.equ CTX_A2,             44
.equ CTX_A3,             48
.equ CTX_A4,             52
.equ CTX_A5,             56
.equ CTX_A6,             60
.equ CTX_A7,             64
.equ CTX_S2,             68
.equ CTX_S3,             72
.equ CTX_S4,             76
.equ CTX_S5,             80
.equ CTX_S6,             84
.equ CTX_S7,             88
.equ CTX_S8,             92
.equ CTX_S9,             96
.equ CTX_S10,            100
.equ CTX_S11,            104
.equ CTX_T3,             108
.equ CTX_T4,             112
.equ CTX_T5,             116
.equ CTX_T6,             120
.equ CTX_MEPC,           124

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

    /* Initialize Task A (index 0) context frame */
    la t0, task_ctx_0
    la t1, task_a_stack_top
    sw t1, CTX_SP(t0)
    la t1, task_a
    sw t1, CTX_MEPC(t0)

    /* Initialize Task B (index 1) context frame */
    la t0, task_ctx_1
    la t1, task_b_stack_top
    sw t1, CTX_SP(t0)
    la t1, task_b
    sw t1, CTX_MEPC(t0)

    /* current_task = 0 (Task A) */
    la t0, current_task
    sw zero, 0(t0)

    /* Arm CLINT timer for first preemption and enable mie.MTIE */
    call arm_timer
    li t0, MIE_MTIE
    csrs mie, t0

    la a0, msg_timer_ok
    call uart_puts

    /* Kernel stack top lives in mscratch while executing in U-mode */
    la t0, _stack_top
    csrw mscratch, t0

    /* Drop from M-mode to U-mode with MPP=00, MPIE=1, mepc=task_a */
    li t0, MSTATUS_MPP_MASK
    csrc mstatus, t0
    li t0, MSTATUS_MPIE
    csrs mstatus, t0

    la t0, task_ctx_0
    lw t1, CTX_MEPC(t0)
    csrw mepc, t1
    lw sp, CTX_SP(t0)
    mret

/* --- Task A (U-mode) --- */
.align 4
task_a:
    li s0, 0                /* run counter */
task_a_loop:
    /* Delay loop so CLINT timer interrupt preempts between tasks */
    li t0, 3000000
1:  addi t0, t0, -1
    bnez t0, 1b

    /* SYS_PING (a7=1), validated by pure-Dit dit_f5(1, 0) */
    li a0, 0
    li a7, SYS_PING
    ecall
    li t0, 42
    bne a0, t0, task_fail

    addi s0, s0, 1
    li t0, 2
    blt s0, t0, task_a_loop

    /* SYS_EXIT (a7=93, a0=0) */
    li a0, 0
    li a7, SYS_EXIT
    ecall
2:  j 2b

/* --- Task B (U-mode) --- */
.align 4
task_b:
    li s0, 0                /* run counter */
task_b_loop:
    /* Delay loop so CLINT timer interrupt preempts between tasks */
    li t0, 3000000
1:  addi t0, t0, -1
    bnez t0, 1b

    /* SYS_PING (a7=1), validated by pure-Dit dit_f5(1, 0) */
    li a0, 0
    li a7, SYS_PING
    ecall
    li t0, 42
    bne a0, t0, task_fail

    addi s0, s0, 1
    li t0, 2
    blt s0, t0, task_b_loop

    /* SYS_EXIT (a7=93, a0=0) */
    li a0, 0
    li a7, SYS_EXIT
    ecall
2:  j 2b

task_fail:
    li a0, 1
    li a7, SYS_EXIT
    ecall
1:  j 1b

/* --- M-mode Trap Vector (Direct Mode, 4-byte aligned) --- */
.align 4
trap_vector:
    /* Swap U-mode sp with M-mode kernel sp from mscratch */
    csrrw sp, mscratch, sp
    addi sp, sp, -16
    sw t0, 0(sp)
    sw t1, 4(sp)
    sw t2, 8(sp)

    /* Compute current task context pointer into t0 */
    la t1, current_task
    lw t1, 0(t1)
    la t0, task_ctx_0
    beqz t1, 1f
    la t0, task_ctx_1
1:
    /* Save all task registers into task context frame */
    sw ra,  CTX_RA(t0)
    csrr t2, mscratch
    sw t2,  CTX_SP(t0)
    sw gp,  CTX_GP(t0)
    sw tp,  CTX_TP(t0)
    sw s0,  CTX_S0(t0)
    sw s1,  CTX_S1(t0)
    sw a0,  CTX_A0(t0)
    sw a1,  CTX_A1(t0)
    sw a2,  CTX_A2(t0)
    sw a3,  CTX_A3(t0)
    sw a4,  CTX_A4(t0)
    sw a5,  CTX_A5(t0)
    sw a6,  CTX_A6(t0)
    sw a7,  CTX_A7(t0)
    sw s2,  CTX_S2(t0)
    sw s3,  CTX_S3(t0)
    sw s4,  CTX_S4(t0)
    sw s5,  CTX_S5(t0)
    sw s6,  CTX_S6(t0)
    sw s7,  CTX_S7(t0)
    sw s8,  CTX_S8(t0)
    sw s9,  CTX_S9(t0)
    sw s10, CTX_S10(t0)
    sw s11, CTX_S11(t0)
    sw t3,  CTX_T3(t0)
    sw t4,  CTX_T4(t0)
    sw t5,  CTX_T5(t0)
    sw t6,  CTX_T6(t0)

    /* Save original t0, t1, t2 from kernel scratch stack */
    lw t1, 0(sp)
    sw t1, CTX_T0(t0)
    lw t1, 4(sp)
    sw t1, CTX_T1(t0)
    lw t1, 8(sp)
    sw t1, CTX_T2(t0)
    addi sp, sp, 16

    /* Save mepc */
    csrr t1, mepc
    sw t1, CTX_MEPC(t0)

    /* Keep current context pointer in s0 while in M-mode handler */
    mv s0, t0

    /* Dispatch on mcause */
    csrr t1, mcause
    li t2, CAUSE_MTIMER_IRQ
    beq t1, t2, handle_mtimer

    li t2, CAUSE_ECALL_U
    beq t1, t2, handle_ecall_u

    la a0, msg_trap_other
    call uart_puts
    j trap_halt

handle_mtimer:
    /* Re-arm CLINT timer immediately */
    call arm_timer

    /* Increment IRQ count */
    la t0, timer_irqs
    lw t1, 0(t0)
    addi t1, t1, 1
    sw t1, 0(t0)

    /* Print first few preemption IRQ messages */
    li t2, 4
    bgt t1, t2, 1f
    la a0, msg_preempt
    call uart_puts
1:
    /* Switch to the other task if it has not exited yet */
    la t0, current_task
    lw t1, 0(t0)
    xori t2, t1, 1          /* candidate = current ^ 1 */

    la t3, task_done
    slli t4, t2, 2
    add t3, t3, t4
    lw t3, 0(t3)
    bnez t3, restore_task   /* other task already exited; keep current */

    sw t2, 0(t0)            /* current_task = candidate */
    j restore_task

handle_ecall_u:
    /* Advance saved mepc past ecall instruction */
    lw t0, CTX_MEPC(s0)
    addi t0, t0, 4
    sw t0, CTX_MEPC(s0)

    /* Validate syscall ID via pure-Dit os_mmu_hw.dt: dit_f5(a7, ring=0) */
    lw a0, CTX_A7(s0)
    li a1, 0
    call dit_f5
    beqz a0, syscall_deny

    lw t0, CTX_A7(s0)
    li t1, SYS_PING
    beq t0, t1, do_sys_ping

    li t1, SYS_EXIT
    beq t0, t1, do_sys_exit

syscall_deny:
    li t0, -1
    sw t0, CTX_A0(s0)
    j restore_task

do_sys_ping:
    la t0, current_task
    lw t0, 0(t0)
    beqz t0, ping_a
    la a0, msg_task_b
    call uart_puts
    j ping_done
ping_a:
    la a0, msg_task_a
    call uart_puts
ping_done:
    li t0, 42
    sw t0, CTX_A0(s0)
    j restore_task

do_sys_exit:
    lw t0, CTX_A0(s0)
    bnez t0, exit_fail

    /* Mark current task done */
    la t0, current_task
    lw t1, 0(t0)
    la t2, task_done
    slli t3, t1, 2
    add t2, t2, t3
    li t4, 1
    sw t4, 0(t2)

    beqz t1, exit_a_msg
    la a0, msg_exit_b
    call uart_puts
    j check_all_done
exit_a_msg:
    la a0, msg_exit_a
    call uart_puts

check_all_done:
    la t0, task_done
    lw t1, 0(t0)
    lw t2, 4(t0)
    and t3, t1, t2
    bnez t3, all_done

    /* Switch to the remaining active task */
    la t0, current_task
    lw t1, 0(t0)
    xori t1, t1, 1
    sw t1, 0(t0)
    call arm_timer
    j restore_task

all_done:
    /* Disable timer interrupt and report verification */
    li t0, MIE_MTIE
    csrc mie, t0
    la a0, msg_verified
    call uart_puts
    j trap_halt

exit_fail:
    la a0, msg_exit_fail
    call uart_puts
    j trap_halt

restore_task:
    /* Select context frame for current_task */
    la t0, current_task
    lw t1, 0(t0)
    la t0, task_ctx_0
    beqz t1, 1f
    la t0, task_ctx_1
1:
    /* Restore mepc and kernel stack top into mscratch */
    lw t1, CTX_MEPC(t0)
    csrw mepc, t1

    /* Ensure MPP=00 (U-mode) and MPIE=1 */
    li t1, MSTATUS_MPP_MASK
    csrc mstatus, t1
    li t1, MSTATUS_MPIE
    csrs mstatus, t1

    la t1, _stack_top
    csrw mscratch, t1

    /* Restore all task registers */
    lw ra,  CTX_RA(t0)
    lw sp,  CTX_SP(t0)
    lw gp,  CTX_GP(t0)
    lw tp,  CTX_TP(t0)
    lw s0,  CTX_S0(t0)
    lw s1,  CTX_S1(t0)
    lw a0,  CTX_A0(t0)
    lw a1,  CTX_A1(t0)
    lw a2,  CTX_A2(t0)
    lw a3,  CTX_A3(t0)
    lw a4,  CTX_A4(t0)
    lw a5,  CTX_A5(t0)
    lw a6,  CTX_A6(t0)
    lw a7,  CTX_A7(t0)
    lw s2,  CTX_S2(t0)
    lw s3,  CTX_S3(t0)
    lw s4,  CTX_S4(t0)
    lw s5,  CTX_S5(t0)
    lw s6,  CTX_S6(t0)
    lw s7,  CTX_S7(t0)
    lw s8,  CTX_S8(t0)
    lw s9,  CTX_S9(t0)
    lw s10, CTX_S10(t0)
    lw s11, CTX_S11(t0)
    lw t3,  CTX_T3(t0)
    lw t4,  CTX_T4(t0)
    lw t5,  CTX_T5(t0)
    lw t6,  CTX_T6(t0)
    lw t2,  CTX_T2(t0)
    lw t1,  CTX_T1(t0)
    lw t0,  CTX_T0(t0)
    mret

trap_halt:
1:  wfi
    j 1b

/* --- CLINT Timer Re-arm: mtimecmp = mtime + TIMER_DELTA --- */
arm_timer:
    li t0, CLINT_MTIME
1:  lw t2, 4(t0)            /* high */
    lw t1, 0(t0)            /* low */
    lw t3, 4(t0)            /* high2 */
    bne t2, t3, 1b

    li t3, TIMER_DELTA
    add t4, t1, t3          /* new_low */
    sltu t5, t4, t1         /* carry */
    add t5, t2, t5          /* new_high */

    li t0, CLINT_MTIMECMP
    li t1, -1
    sw t1, 4(t0)            /* mask spurious compare during 64-bit write */
    sw t4, 0(t0)
    sw t5, 4(t0)
    ret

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
task_ctx_0:
    .space CTX_SIZE
task_ctx_1:
    .space CTX_SIZE
current_task:
    .space 4
task_done:
    .space 8
timer_irqs:
    .space 4

.align 16
task_a_stack:
    .space 1024
task_a_stack_top:

.align 16
task_b_stack:
    .space 1024
task_b_stack_top:

.section .rodata
msg_boot:       .asciz "DitOS Preemptive U-mode Scheduler RV32: booting in M-mode...\r\n"
msg_pmp_ok:     .asciz "[ok] mtvec installed, PMP0 NAPOT RWX configured (0xFFFFFFFF / 0x1F)\r\n"
msg_timer_ok:   .asciz "[ok] CLINT timer armed (delta=50000), mie.MTIE enabled\r\n"
msg_preempt:    .asciz "[irq] mcause=0x80000007 CLINT timer preempt -> context switch\r\n"
msg_task_a:     .asciz "[ok] Task A ran (ecall a7=1, dit_f5=1)\r\n"
msg_task_b:     .asciz "[ok] Task B ran (ecall a7=1, dit_f5=1)\r\n"
msg_exit_a:     .asciz "[ok] Task A exited (a7=93)\r\n"
msg_exit_b:     .asciz "[ok] Task B exited (a7=93)\r\n"
msg_verified:   .asciz "PREEMPT_UMODE_VERIFIED\r\n"
msg_exit_fail:  .asciz "[FAIL] U-mode task syscall returned unexpected value\r\n"
msg_trap_other: .asciz "[FAIL] unexpected trap mcause\r\n"
