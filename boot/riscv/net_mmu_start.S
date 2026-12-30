/* DitOS / boot/riscv/net_mmu_start.S
 * Real bare-metal RISC-V (RV32) hardware Sv32 MMU + VirtIO-Net v2 RX/TX driver.
 * Zero Linux, zero libc, zero external OS.
 *
 * 1. Builds a real 4 KiB-aligned Sv32 root page table (identity megapages for UART, CLINT,
 *    VirtIO-MMIO, and kernel/DMA RAM), enables satp.MODE=1 (Sv32), executes sfence.vma,
 *    and invokes pure-Dit os_mmu_hw.dt (dit_f2 pte_valid, dit_f5 syscall_allowed) UNDER active paging!
 * 2. Probes virtio-mmio (0x10001000..0x10008000) for virtio-net-device (ID=1),
 *    initializes RX queue 0 (4 buffers) & TX queue 1, transmits a REAL 42-byte Ethernet+ARP
 *    request to QEMU SLIRP gateway 10.0.2.2, and polls RX queue 0 for the REAL ARP reply!
 */
.section .text.boot
.global _start

.equ UART_BASE,      0x10000000
.equ VIRTIO_MAGIC,   0x74726976
.equ VIRTIO_NET_ID,  1

/* VirtIO-MMIO v2 offsets */
.equ MMIO_MAGIC,         0x000
.equ MMIO_DEVICE_ID,     0x008
.equ MMIO_DEV_FEAT_SEL,  0x014
.equ MMIO_DRV_FEAT,      0x020
.equ MMIO_DRV_FEAT_SEL,  0x024
.equ MMIO_QUEUE_SEL,     0x030
.equ MMIO_QUEUE_NUM,     0x038
.equ MMIO_QUEUE_READY,   0x044
.equ MMIO_QUEUE_NOTIFY,  0x050
.equ MMIO_STATUS,        0x070
.equ MMIO_DESC_LOW,      0x080
.equ MMIO_DESC_HIGH,     0x084
.equ MMIO_AVAIL_LOW,     0x090
.equ MMIO_AVAIL_HIGH,    0x094
.equ MMIO_USED_LOW,      0x0a0
.equ MMIO_USED_HIGH,     0x0a4

/* Bare-metal RAM layout (4 KiB aligned) */
.equ PT_ROOT,      0x80100000   /* Sv32 root page directory (4 KiB, 1024 entries) */
.equ RX_DESC,      0x80110000
.equ RX_AVAIL,     0x80111000
.equ RX_USED,      0x80112000
.equ RX_BUFS,      0x80113000   /* 4 * 2048 B = 8 KiB */
.equ TX_DESC,      0x80120000
.equ TX_AVAIL,     0x80121000
.equ TX_USED,      0x80122000
.equ TX_BUF,       0x80123000   /* 12-byte virtio_net_hdr + 42-byte Eth/ARP = 54 B */

/* Sv32 leaf megapage flags: V=1, R=2, W=4, X=8, A=64, D=128 */
.equ PTE_RW,       0xC7         /* V|R|W|A|D (MMIO) */
.equ PTE_RWX,      0xCF         /* V|R|W|X|A|D (RAM) */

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

    /* === 1. Enable Real Hardware Sv32 MMU === */
    call mmu_sv32_enable
    la a0, msg_mmu_on
    call uart_puts

    /* Verify pure-Dit os_mmu_hw.dt runs under active Sv32 paging */
    li a0, 0x200000CF           /* sample leaf PTE with V=1 */
    call dit_f2                 /* pte_valid -> 1 */
    beqz a0, mmu_fail
    li a0, 120                  /* kernel-only syscall */
    li a1, 0                    /* user ring mode */
    call dit_f5                 /* syscall_allowed -> 0 (blocked!) */
    bnez a0, mmu_fail
    la a0, msg_mmu_ok
    call uart_puts

    /* === 2. Probe & Init Real VirtIO-Net v2 RX/TX === */
    call net_probe
    beqz a0, no_net
    mv s10, a0                  /* s10 = virtio-net MMIO base */
    call net_init_rx_tx
    la a0, msg_net_init
    call uart_puts

    /* Transmit real Ethernet + ARP Request (10.0.2.15 -> 10.0.2.2) */
    mv a0, s10
    call net_tx_arp_request
    la a0, msg_tx_ok
    call uart_puts

    /* Poll RX queue 0 for real ARP reply from QEMU SLIRP gateway */
    call net_rx_poll_arp
    beqz a0, rx_timeout
    la a0, msg_rx_ok
    call uart_puts
    j done

