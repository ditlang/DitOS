#!/usr/bin/env bash
# DitOS / tools/gen_board_dts.sh
# Emit valid minimal Device-Tree Source (.dts) skeletons for supported boards:
#   - qemu-rv32-virt  (QEMU RISC-V 32-bit virt machine)
#   - visionfive2     (StarFive VisionFive 2 / JH7110 RV64GC)
#   - rp2040          (Raspberry Pi RP2040 dual Cortex-M0+)
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: gen_board_dts.sh [--out <file.dts>] <board>

Boards:
  qemu-rv32-virt   QEMU RV32 virt (UART0 0x10000000, RAM 0x80000000, VirtIO-MMIO)
  visionfive2      StarFive VisionFive 2 / JH7110 (UART0 0x10000000, RAM 0x40000000)
  rp2040           Raspberry Pi RP2040 (UART0 0x40034000, XIP 0x10000000, SRAM 0x20000000)

Options:
  --out <file.dts> Write DTS output to <file.dts> instead of stdout
  -h, --help       Show this help message
EOF
}

OUT_FILE=""
BOARD=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --out)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "Error: --out requires a file path" >&2
        usage >&2
        exit 1
      fi
      OUT_FILE="$2"
      shift 2
      ;;
    --out=*)
      OUT_FILE="${1#--out=}"
      if [[ -z "$OUT_FILE" ]]; then
        echo "Error: --out requires a non-empty file path" >&2
        usage >&2
        exit 1
      fi
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "Error: unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      if [[ -n "$BOARD" ]]; then
        echo "Error: multiple boards specified: '$BOARD' and '$1'" >&2
        usage >&2
        exit 1
      fi
      BOARD="$1"
      shift
      ;;
  esac
done

if [[ -z "$BOARD" ]]; then
  echo "Error: missing board argument" >&2
  usage >&2
  exit 1
fi

emit_qemu_rv32_virt() {
  cat <<'EOF'
/dts-v1/;

/ {
	#address-cells = <1>;
	#size-cells = <1>;
	compatible = "riscv-virtio";
	model = "ditos,qemu-rv32-virt";

	chosen {
		bootargs = "console=ttyS0,115200 ditos.profile=gfx";
		stdout-path = "/soc/serial@10000000";
	};

	cpus {
		#address-cells = <1>;
		#size-cells = <0>;
		timebase-frequency = <10000000>;

		cpu0: cpu@0 {
			device_type = "cpu";
			reg = <0>;
			status = "okay";
			compatible = "riscv";
			riscv,isa = "rv32im";
			mmu-type = "riscv,sv32";

			cpu0_intc: interrupt-controller {
				#interrupt-cells = <1>;
				interrupt-controller;
				compatible = "riscv,cpu-intc";
			};
		};
	};

	memory@80000000 {
		device_type = "memory";
		reg = <0x80000000 0x08000000>; /* 128 MiB */
	};

	soc {
		#address-cells = <1>;
		#size-cells = <1>;
		compatible = "simple-bus";
		ranges;

		clint@2000000 {
			compatible = "sifive,clint0", "riscv,clint0";
			reg = <0x02000000 0x00010000>;
			interrupts-extended = <&cpu0_intc 3 &cpu0_intc 7>;
		};

		plic: plic@c000000 {
			compatible = "sifive,plic-1.0.0", "riscv,plic0";
			#interrupt-cells = <1>;
			interrupt-controller;
			reg = <0x0c000000 0x00600000>;
			interrupts-extended = <&cpu0_intc 11 &cpu0_intc 9>;
			riscv,ndev = <96>;
		};

		uart0: serial@10000000 {
			compatible = "ns16550a";
			reg = <0x10000000 0x00000100>;
			clock-frequency = <3686400>;
			interrupt-parent = <&plic>;
			interrupts = <10>;
			status = "okay";
		};

		virtio_mmio@10001000 {
			compatible = "virtio,mmio";
			reg = <0x10001000 0x00001000>;
			interrupt-parent = <&plic>;
			interrupts = <1>;
			status = "okay";
		};

		virtio_mmio@10002000 {
			compatible = "virtio,mmio";
			reg = <0x10002000 0x00001000>;
			interrupt-parent = <&plic>;
			interrupts = <2>;
			status = "okay";
		};

		virtio_mmio@10003000 {
			compatible = "virtio,mmio";
			reg = <0x10003000 0x00001000>;
			interrupt-parent = <&plic>;
			interrupts = <3>;
			status = "okay";
		};
	};
};
EOF
}

