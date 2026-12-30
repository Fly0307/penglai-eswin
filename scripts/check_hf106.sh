#!/bin/bash
# Read-only checks against the current HF106 build and one set of ext4 files.
set -euo pipefail
export LC_ALL=C
cd "$(dirname "$0")/../HF106"
stamp=${1:?Supply the image timestamp YYYYMMDD-HHMMSS}
[[ $stamp =~ ^[0-9]{8}-[0-9]{6}$ ]]
boot=output/boot-HF106-$stamp.ext4
root=output/root-HF106-$stamp.ext4
secure=output/secure-root-HF106-$stamp.ext4
version=6.6.18-eic7x
dtb=eic7700-hifive-premier-p550.dtb
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
trap 'echo "Check failed at line $LINENO" >&2' ERR
extract() {
    debugfs -R "dump $2 $tmp/$3" "$1" 2>/dev/null
    test -s "$tmp/$3"
}
for img in "$boot" "$root" "$secure"; do
    e2fsck -fn "$img"
done
test "$(stat -c %s "$boot")" -eq $((100 * 1024 ** 2))
test "$(stat -c %s "$root")" -eq $((5 * 1024 ** 3))
test "$(stat -c %s "$secure")" -eq $((4000 * 1024 ** 2))
grep -qx 'CONFIG_FASTBOOT_FLASH_MMC_DEV=0' uboot-eswin/.config
grep -qx 'CONFIG_INITRAMFS_SOURCE=""' secure-linux-eswin/.config
for config in linux-eswin/.config secure-linux-eswin/.config; do
    for option in CMDLINE_FORCE EFI_PARTITION EXT4_FS; do
        grep -qx "CONFIG_$option=y" "$config"
    done
done
for option in AHCI_ESWIN BLK_DEV_SD BLK_DEV_INITRD; do
    grep -qx "CONFIG_$option=y" linux-eswin/.config
done
for option in MMC_BLOCK MMC_SDHCI_OF_ESWIN BT SERIAL_DEV_BUS CRYPTO_AES CRYPTO_SHA256; do
    grep -qx "CONFIG_$option=y" secure-linux-eswin/.config
done
extract "$boot" "/vmlinuz-$version" vmlinuz
cmp "$tmp/vmlinuz" linux-eswin/arch/riscv/boot/Image.gz
extract "$boot" "/initrd.img-$version" initrd
lsinitramfs "$tmp/initrd" >"$tmp/initrd.list"
grep -qx init "$tmp/initrd.list"
extract "$boot" "/dtbs/linux-image-$version/eswin/$dtb" normal.dtb
cmp "$tmp/normal.dtb" "linux-eswin/arch/riscv/boot/dts/eswin/$dtb"
extract "$boot" /extlinux/extlinux.conf extlinux
extract "$root" /etc/fstab normal.fstab
extract "$secure" /etc/fstab secure.fstab
# U-Boot reads boot from eMMC before the two Linux systems take ownership.
uuid=$(blkid -p -o value -s UUID "$root")
test "$uuid" = a4c95b9e-4ad6-4fcb-bce6-ae29f8281220
test "$(blkid -p -o value -s UUID "$boot")" = 44b7cb94-f58c-4ba6-bfa4-7d2dce09a3a5
test "$(cat "$tmp/normal.fstab")" = "UUID=$uuid / ext4 defaults 0 1"
test "$(cat "$tmp/secure.fstab")" = 'PARTLABEL=secure-root / ext4 errors=remount-ro 0 1'
extract "$root" /etc/default/u-boot menu
grep -Fxq "U_BOOT_ROOT=\"root=UUID=$uuid\"" "$tmp/menu"
grep -Fq "linux /vmlinuz-$version" "$tmp/extlinux"
grep -Fq "initrd /initrd.img-$version" "$tmp/extlinux"
grep -Fq "fdtdir /dtbs/linux-image-$version/" "$tmp/extlinux"
# Every boot menu entry and both forced kernel command lines must agree.
check_root() {
    awk -v root="root=$1" -v pattern="$2" '
        $0 ~ pattern {
            seen++
            count=0
            for (i=1; i<=NF; i++) if ($i ~ /^root=/) {
                if ($i != root) exit 1
                count++
            }
            if (count != 1) exit 1
        }
        END {if (!seen) exit 1}
    ' "$3"
}
check_root "UUID=$uuid" '^[[:space:]]*append[[:space:]]' "$tmp/extlinux"
check_root "UUID=$uuid" '^CONFIG_CMDLINE=' linux-eswin/.config
check_root PARTLABEL=secure-root '^CONFIG_CMDLINE=' secure-linux-eswin/.config
grep -q '^CONFIG_CMDLINE=.*rootfstype=ext4 rootwait rw .*mem=2G"' secure-linux-eswin/.config
for file in host run.sh test.sh get_secretkey penglai_linux.ko penglai_secure.ko ccs-file secure_img.img "$dtb"; do
    extract "$root" "/home/eswin/penglai/$file" "$file"
    cmp "$tmp/$file" "penglai-files/$file"