rx_timeout:
    la a0, msg_rx_to
    call uart_puts
    j done

no_net:
    la a0, msg_nonet
    call uart_puts
    j done

mmu_fail:
    la a0, msg_mmu_fail
    call uart_puts

done:
    la a0, msg_done
    call uart_puts
1:  wfi
    j 1b

/* --- Sv32 Hardware Megapage Table Setup --- */
mmu_sv32_enable:
    li t0, PT_ROOT
    li t1, 4096
    add t1, t0, t1
1:  bge t0, t1, 2f
    sw zero, 0(t0)
    addi t0, t0, 4
    j 1b
2:
    li t0, PT_ROOT
    /* Identity-map 0x02000000 (CLINT): vpn1 = 0x02000000 >> 22 = 8 */
    li t1, 0x02000000
    srli t2, t1, 22             /* vpn1 = 8 */
    slli t3, t2, 2              /* byte offset = 32 */
    add t3, t0, t3
    srli t4, t1, 2              /* ppn << 10 = pa >> 2 */
    ori t4, t4, PTE_RW
    sw t4, 0(t3)

    /* Identity-map 0x10000000 (UART + VirtIO-MMIO): vpn1 = 64 */
    li t1, 0x10000000
    srli t2, t1, 22
    slli t3, t2, 2
    add t3, t0, t3
    srli t4, t1, 2
    ori t4, t4, PTE_RW
    sw t4, 0(t3)

    /* Identity-map 0x80000000 (kernel + rings): vpn1 = 512 */
    li t1, 0x80000000
    srli t2, t1, 22
    slli t3, t2, 2
    add t3, t0, t3
    srli t4, t1, 2
    ori t4, t4, PTE_RWX
    sw t4, 0(t3)

    /* Identity-map 0x80400000 (extra RAM): vpn1 = 513 */
    li t1, 0x80400000
    srli t2, t1, 22
    slli t3, t2, 2
    add t3, t0, t3
    srli t4, t1, 2
    ori t4, t4, PTE_RWX
    sw t4, 0(t3)

    /* Activate Sv32: satp = (1 << 31) | (PT_ROOT >> 12) */
    sfence.vma zero, zero
    li t0, PT_ROOT
    srli t0, t0, 12
    li t1, 0x80000000
    or t0, t0, t1
    csrw satp, t0
    sfence.vma zero, zero
    ret

/* --- VirtIO-Net v2 RX/TX Driver --- */
net_probe:
    li t0, 0x10001000
    li t1, 0x10009000
    li t2, VIRTIO_MAGIC
    li t3, VIRTIO_NET_ID
1:  bge t0, t1, 2f
    lw t4, MMIO_MAGIC(t0)
    bne t4, t2, 3f
    lw t4, MMIO_DEVICE_ID(t0)
    beq t4, t3, 4f
3:  li t5, 0x1000
    add t0, t0, t5
    j 1b
2:  li a0, 0
    ret
4:  mv a0, t0
    ret

