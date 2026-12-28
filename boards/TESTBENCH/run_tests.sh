#!/usr/bin/env bash
#
# Run the board and IC testbenches.
#
#   bash run_tests.sh              every bench
#   bash run_tests.sh system       benches whose name matches "system"
#
# Needs Verilator 5, Icarus Verilog, and GNU as and objcopy. The IC benches in
# rtl/misc and ram_decode use Icarus. The others need Verilator: Icarus hangs in the KF8259 at the
# first interrupt acknowledge.
#
set -uo pipefail

BUILD_DIR=${TB_BUILD:-$HOME/.cache/ps1-2011-tb}
FILTER=${1:-}

cd "$(dirname "$0")/../.." || exit 1
. boards/sources.sh

pass=0; fail=0

report() {      # name, log
    if grep -qE '^(RESULT: )?PASS' "$2" && ! grep -qE 'FAIL|Error' "$2"; then
        printf '  %-10s pass\n' "$1"
        pass=$((pass+1))
    else
        printf '  %-10s FAIL        %s\n' "$1" "$2"
        grep -E 'FAIL|rror' "$2" | head -10 | sed 's/^/      /'
        fail=$((fail+1))
    fi
}

for bench in rtl/misc/TESTBENCH/*_tb.sv; do
    name=$(basename "$bench" _tb.sv)
    [[ "$name" == *"$FILTER"* ]] || continue
    dir=$BUILD_DIR/$name; log=$dir/run.log
    mkdir -p "$dir"
    { iverilog -g2012 -o "$dir/tb.vvp" -y rtl/misc -Y .sv "$bench" \
        && (cd "$dir" && timeout 120 vvp tb.vvp); } > "$log" 2>&1
    report "$name" "$log"
done

if [[ ram_decode == *"$FILTER"* ]]; then
    dir=$BUILD_DIR/ram_decode; log=$dir/run.log
    mkdir -p "$dir"
    { iverilog -g2012 -o "$dir/tb.vvp" -y rtl/misc -Y .sv boards/TESTBENCH/ram_decode_tb.sv boards/sb1.sv \
        && timeout 120 vvp "$dir/tb.vvp"; } > "$log" 2>&1
    report ram_decode "$log"
fi

if [[ system == *"$FILTER"* ]]; then
    dir=$BUILD_DIR/system; log=$dir/run.log
    mkdir -p "$dir"

    # The program is the upper 64 KB of the ROM. There are marks at FC0000 and 0E0000.
    # -O0 keeps Verilator from folding away the idle signals that the bench forces.
    if { as --32 -o "$dir/system_test.o" boards/TESTBENCH/system_test.S \
            && objcopy -O binary -j .text "$dir/system_test.o" "$dir/upper.bin" \
            && { printf '\x3c\xc3'; head -c 131070 /dev/zero; printf '\x5a\xa5'; head -c 65534 /dev/zero; cat "$dir/upper.bin"; } > "$dir/system_test.bin" \
            && bash scripts/rom_to_mem.sh "$dir/system_test.bin" \
            && verilator --binary --timing -j 4 -O0 -CFLAGS -O1 -Wno-fatal -Wno-lint -Wno-style $INCLUDES \
                 --top-module system_tb --Mdir "$dir/obj" -o system_tb \
                 boards/TESTBENCH/system_tb.sv boards/TESTBENCH/ps2_device.sv boards/TESTBENCH/sd_card.sv boards/TESTBENCH/xilinx_stubs.sv $SOURCES; } > "$log" 2>&1; then
        (cd "$dir" && timeout 600 obj/system_tb) > "$log" 2>&1
    fi
    report system "$log"
fi

# Benches of one part of the board. Their other sources
declare -A PARTS=(
    [diskette]="boards/TESTBENCH/sd_card.sv boards/sb7.sv boards/sd_diskette.sv rtl/misc/i82077aa.sv"
    [cpu_hold]="$(echo "$SOURCES" | grep -E 'SPK286|^ *\$' | tr '\n' ' ') rtl/misc/spk286_native.sv"
    [video]="boards/sb6.sv rtl/misc/ibm_vga.sv rtl/misc/video_ram.sv rtl/misc/imsg171.sv"
)

for name in cpu_hold diskette video; do
    [[ "$name" == *"$FILTER"* ]] || continue
    dir=$BUILD_DIR/$name; log=$dir/run.log
    mkdir -p "$dir"
    # shellcheck disable=SC2086
    { verilator --binary --timing -j 2 -O3 -CFLAGS -O2 -Wno-fatal -Wno-lint -Wno-style --top-module "${name}_tb" \
          --Mdir "$dir/obj" -o "${name}_tb" "boards/TESTBENCH/${name}_tb.sv" ${PARTS[$name]} \
          && (cd "$dir" && timeout 300 "obj/${name}_tb"); } > "$log" 2>&1
    report "$name" "$log"
done

if [[ ddr2_ram == *"$FILTER"* ]]; then
    dir=$BUILD_DIR/ddr2_ram; log=$dir/run.log
    mkdir -p "$dir"
    { verilator --binary --timing -j 2 -O0 -Wno-fatal -Wno-lint -Wno-style --top-module ddr2_ram_tb \
          --Mdir "$dir/obj" -o ddr2_ram_tb boards/TESTBENCH/ddr2_ram_tb.sv \
          boards/TESTBENCH/xilinx_stubs.sv boards/ddr2_ram.sv && timeout 300 "$dir/obj/ddr2_ram_tb"; } > "$log" 2>&1
    report ddr2_ram "$log"
fi

echo
echo "$pass passed, $fail failed"
[ $fail -eq 0 ] && [ $pass -gt 0 ]
