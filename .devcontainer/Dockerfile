FROM --platform=linux/amd64 ubuntu:24.04

RUN apt-get update && apt-get install -y \
    git make cmake gcc g++ python3 \
    verilator iverilog gtkwave yosys nano \
    binutils-riscv64-linux-gnu gcc-riscv64-linux-gnu \
    device-tree-compiler clang-format bc bison flex libssl-dev libelf-dev libncurses-dev cpio \
    build-essential \
    file patch perl rsync unzip wget \
    && rm -rf /var/lib/apt/lists/*