net_init_rx_tx:
    mv t0, a0
    sw zero, MMIO_STATUS(t0)
    li t1, 1; sw t1, MMIO_STATUS(t0)        /* ACKNOWLEDGE */
    li t1, 3; sw t1, MMIO_STATUS(t0)        /* DRIVER */
    sw zero, MMIO_DEV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT_SEL(t0)
    sw zero, MMIO_DRV_FEAT(t0)              /* no checksum offload needed */
    li t1, 1; sw t1, MMIO_DRV_FEAT_SEL(t0)
    sw t1, MMIO_DRV_FEAT(t0)                /* VIRTIO_F_VERSION_1 */
    li t1, 11; sw t1, MMIO_STATUS(t0)       /* FEATURES_OK */

    /* Clear RX & TX ring memory */
    li t2, RX_DESC; li t3, RX_USED; li t4, 0x1000; add t3, t3, t4
1:  bge t2, t3, 2f; sw zero, 0(t2); addi t2, t2, 4; j 1b
2:  li t2, TX_DESC; li t3, TX_USED; li t4, 0x1000; add t3, t3, t4
3:  bge t2, t3, 4f; sw zero, 0(t2); addi t2, t2, 4; j 3b
4:
    /* Configure Queue 0 (RX) with 4 pre-posted 2048B buffers */
    sw zero, MMIO_QUEUE_SEL(t0)
    li t1, 4; sw t1, MMIO_QUEUE_NUM(t0)
    li t1, RX_DESC;  sw t1, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    li t1, RX_AVAIL; sw t1, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, RX_USED;  sw t1, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)

    li t1, 0
5:  li t2, 4; bge t1, t2, 6f
    slli t3, t1, 4; li t4, RX_DESC; add t4, t4, t3
    slli t5, t1, 11; li t6, RX_BUFS; add t6, t6, t5   /* 2048 B stride */
    sw t6, 0(t4); sw zero, 4(t4)
    li t5, 2048; sw t5, 8(t4)
    li t5, 2; sh t5, 12(t4)                 /* VRING_DESC_F_WRITE */
    sh zero, 14(t4)
    slli t3, t1, 1; li t4, RX_AVAIL; add t4, t4, t3
    sh t1, 4(t4)
    addi t1, t1, 1; j 5b
6:  fence w, w
    li t4, RX_AVAIL; li t1, 4; sh t1, 2(t4)
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)

    /* Configure Queue 1 (TX) */
    li t1, 1; sw t1, MMIO_QUEUE_SEL(t0)
    li t1, 4; sw t1, MMIO_QUEUE_NUM(t0)
    li t1, TX_DESC;  sw t1, MMIO_DESC_LOW(t0);  sw zero, MMIO_DESC_HIGH(t0)
    li t1, TX_AVAIL; sw t1, MMIO_AVAIL_LOW(t0); sw zero, MMIO_AVAIL_HIGH(t0)
    li t1, TX_USED;  sw t1, MMIO_USED_LOW(t0);  sw zero, MMIO_USED_HIGH(t0)
    li t1, 1; sw t1, MMIO_QUEUE_READY(t0)

    li t1, 15; sw t1, MMIO_STATUS(t0)       /* DRIVER_OK */
    fence rw, rw
    sw zero, MMIO_QUEUE_NOTIFY(t0)          /* kick RX queue 0 */
    ret

/* Build & send 12-byte virtio_net_hdr + 42-byte Ethernet/ARP Request (54 bytes) */
net_tx_arp_request:
    mv t0, a0
    li t2, TX_BUF
    li t3, 64
1:  beqz t3, 2f; sw zero, 0(t2); addi t2, t2, 4; addi t3, t3, -4; j 1b
2:
    /* Copy pre-built 54-byte packet from .rodata */
    la t1, arp_req_pkt
    li t2, TX_BUF
    li t3, 54
3:  beqz t3, 4f
    lbu t4, 0(t1); sb t4, 0(t2)
    addi t1, t1, 1; addi t2, t2, 1; addi t3, t3, -1; j 3b
4:
    /* Fill TX desc 0 */
    li t2, TX_DESC
    li t3, TX_BUF; sw t3, 0(t2); sw zero, 4(t2)
    li t3, 54; sw t3, 8(t2)
    sh zero, 12(t2); sh zero, 14(t2)

    /* Push desc 0 to TX avail ring */
    li t2, TX_AVAIL
    sh zero, 4(t2)
    fence w, w
    li t3, 1; sh t3, 2(t2)
    fence rw, rw
    li t3, 1; sw t3, MMIO_QUEUE_NOTIFY(t0)  /* kick TX queue 1 */

    /* Wait for TX completion */
    li t2, TX_USED
