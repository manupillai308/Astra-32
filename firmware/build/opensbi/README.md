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
  FW_PAYLOAD_PATH="$PWD/firmware/build/linux/arch/riscv/boot/Image" \
  FW_PAYLOAD_FDT_OFFSET=0x08000000 \
  -j"$(nproc)"
```

Firmware images are generated under:

```text
firmware/build/opensbi/platform/generic/firmware/
```

For `fw_jump.bin`, OpenSBI starts at `0x80000000` and jumps to the next-stage
program at `0x80400000`.

```bash
python3 firmware/build_boot_image.py

img=firmware/build/astra32-boot.img

diskutil unmountDisk /dev/disk6 &&
sudo dd if="$img" of=/dev/rdisk6s1 bs=512 &&
sync

Verify before ejecting:

sudo dd if=/dev/rdisk6s1 bs=512 count=77148 |
  cmp "$img" - &&
echo "SD card image verified"
```