emit_visionfive2() {
  cat <<'EOF'
/dts-v1/;

/ {
	#address-cells = <2>;
	#size-cells = <2>;
	compatible = "starfive,visionfive-2-v1.3b", "starfive,jh7110";
	model = "StarFive VisionFive 2 (DitOS minimal skeleton)";

	chosen {
		bootargs = "console=ttyS0,115200n8 earlycon=sbi";
		stdout-path = "serial0:115200n8";
	};

	aliases {
		serial0 = &uart0;
	};

	cpus {
		#address-cells = <1>;
		#size-cells = <0>;
		timebase-frequency = <4000000>;

		cpu0: cpu@0 {
			device_type = "cpu";
			reg = <0>;
			status = "okay";
			compatible = "sifive,u74-mc", "riscv";
			riscv,isa = "rv64imafdc";
			mmu-type = "riscv,sv39";

			cpu0_intc: interrupt-controller {
				#interrupt-cells = <1>;
				interrupt-controller;
				compatible = "riscv,cpu-intc";
			};
		};
	};

	memory@40000000 {
		device_type = "memory";
		reg = <0x0 0x40000000 0x1 0x00000000>; /* 4 GiB */
	};

	soc {
		#address-cells = <2>;
		#size-cells = <2>;
		compatible = "simple-bus";
		ranges;

		clint@2000000 {
			compatible = "sifive,clint0", "riscv,clint0";
			reg = <0x0 0x02000000 0x0 0x00010000>;
			interrupts-extended = <&cpu0_intc 3 &cpu0_intc 7>;
		};

		plic: interrupt-controller@c000000 {
			compatible = "sifive,plic-1.0.0", "riscv,plic0";
			#interrupt-cells = <1>;
			interrupt-controller;
			reg = <0x0 0x0c000000 0x0 0x04000000>;
			interrupts-extended = <&cpu0_intc 11 &cpu0_intc 9>;
			riscv,ndev = <136>;
		};

		uart0: serial@10000000 {
			compatible = "snps,dw-apb-uart";
			reg = <0x0 0x10000000 0x0 0x00010000>;
			reg-io-width = <4>;
			reg-shift = <2>;
			clock-frequency = <24000000>;
			interrupt-parent = <&plic>;
			interrupts = <32>;
			status = "okay";
		};

		mmc1: mmc@16020000 {
			compatible = "starfive,jh7110-mmc", "snps,dw-mshc";
			reg = <0x0 0x16020000 0x0 0x00010000>;
			interrupt-parent = <&plic>;
			interrupts = <75>;
			bus-width = <4>;
			status = "okay";
		};
	};
};
EOF
}

emit_rp2040() {
  cat <<'EOF'
/dts-v1/;

/ {
	#address-cells = <1>;
	#size-cells = <1>;
	compatible = "raspberrypi,pico", "raspberrypi,rp2040";
	model = "Raspberry Pi RP2040 (DitOS minimal skeleton)";

	chosen {
		stdout-path = &uart0;
	};

	aliases {
		serial0 = &uart0;
	};

	cpus {
		#address-cells = <1>;
		#size-cells = <0>;

		cpu0: cpu@0 {
			device_type = "cpu";
			compatible = "arm,cortex-m0+";
			reg = <0>;
			clock-frequency = <133000000>;
		};

		cpu1: cpu@1 {
			device_type = "cpu";
			compatible = "arm,cortex-m0+";
			reg = <1>;
			clock-frequency = <133000000>;
		};
	};

	flash0: flash@10000000 {
		compatible = "soc-nv-flash";
		reg = <0x10000000 0x00200000>; /* 2 MiB XIP QSPI flash */
		erase-block-size = <4096>;
		write-block-size = <256>;
	};

	sram0: memory@20000000 {
		device_type = "memory";
		reg = <0x20000000 0x00042000>; /* 264 KiB SRAM */
	};

	soc {
		#address-cells = <1>;
		#size-cells = <1>;
		compatible = "simple-bus";
		ranges;

		nvic: interrupt-controller@e000e100 {
			compatible = "arm,v6m-nvic";
			reg = <0xe000e100 0x00000100>;
			#interrupt-cells = <1>;
			interrupt-controller;
		};

		uart0: serial@40034000 {
			compatible = "arm,pl011", "arm,primecell";
			reg = <0x40034000 0x00001000>;
			interrupt-parent = <&nvic>;
			interrupts = <20>;
			current-speed = <115200>;
			status = "okay";
		};

		uart1: serial@40038000 {
			compatible = "arm,pl011", "arm,primecell";
			reg = <0x40038000 0x00001000>;
			interrupt-parent = <&nvic>;
			interrupts = <21>;
			current-speed = <115200>;
			status = "disabled";
		};

		gpio0: gpio@40014000 {
			compatible = "raspberrypi,pico-gpio";
			reg = <0x40014000 0x00001000>;
			gpio-controller;
			#gpio-cells = <2>;
			status = "okay";
		};

		timer0: timer@40054000 {
			compatible = "raspberrypi,pico-timer";
			reg = <0x40054000 0x00001000>;
			status = "okay";
		};
	};
};
EOF
}

emit_dts() {
  case "$BOARD" in
    qemu-rv32-virt) emit_qemu_rv32_virt ;;
    visionfive2)    emit_visionfive2 ;;
    rp2040)         emit_rp2040 ;;
    *)
      echo "Error: unsupported board '$BOARD' (expected: qemu-rv32-virt, visionfive2, rp2040)" >&2
      usage >&2
      exit 1
      ;;
  esac
}

if [[ -n "$OUT_FILE" ]]; then
  mkdir -p "$(dirname "$OUT_FILE")"
  emit_dts > "$OUT_FILE"
else
  emit_dts
fi
