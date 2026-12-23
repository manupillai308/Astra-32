# ============================================================
# RV32I CPU — regression harness
#
# Usage:
#   make build               compile RTL into Questa work library
#   make asm                 assemble all tests/*/*.s -> .mem
#   make program PROGRAM=... build one programs/* program -> .mem
#   make programs            build every program -> .mem
#   make run TEST=fibonacci  run one LED self-checking test
#   make test                run every LED self-checking test
#   make test-spi-rtl        run the standalone SPI controller tests
#   make clean               remove build artefacts
# ============================================================

SHELL := /bin/bash

# ---- Tooling -----------------------------------------------------
AS       := riscv64-unknown-elf-as
CC       := riscv64-unknown-elf-gcc
LD       := riscv64-unknown-elf-ld
OBJCOPY  := riscv64-unknown-elf-objcopy

ASFLAGS  := -march=rv32ima_zicsr_zifencei -mabi=ilp32
CFLAGS   := -march=rv32ima_zicsr_zifencei -mabi=ilp32 -Os \
            -ffreestanding -fno-builtin -fno-pic -fno-stack-protector \
            -fno-unwind-tables -fno-asynchronous-unwind-tables \
            -msmall-data-limit=0
LDFLAGS  := -m elf32lriscv -T tests/link.ld

VSIM     := vsim -c -voptargs="+acc" -do "run -all; quit"
SIM_TOP  := work.test_bench_data_memory

# ---- Sources -----------------------------------------------------
SRC      := $(wildcard src/*.sv)

# Each subdir of tests/ containing a .s file is a test.
TESTS    := $(notdir $(patsubst %/,%,$(dir $(wildcard tests/*/*.s))))

# Each program directory contains a same-named assembly or C source file.
ASM_PROGRAMS := $(notdir $(patsubst %/,%,$(dir $(wildcard programs/*/*.s))))
C_PROGRAMS := $(notdir $(patsubst %/,%,$(dir $(wildcard programs/*/*.c))))
PROGRAMS := $(sort $(ASM_PROGRAMS) $(C_PROGRAMS))

# ---- Default target ----------------------------------------------
.PHONY: all
all: test

# ---- Compile RTL -------------------------------------------------
# Always re-runs vlib (no-op if work/ exists) and vlog. Both are fast.
.PHONY: build
build:
	@vlib work 2>/dev/null || true
	@vlog -sv src/risc_pkg.sv $(SRC)

# ---- Standalone peripheral tests ---------------------------------
.PHONY: test-spi-rtl
test-spi-rtl:
	@vlib work_spi 2>/dev/null || true
	@vlog -sv -work work_spi src/mmio_spi.sv tests/mmio_spi_tb.sv
	@vsim -c -voptargs="+acc" -do "run -all; quit" work_spi.mmio_spi_tb

# ---- Assemble all .s -> .mem -------------------------------------
# Per-test rules generated via eval so dependency tracking works.
define ASM_template
tests/$(1)/$(1).mem: tests/$(1)/$(1).s tests/link.ld
	@$$(AS) $$(ASFLAGS) -o tests/$(1)/$(1).o tests/$(1)/$(1).s
	@$$(LD) $$(LDFLAGS) -o tests/$(1)/$(1).elf tests/$(1)/$(1).o
	@$$(OBJCOPY) -O binary tests/$(1)/$(1).elf tests/$(1)/$(1).bin
	@od -An -tx4 -v -w4 tests/$(1)/$(1).bin > tests/$(1)/$(1).mem
	@echo "[ASM]  $(1)"
endef
$(foreach t,$(TESTS),$(eval $(call ASM_template,$(t))))

.PHONY: asm
asm: $(foreach t,$(TESTS),tests/$(t)/$(t).mem)

# ---- Assemble standalone FPGA programs --------------------------
define PROGRAM_ASM_template
programs/$(1)/$(1).mem: programs/$(1)/$(1).s tests/link.ld
	@$$(AS) $$(ASFLAGS) -o programs/$(1)/$(1).o programs/$(1)/$(1).s
	@$$(LD) $$(LDFLAGS) -o programs/$(1)/$(1).elf programs/$(1)/$(1).o
	@$$(OBJCOPY) -O binary programs/$(1)/$(1).elf programs/$(1)/$(1).bin
	@od -An -tx4 -v -w4 programs/$(1)/$(1).bin > programs/$(1)/$(1).mem
	@echo "[PROGRAM] $(1)"
endef
$(foreach p,$(ASM_PROGRAMS),$(eval $(call PROGRAM_ASM_template,$(p))))

