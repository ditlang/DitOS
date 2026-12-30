# Phase 2: Networking & Security — Design & Verification Note

## Scope of Added Pure-Dit Modules

Two standalone `no_std` Dit modules (ABI `f1..f5`, no `%` operator, balanced `~` branches) were added without modifying any existing files:

1. **`src/net/os_net_stack.dt`** — ARP/IPv4/UDP/TCP framing and checksum helpers:
   - `f1 net_fold16(sum)` — folds a 32-bit accumulator into a 16-bit one's-complement checksum (two-pass carry fold, matches `os_net_pkt.dt:f90`).
   - `f2 net_ip_hdr_ok(version_ihl, total_len, min_len)` — validates IPv4 version `== 4`, IHL `>= 5`, `total_len >= 20`, and `total_len >= min_len`.
   - `f3 net_udp_len_ok(udp_len, payload_cap)` — validates `8 <= udp_len <= payload_cap`.
   - `f4 net_tcp_next_seq(seq, payload_len, syn_or_fin)` — computes next TCP sequence number, clamping negative `payload_len` to `0` and adding `1` when `syn_or_fin != 0` (SYN/FIN each consume one sequence number).
   - `f5 net_arp_match(target_ip, local_ip, op)` — returns `1` only for ARP requests (`op == 1`) targeting `local_ip`.

2. **`src/security/os_crypto_vec.dt`** — deterministic integrity, MAC, nonce, and handshake FSM helpers:
   - `f1 ct_eq(a, b)` — constant-time-style equality check returning `1` or `0` (matches `os_crypto.dt:f125`).
   - `f2 fnv1a_step(hash, byte)` — deterministic FNV-1a-style `i32`-safe mixing step (`mod 65521`, prime multiplier `16777`, additive constant `131`).
   - `f3 mac_check(expected, actual, epoch_ok)` — returns `1` only when `epoch_ok == 1` and `expected == actual`.
   - `f4 nonce_new(prev_nonce)` — monotonic anti-replay nonce increment; returns `-1` on negative input or `i32::MAX` wrap boundary.
   - `f5 tls_state_next(state, event)` — deterministic TLS 1.3 handshake FSM (`0=IDLE -> 1=CLIENT_HELLO -> 2=SERVER_HELLO -> 3=ESTABLISHED`; `event=0` stays in a valid state; invalid states or out-of-order events return `-1`).

These modules complement (and do not replace) the existing stateful modules: `src/drivers/os_virtq.dt` (`f91..f95`), `src/drivers/os_net_drv.dt` (`f158..f162`), `src/net/os_net_pkt.dt` (`f86..f90`), `src/net/os_tcpip.dt` (`f80..f85`), `src/security/os_crypto.dt` (`f122..f125`), and `src/security/os_tls_state.dt` (`f109..f112`).

## VirtIO-net RX/TX Split Virtqueue Bring-up

Real packet I/O over QEMU/hardware `virtio-net` requires wiring the pure-Dit validators above into the split virtqueue ring state machine (`src/drivers/os_virtq.dt`) and NIC accounting layer (`src/drivers/os_net_drv.dt`):

1. **MMIO / PCI Discovery & Feature Negotiation**
   - Probe VirtIO device ID `1` (`virtio-net`), reset status, set `ACKNOWLEDGE | DRIVER`, negotiate minimal feature bits (`VIRTIO_NET_F_MAC`, `VIRTIO_F_VERSION_1`), set `FEATURES_OK`, and read back status.
2. **Split Virtqueue Allocation**
   - Allocate aligned descriptor table (`desc`), available ring (`avail`), and used ring (`used`) for Queue `0` (RX) and Queue `1` (TX) in DMA-visible memory with `os_vq_new(queue_size)`.
   - Populate RX descriptors with `12`-byte `virtio_net_hdr` + MTU-sized packet buffers and advance `avail.idx` (`os_vq_submit`).
3. **RX Path**
   - Poll or handle IRQ for `used.idx != last_used_idx` (`os_vq_complete`).
   - Strip `virtio_net_hdr`, parse Ethernet header (`os_net_eth_kind`), then dispatch:
     - ARP (`0x0806`) → `net_arp_match`
     - IPv4 (`0x0800`) → `net_ip_hdr_ok` + `net_fold16` checksum verification → UDP (`net_udp_len_ok`) / TCP (`net_tcp_next_seq`, `os_tcp_*`).
   - Immediately repost the consumed RX descriptor to `avail` and ring `QueueNotify`.
4. **TX Path**
   - Validate link state and MTU (`os_netd_tx`), prepend zeroed `virtio_net_hdr`, write Ethernet/IPv4/L4 frame, compute one's-complement checksum via `net_fold16`.
   - Submit descriptor to TX Queue `1`, issue memory barrier before updating `avail.idx`, ring `QueueNotify`, and reclaim descriptors on completion.
5. **Current Gap**
   - The current `.dt` modules implement stateless validation helpers and ring-index counters only. Actual MMIO register programming, DMA address translation, `virtio_net_hdr` memory layout, memory barriers (`fence` / `dmb` / `mfence`), and IRQ dispatch are **not yet wired** to live hardware or QEMU `virtio-net`.

## Security & RFC Test Vectors Needed Before Production Use

The helpers in `src/security/os_crypto_vec.dt` are **structural / deterministic placeholders** for ABI bring-up and FSM testing. Because Dit v0.13 lacks bitwise XOR/rotate/shift and native `u32`/`u64` constant-time primitives, they are **not** production cryptography. Before any untrusted network exposure, real implementations must be integrated and validated against official test vectors:

| Component | Required Standard / RFC Test Vectors | Current Status |
|---|---|---|
| **Hash / KDF** | **SHA-256** (FIPS 180-4 / RFC 6234), **HKDF** (RFC 5869 Appendix A) | Placeholder `fnv1a_step` only (mod 65521, no bitwise XOR) |
| **MAC / AEAD** | **HMAC-SHA256** (RFC 4231), **ChaCha20-Poly1305** (RFC 8439 §2.8.2), **AES-128-GCM** (NIST SP 800-38D) | Placeholder `mac_check` scalar equality only |
| **Key Exchange** | **X25519** (RFC 7748 §6.1) | Not implemented |
| **Signatures** | **Ed25519** (RFC 8032 §7.1) | Not implemented |
| **TLS 1.3 Record & Handshake** | **TLS 1.3** (RFC 8446 / RFC 8448 handshake trace vectors) | Minimal FSM (`tls_state_next`, `os_tls_state.dt`) only |
| **Constant-Time Verification** | Assembly-level audit / branchless mask ops (`ct_eq` without `~` branch emission) | Uses Dit `~` conditional expression; not guaranteed branchless in generated machine code |
| **CSPRNG / Nonces** | Hardware entropy (`RDRAND`/`RNDR`/TRNG) + 64/96-bit monotonic counters | 31-bit `i32` counter (`nonce_new`) only |

## Verification Status

- Both `.dt` files follow the standalone `f1..f5` ABI, use `#` comments, avoid the `%` operator, and keep all `~` conditional branches balanced.
- No existing files in `/home/antigravity/ditlang/DitOS` were modified.
