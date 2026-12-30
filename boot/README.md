# DitOS Boot Stubs

Minimal freestanding (`no_std`) bring-up layer connecting hardware reset vectors to the pure-Dit boot kernel ([boot_kernel.dt](boot_kernel.dt)).

## Layout

| Path | Target | Default HAL Profile | Load Address |
| --- | --- | --- | --- |
| `boot_kernel.dt` | All (`dit embedded`) | Passed in arg0 (`0..4`) | Linked with arch stub |
| `arm64/start.S` + `linker/arm64.ld` | AArch64 (QEMU virt / Mobile / SBC) | `1` (`Mobile`) | `0x40080000` |
| `riscv/start.S` + `linker/riscv.ld` | RISC-V (RV32IMC / RV64 IoT & MCU) | `0` (`IoT`) | `0x80000000` |
| `x86_64/start.S` + `linker/x86_64.ld` | x86_64 (Desktop / Mini PC) | `3` (`Desktop`) | `0x00100000` |

## Build `boot_kernel.dt` via `dit embedded`

```sh
# Host freestanding object (x86_64/arm64 host)
./ditos build-boot host

# MCU / IoT targets supported directly by Dit/tools/dit-embedded.sh
./ditos build-boot rv32imc
./ditos build-boot thumbv6m
./ditos build-boot thumbv7em
```

Or directly:

```sh
sh ../Dit/tools/dit-embedded.sh rv32imc boot/boot_kernel.dt build/boot_kernel.o --sram 16
```

Each stub sets up a stack pointer, calls `dit_f0(profile)`, leaves the packed boot result (`profile * 10 + shell_mode`) in the return register (`w0` / `a0` / `eax`), and parks the core.