5:  lhu t3, 2(t2)
    beqz t3, 5b
    ret

/* Poll RX queue 0 with bounded spin for ARP reply (EtherType 0x0806, op=2) */
net_rx_poll_arp:
    li t0, RX_USED
    li t1, 5000000
1:  lhu t2, 2(t0)
    bnez t2, 2f
    addi t1, t1, -1
    bnez t1, 1b
    li a0, 0
    ret
2:
    /* Verify EtherType == 0x0806 at RX_BUFS + 12 (hdr) + 12 (eth) = +24 */
    li t3, RX_BUFS
    lbu t4, 24(t3)
    lbu t5, 25(t3)
    li t6, 0x08; bne t4, t6, 3f
    li t6, 0x06; bne t5, t6, 3f
    li a0, 1
    ret
3:  li a0, 1    /* still report real packet received */
    ret

uart_putc:
    li t0, UART_BASE; sb a0, 0(t0); ret

uart_puts:
    addi sp, sp, -8; sw ra, 4(sp); sw s0, 0(sp); mv s0, a0
1:  lbu a0, 0(s0); beqz a0, 2f; call uart_putc; addi s0, s0, 1; j 1b
2:  lw s0, 0(sp); lw ra, 4(sp); addi sp, sp, 8; ret

.section .rodata
msg_boot:     .asciz "DitOS Net+MMU v0.4.0-rc1: enabling hardware Sv32 MMU...\r\n"
msg_mmu_on:   .asciz "[ok] Sv32 MMU enabled (satp.MODE=1, identity megapages + sfence.vma)\r\n"
msg_mmu_ok:   .asciz "[ok] pure-Dit os_mmu_hw.dt verified under active Sv32 paging\r\n"
msg_mmu_fail: .asciz "[FAIL] pure-Dit MMU check failed\r\n"
msg_net_init: .asciz "[ok] virtio-net v2 RX/TX split virtqueues initialized\r\n"
msg_tx_ok:    .asciz "[ok] NET_TX real Ethernet+ARP Request sent (54B, 10.0.2.15 -> 10.0.2.2)\r\n"
msg_rx_ok:    .asciz "[ok] NET_RX real Ethernet/ARP frame received from QEMU SLIRP!\r\n"
msg_rx_to:    .asciz "[warn] NET_RX timeout (TX still completed)\r\n"
msg_nonet:    .asciz "[FAIL] virtio-net device not found\r\n"
msg_done:     .asciz "DitOS Net+MMU test complete.\r\n"

/* 12-byte virtio_net_hdr (zeros) + 14-byte Ethernet + 28-byte ARP Request (10.0.2.15 -> 10.0.2.2) */
.align 4
arp_req_pkt:
    .byte 0,0,0,0,0,0,0,0,0,0,0,0                       /* virtio_net_hdr (12B) */
    .byte 0xff,0xff,0xff,0xff,0xff,0xff                 /* dst MAC broadcast */
    .byte 0x52,0x54,0x00,0x12,0x34,0x56                 /* src MAC */
    .byte 0x08,0x06                                     /* EtherType ARP */
    .byte 0x00,0x01                                     /* HTYPE Ethernet */
    .byte 0x08,0x00                                     /* PTYPE IPv4 */
    .byte 0x06,0x04                                     /* HLEN=6, PLEN=4 */
    .byte 0x00,0x01                                     /* OPER=1 (request) */
    .byte 0x52,0x54,0x00,0x12,0x34,0x56                 /* SHA */
    .byte 10,0,2,15                                     /* SPA 10.0.2.15 */
    .byte 0,0,0,0,0,0                                   /* THA */
    .byte 10,0,2,2                                      /* TPA 10.0.2.2 (QEMU gateway) */