done
extract "$secure" /home/eswin/penglai_secure.ko secure.ko
cmp "$tmp/secure.ko" "$tmp/penglai_secure.ko"
cmp "$tmp/secure_img.img" secure-linux-eswin/arch/riscv/boot/Image
cmp "$tmp/$dtb" "secure-linux-eswin/arch/riscv/boot/dts/eswin/$dtb"
for side in normal secure; do
    img=$root
    kernel=linux-eswin
    if [[ $side == secure ]]; then img=$secure; kernel=secure-linux-eswin; fi
    extract "$img" "/usr/lib/modules/$version/modules.dep" "$side.dep"
    cmp "$tmp/$side.dep" "$kernel/debian/linux-image/lib/modules/$version/modules.dep"
    extract "$img" /opt/firstboot.sh "$side.firstboot"
    cmp "$tmp/$side.firstboot" ../source/mkimg-eswin/addons/opt/firstboot.sh
done
python3 -I - "$tmp" "$dtb" <<'PY'
import hashlib
import re
import struct
import sys
from pathlib import Path
from subprocess import check_output

tmp = Path(sys.argv[1])
normal, secure = tmp/'normal.dtb', tmp/sys.argv[2]
uboot = Path('output/u-boot.dtb')
fw = Path('output/fw_payload.bin').read_bytes()
assert fw in Path('output/bootloader_HF106.bin').read_bytes()
assert uboot.read_bytes() in fw and Path('output/u-boot.bin').read_bytes() in fw
css = (tmp/'ccs-file').read_bytes()
assert len(css) == 160 and css[96:] in fw

def get(blob, node, prop, kind='x'):
    return check_output(['fdtget', '-t', kind, blob, node, prop], text=True).strip()

assert get(uboot, '/soc/sdhci@50450000', 'status', 's') == 'okay'
for blob, expected in [(normal, {0, 1, 2}), (secure, {3})]:
    nodes = [f'/cpus/cpu@{n}' for n in range(4)]
    online = {int(get(blob, n, 'reg'), 16) for n in nodes if get(blob, n, 'status', 's') == 'okay'}
    assert online == expected, online
    assert get(blob, '/soc/sata@0x50420000', 'status', 's') == ('okay' if blob == normal else 'disabled')
    assert get(blob, '/soc/mbox@50a00000', 'status', 's') == ('okay' if blob == normal else 'disabled')
    assert get(blob, '/soc/mmc@50450000', 'status', 's') == ('okay' if blob == secure else 'disabled')
normal_tee = '/reserved-memory/reservedtmemory@c0000000'
assert get(normal, normal_tee, 'reg') == '0 c0000000 0 80000000'
props = check_output(['fdtget', '-p', normal, normal_tee], text=True).split()
assert 'no-map' not in props and 'reusable' not in props
assert 'status' not in props or get(normal, normal_tee, 'status', 's') == 'okay'
assert get(secure, '/memory@c0000000', 'reg') == '0 c0000000 0 80000000'
assert get(secure, '/memory@80000000', 'status', 's') == 'disabled'
domains = '/chosen/opensbi-domains/'
for domain, ids in [('untrusted-domain', [0, 1, 2]), ('trusted-domain', [3])]:
    cpus = [f'/cpus/cpu@{i}' for i in ids]
    handles = [get(uboot, cpu, 'phandle') for cpu in cpus]
    assert get(uboot, domains+domain, 'possible-harts').split() == handles
    assert get(uboot, domains+domain, 'boot-hart') == handles[0]
    for cpu in cpus:
        assert get(uboot, cpu, 'opensbi-domain') == get(uboot, domains+domain, 'phandle')
