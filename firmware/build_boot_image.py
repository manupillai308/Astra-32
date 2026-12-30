import struct
import zlib
from pathlib import Path

BUILD = Path(__file__).resolve().parent / "build"
PAYLOAD = BUILD / "opensbi/platform/generic/firmware/fw_payload.bin"
IMAGE = BUILD / "astra32-boot.img"
MAGIC = 0xA57A3200
SECTOR_SIZE = 512


def main():
    payload = PAYLOAD.read_bytes()
    if not 0 < len(payload) <= 256 * 1024 * 1024:
        raise SystemExit("Payload is empty or exceeds DDR capacity")

    crc = zlib.crc32(payload)
    header = struct.pack("<III", MAGIC, len(payload), crc)
    with IMAGE.open("wb") as image:
        image.write(header.ljust(SECTOR_SIZE, b"\x00"))
        image.write(payload)
        image.write(bytes(-len(payload) % SECTOR_SIZE))

    print(f"Payload: {len(payload)} bytes, CRC32: 0x{crc:08x}")
    print(f"Image: {IMAGE} ({IMAGE.stat().st_size // SECTOR_SIZE} sectors)")


if __name__ == "__main__":
    main()
