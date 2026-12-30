#!/bin/bash
# Exercise the secure kernel's early memblock/CMA allocation, not the board
# firmware, PMP, hardware or rootfs. Run check_hf106.sh on the same set first.
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../HF106"
stamp=${1:?Supply the image timestamp YYYYMMDD-HHMMSS}
[[ $stamp =~ ^[0-9]{8}-[0-9]{6}$ ]]
root="output/root-HF106-$stamp.ext4"
dtb=eic7700-hifive-premier-p550.dtb
cross=${CROSS_COMPILE:-riscv64-linux-gnu-}
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

for file in secure_img.img "$dtb"; do
    debugfs -R "dump /home/eswin/penglai/$file $tmp/$file" "$root" 2>/dev/null
    test -s "$tmp/$file"
done

# Reproduce the firmware's S-mode register handoff in QEMU virt. The simulated
# CPU is not a P550. Only the kernel's early memory map is evaluated.
domain=/chosen/opensbi-domains/trusted-domain
read -r hi lo < <(fdtget -tx output/u-boot.dtb "$domain" next-arg1)
printf -v addr '0x%x%08x' "0x$hi" "0x$lo"
[[ $addr == 0x110000000 ]]
[[ $(fdtget -tx output/u-boot.dtb "$domain" next-addr) == '0 c0000000' ]]
cat >"$tmp/entry.S" <<'ASM'
.section .text
.globl _start
_start:
    li a0, 3
    li a1, DTBPA
    li t0, 0xc0000000
    jr t0
ASM
"${cross}gcc" -nostdlib -static -Wl,--build-id=none -Wl,-Ttext=0x80200000 \
    -DDTBPA="$addr" -o "$tmp/entry.elf" "$tmp/entry.S"
"${cross}objcopy" -O binary "$tmp/entry.elf" "$tmp/entry.bin"

# The board eMMC controller is absent. Terminate the emulator after the early boot sample.
rc=0
timeout -k 2s 6s qemu-system-riscv64 -M virt -m 4G -nic none -no-reboot \
    -display none -serial stdio -monitor none -bios default -kernel "$tmp/entry.bin" \
    -device "loader,file=$tmp/secure_img.img,addr=0xc0000000,force-raw=on" \
    -device "loader,file=$tmp/$dtb,addr=$addr,force-raw=on" >"$tmp/boot.log" 2>&1 || rc=$?
if [[ $rc != 124 && $rc != 0 ]]; then
    tail -30 "$tmp/boot.log" >&2
    exit "$rc"
fi
expect() {
    if ! grep -F -m1 "$1" "$tmp/boot.log"; then
        echo "Missing early kernel output: $1" >&2
        tail -20 "$tmp/boot.log" >&2
        exit 1
    fi
}
expect 'root=PARTLABEL=secure-root rootfstype=ext4 rootwait rw'
expect 'node   0: [mem 0x00000000c0000000-0x000000013fffffff]'
expect '0x0000000100000000..0x0000000100000fff (4 KiB) map non-reusable tee-report@100000000'
expect '0x0000000110000000..0x00000001101fffff (2048 KiB) map non-reusable secure-dtb@110000000'
expect 'created CMA memory pool at 0x0000000120000000, size 512 MiB'
expect '524288K cma-reserved'
echo 'HF106 secure Linux early memory map passed (QEMU virt only)'