# Require the ordinary loader, firmware handoff and signed addresses to agree.
def address(cells):
    high, low = (int(cell, 16) for cell in cells.split())
    return (high << 32) | low

def reg(node):
    hi, lo, size_hi, size_lo = get(secure, '/reserved-memory/'+node, 'reg').split()
    return address(hi+' '+lo), address(size_hi+' '+size_lo)

entry = address(get(uboot, domains+'trusted-domain', 'next-addr'))
dtb_addr = address(get(uboot, domains+'trusted-domain', 'next-arg1'))
assert (entry, dtb_addr) == (0xc0000000, 0x110000000), 'unexpected firmware PC/a1'
run = (tmp/'run.sh').read_text()
for flag, expected in [('-imageaddr', entry), ('-dtbaddr', dtb_addr)]:
    args = re.findall(r'(?<!\S)' + flag + r'\s+(0x[0-9a-fA-F]+)(?!\S)', run)
    assert len(args) == 1 and int(args[0], 16) == expected, (flag, args, hex(expected))

report, report_size = reg('tee-report@100000000')
window, capacity = reg('secure-dtb@110000000')
assert (report, report_size) == (0x100000000, 4096), 'wrong report reservation'
assert (window, capacity) == (dtb_addr, 0x200000), 'DTB reservation differs from a1'
for node in ('tee-report@100000000', 'secure-dtb@110000000'):
    path = '/reserved-memory/'+node
    props = check_output(['fdtget', '-p', secure, path], text=True).split()
    assert 'reusable' not in props and 'no-map' not in props, node
    assert 'status' not in props or get(secure, path, 'status', 's') == 'okay', node

image = (tmp/'secure_img.img').read_bytes()
blob = secure.read_bytes()
assert image[48:53] == b'RISCV', 'expected an uncompressed RISC-V Image'
image_size = struct.unpack_from('<Q', image, 16)[0]  # _end - _start includes BSS
assert 0 < image_size and entry + max(image_size, len(image)) <= report, 'Image overlaps report'
assert report + report_size <= window, 'report overlaps DTB'
assert 0 < len(blob) <= capacity, 'DTB exceeds reserved window'
assert struct.unpack_from('>I', blob, 4)[0] == len(blob), 'unexpected FDT totalsize'

# This profile uses dynamic top-down CMA. Check the expected span here and
# confirm the actual allocator result from the kernel boot log separately.
cma = '/reserved-memory/linux,cma'
assert get(secure, cma, 'alloc-ranges') == get(secure, '/memory@c0000000', 'reg')
cma_size = address(get(secure, cma, 'size'))
assert cma_size == 0x20000000, 'unexpected CMA size'
assert window + capacity <= entry + 0x80000000 - cma_size, 'DTB overlaps expected CMA'

digest = hashlib.new('sm3')
for addr, data in [(entry, image), (dtb_addr, blob)]:
    digest.update(struct.pack('<Q', addr))
    digest.update(data)
assert digest.digest() == css[:32], 'ccs-file hash differs from the deployed bytes and addresses'
print(f'Image {entry:#x}, report {report:#x}, DTB {dtb_addr:#x} ({len(blob)} bytes), SM3 matches')

for region, base in [('tmem1', '0 c0000000'), ('tmem2', '1 0')]:
    assert get(uboot, domains+region, 'base') == base
    assert get(uboot, domains+region, 'order') == '1e'
t1, t2, allmem = [get(uboot, domains+name, 'phandle') for name in ('tmem1', 'tmem2', 'allmem')]
assert get(uboot, domains+'untrusted-domain', 'regions').split() == [t1, '0', t2, '0', allmem, '7']
assert get(uboot, domains+'trusted-domain', 'regions').split() == [allmem, '7']
print('HF106 image checks passed (offline)')
PY
