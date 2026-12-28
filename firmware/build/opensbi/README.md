# Building OpenSBI for Astra-32

Run these commands from the repository root inside the development container.

## Build the device tree

```sh
dtc -I dts -O dtb \
  -o firmware/device_tree/astra32.dtb \
  firmware/device_tree/astra32.dts
```

## Build OpenSBI

The output directory must exist before invoking OpenSBI because its Makefile
resolves `O` with `readlink -f`.

```sh
mkdir -p firmware/build/opensbi

make -C firmware/opensbi \
  O="$PWD/firmware/build/opensbi" \
  CROSS_COMPILE=riscv64-linux-gnu- \
  PLATFORM=generic \
  PLATFORM_RISCV_XLEN=32 \
  PLATFORM_RISCV_ISA=rv32ima_zicntr_zicsr_zifencei \
  FW_TEXT_START=0x80000000 \
  FW_FDT_PATH="$PWD/firmware/device_tree/astra32.dtb" \
  -j"$(nproc)"
```

Firmware images are generated under:

```text
firmware/build/opensbi/platform/generic/firmware/
```

For `fw_jump.bin`, OpenSBI starts at `0x80000000` and jumps to the next-stage
program at `0x80400000`.
