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
test "$(stat -c %s "$root")" -eq $((5 * 1024 ** 3))
test "$(stat -c %s "$secure")" -eq $((4000 * 1024 ** 2))
for option in BT SERIAL_DEV_BUS CRYPTO_AES CRYPTO_SHA256; do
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
for part in "$root" "$boot"; do
    uuid=$(blkid -p -o value -s UUID "$part")
    grep -Fq "UUID=$uuid " "$tmp/normal.fstab"
    if [[ $part == "$root" ]]; then
        grep -Fq "root=UUID=$uuid " "$tmp/extlinux"
        grep -Fq "root=UUID=$uuid " linux-eswin/.config
    fi
done
grep -q '^/dev/sda1 / ext4 ' "$tmp/secure.fstab"
grep -q '^CONFIG_CMDLINE=.*root=/dev/sda1 .*mem=2G"' secure-linux-eswin/.config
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

for blob, expected in [(normal, {0, 1, 2}), (secure, {3})]:
    nodes = [f'/cpus/cpu@{n}' for n in range(4)]
    online = {int(get(blob, n, 'reg'), 16) for n in nodes if get(blob, n, 'status', 's') == 'okay'}
    assert online == expected, online
    assert get(blob, '/soc/sata@0x50420000', 'status', 's') == ('okay' if blob == secure else 'disabled')
    assert get(blob, '/soc/mbox@50a00000', 'status', 's') == ('okay' if blob == normal else 'disabled')
    assert get(blob, '/soc/mmc@50450000', 'status', 's') == ('okay' if blob == normal else 'disabled')
assert get(normal, '/reserved-memory/reservedtmemory@c0000000', 'reg') == '0 c0000000 0 80000000'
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
assert get(uboot, domains+'trusted-domain', 'next-arg1') == '1 20000000'
for region, base in [('tmem1', '0 c0000000'), ('tmem2', '1 0')]:
    assert get(uboot, domains+region, 'base') == base
    assert get(uboot, domains+region, 'order') == '1e'
print('HF106 image checks passed (offline)')
PY
