#!/bin/bash
# Boot the shipped kernels and root filesystems separately. QEMU virt uses
# virtio disks and its own DTB, so this does not test board I/O or isolation.
set -euo pipefail
export LC_ALL=C
umask 077
cd "$(dirname "$0")/../HF106/output"
stamp=${1:?Supply the image timestamp YYYYMMDD-HHMMSS}
[[ $stamp =~ ^[0-9]{8}-[0-9]{6}$ ]]
boot=boot-HF106-$stamp.ext4
normal=root-HF106-$stamp.ext4
secure=secure-root-HF106-$stamp.ext4
tmp=$(mktemp -d)
pid=
cleanup() {
    if [[ -n $pid ]]; then
        kill "$pid" 2>/dev/null || true
        wait "$pid" || true
    fi
    rm -rf -- "$tmp"
}
trap cleanup EXIT
for file in "$boot" "$normal" "$secure"; do test -s "$file"; done
debugfs -R "dump /vmlinuz-6.6.18-eic7x $tmp/Image.gz" "$boot"
gzip -dc "$tmp/Image.gz" >"$tmp/normal.Image"
debugfs -R "dump /initrd.img-6.6.18-eic7x $tmp/initrd" "$boot"
debugfs -R "dump /home/eswin/penglai/secure_img.img $tmp/secure.Image" "$normal"
test -s "$tmp/secure.Image"
test -s "$tmp/initrd"

# Use only fresh private files. No loop devices, mounts or root privileges.
truncate -s 9G "$tmp/sata"
sfdisk --quiet "$tmp/sata" <<'GPT'
label: gpt
start=1MiB, size=8GiB, name=normal-root
GPT
truncate -s 8G "$tmp/emmc"
sfdisk --quiet "$tmp/emmc" <<'GPT'
label: gpt
start=1MiB, size=1GiB, type=U, name=boot
start=1025MiB, name=secure-root
GPT
# Exercise the documented offline expansion on a disposable copy.
cp --sparse=always "$normal" "$tmp/grow"
truncate -s 8G "$tmp/grow"
e2fsck -fn "$tmp/grow"
resize2fs "$tmp/grow"
e2fsck -fn "$tmp/grow"
test "$(blkid -p -s UUID -o value "$tmp/grow")" = "$(blkid -p -s UUID -o value "$normal")"
dd if="$tmp/grow" of="$tmp/sata" bs=1M seek=1 conv=sparse,notrunc status=none
dd if="$boot" of="$tmp/emmc" bs=1M seek=1 conv=sparse,notrunc status=none
dd if="$secure" of="$tmp/emmc" bs=1M seek=1025 conv=sparse,notrunc status=none

qemu=(qemu-system-riscv64 -m 2048 -nic none -display none -serial stdio -monitor none -bios default -no-reboot)
# The normal kernel forces console=ttyS3. Route virt's only UART to that line.
"${qemu[@]}" -M "virt,dumpdtb=$tmp/virt.dtb"
fdtput -p -t s "$tmp/virt.dtb" /aliases serial3 /soc/serial@10000000

boot_root() {
    local side=$1 disk=$2 part=$3
    shift 3
    local log="$tmp/$side.log"
    "${qemu[@]}" -M virt -kernel "$tmp/$side.Image" "$@" \
        -drive "if=none,id=root,file=$tmp/$disk,format=raw" \
        -device virtio-blk-device,drive=root >"$log" 2>&1 &
    pid=$!
    for ((i=0; i<240; i++)); do
        if grep -Fq "hf106-$side login:" "$log"; then
            grep -m1 -F 'Kernel command line:' "$log"
            grep -m1 -F "EXT4-fs (vda$part): mounted filesystem" "$log"
            grep -m1 -F "hf106-$side login:" "$log"
            kill "$pid"
            wait "$pid" || true
            pid=
            return 0
        fi
        if ! kill -0 "$pid" 2>/dev/null || grep -Fq 'Kernel panic' "$log"; then break; fi
        sleep 1
    done
    tail -60 "$log" >&2
    return 1
}
boot_root normal sata 1 -dtb "$tmp/virt.dtb" -initrd "$tmp/initrd"
boot_root secure emmc 2
echo 'HF106 root filesystems reached login (QEMU virt, virtio disks only)'