.PHONY: program
program:
	@if [ -z "$(PROGRAM)" ]; then \
	  echo "Usage: make program PROGRAM=<name>  (one of: $(PROGRAMS))"; exit 1; \
	fi
	@if [ ! -f "programs/$(PROGRAM)/$(PROGRAM).s" ] && \
	    [ ! -f "programs/$(PROGRAM)/$(PROGRAM).c" ]; then \
	  echo "Unknown program: $(PROGRAM)  (one of: $(PROGRAMS))"; exit 1; \
	fi
	@$(MAKE) -s programs/$(PROGRAM)/$(PROGRAM).mem

# ---- Assemble freestanding C FPGA programs ----------------------
define C_PROGRAM_template
programs/$(1)/$(1).mem: programs/$(1)/$(1).c tests/link.ld
	@$$(CC) $$(CFLAGS) -c -o programs/$(1)/$(1).o programs/$(1)/$(1).c
	@$$(LD) $$(LDFLAGS) -o programs/$(1)/$(1).elf programs/$(1)/$(1).o
	@$$(OBJCOPY) -O binary programs/$(1)/$(1).elf programs/$(1)/$(1).bin
	@od -An -tx4 -v -w4 programs/$(1)/$(1).bin > programs/$(1)/$(1).mem
	@echo "[C PROGRAM] $(1)"
endef
$(foreach p,$(C_PROGRAMS),$(eval $(call C_PROGRAM_template,$(p))))

.PHONY: programs
programs: $(foreach p,$(PROGRAMS),programs/$(p)/$(p).mem)

# ---- Run a single test -------------------------------------------
.PHONY: run
run: build
	@if [ -z "$(TEST)" ]; then \
	  echo "Usage: make run TEST=<name>  (one of: $(TESTS))"; exit 1; \
	fi
	@$(MAKE) -s tests/$(TEST)/$(TEST).mem
	@rm -f tests/$(TEST)/sim.log
	@uart_arg=""; \
	case "$(TEST)" in \
	  mmio_uart_rx_poll) uart_arg="+UART_RX_BYTE=41" ;; \
	  mmio_uart_rx_interrupt) uart_arg="+UART_RX_BYTE=5a" ;; \
	esac; \
	$(VSIM) +PROGRAM=tests/$(TEST)/$(TEST).mem $$uart_arg $(if $(wildcard tests/$(TEST)/spi_rx.hex),+SPI_RX_FILE=tests/$(TEST)/spi_rx.hex) $(SIM_TOP)

# ---- Full regression ---------------------------------------------
# Runs every LED self-checking test and prints pass/fail summary.
# Exits non-zero if any test fails (so CI can pick it up later).
.PHONY: test
test: build asm
	@pass=0; fail=0; failed=""; \
	for t in $(TESTS); do \
	  rm -f tests/$$t/sim.log; \
	  uart_arg=""; \
	  case "$$t" in \
	    mmio_uart_rx_poll) uart_arg="+UART_RX_BYTE=41" ;; \
	    mmio_uart_rx_interrupt) uart_arg="+UART_RX_BYTE=5a" ;; \
	  esac; \
	  spi_arg=""; if [ -f tests/$$t/spi_rx.hex ]; then spi_arg="+SPI_RX_FILE=tests/$$t/spi_rx.hex"; fi; \
	  $(VSIM) +PROGRAM=tests/$$t/$$t.mem $$uart_arg $$spi_arg $(SIM_TOP) > tests/$$t/sim.log 2>&1; \
	  sim_status=$$?; \
	  ok=1; \
	  if [ $$sim_status -ne 0 ]; then \
	    ok=0; \
	  fi; \
	  if ! grep -q "\\[PASS\\]" tests/$$t/sim.log; then \
	    ok=0; \
	  fi; \
	  if [ $$ok -eq 1 ]; then \
	    echo "[PASS] $$t"; pass=$$((pass+1)); \
	  else \
	    echo "[FAIL] $$t  (see tests/$$t/sim.log)"; \
	    fail=$$((fail+1)); failed="$$failed $$t"; \
	  fi; \
	done; \
	echo "---------------------------------------------"; \
	echo "$$pass passed, $$fail failed"; \
	test $$fail -eq 0

# ---- Clean -------------------------------------------------------
.PHONY: clean
clean:
	rm -rf work work_spi transcript vsim.wlf
	rm -f  tests/*/sim.log
	rm -f  tests/*/*.o tests/*/*.elf tests/*/*.bin
	rm -f  programs/*/*.o programs/*/*.elf programs/*/*.bin
	# .mem files are kept; remove with `make distclean` if desired

.PHONY: distclean
distclean: clean
	rm -f tests/*/*.mem
	rm -f programs/*/*.mem
