#!/bin/bash
# Invoked by hf106-images.sh inside private user, mount and PID namespaces.
set -euo pipefail
exec 4>&1 1>&2
umask 022
export PATH=/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C DEBIAN_FRONTEND=noninteractive
side=$1
stamp=$2
version=6.6.18-eic7x
uuid=a4c95b9e-4ad6-4fcb-bce6-ae29f8281220
boot_uuid=44b7cb94-f58c-4ba6-bfa4-7d2dce09a3a5
work=$(mktemp -d /tmp/hf106.XXXXXXXX)
cd "$work"
cleanup() {
    cd "$work"
    if mountpoint -q root/boot; then umount root/boot || return; fi
    if mountpoint -q root/proc; then umount root/proc || return; fi
    if mountpoint -q root/dev; then umount -R root/dev || return; fi
    cd /
    rm -rf --one-file-system -- "$work"
}
trap cleanup EXIT
mkdir root inputs
tar -xf - --numeric-owner --exclude='./dev/*' --exclude='dev/*' -C root
tar -xf - --no-same-owner -C inputs <&3
exec 3<&-
mkdir -p root/{dev,proc,boot,etc/default,usr/lib/firmware/eic7x}
# Keep temporary mounts out of the tree when making the filesystem image.
mount -t tmpfs -o mode=0755 tmpfs root/dev
for name in null zero urandom random; do
    touch "root/dev/$name"
    mount --bind "/dev/$name" "root/dev/$name"
done
ln -s /proc/self/fd root/dev/fd
mount --bind /proc root/proc
cp inputs/firmware/* root/usr/lib/firmware/eic7x/
cp inputs/rules/* root/etc/udev/rules.d/
# Do not ship trusted=yes sources, shared host keys or a preassigned machine ID.
if [[ -f root/etc/apt/sources.list ]]; then
    sed -i '/trusted=yes/s/^/# historical snapshot: /' root/etc/apt/sources.list
fi
echo "hf106-$side" >root/etc/hostname
echo "127.0.1.1 hf106-$side" >>root/etc/hosts
chroot root useradd -m -s /bin/bash -G sudo eswin
login=inputs/$side
for user in eswin root; do
    if [[ $user == root && ! -f $login/root.password ]]; then
        chroot root passwd -l root
    else
        { printf '%s:' "$user"; cat "$login/$user.password"; } | chroot root chpasswd
    fi
done
if [[ -f $login/authorized_keys ]]; then
    install -d -m 700 root/home/eswin/.ssh
    install -m 600 "$login/authorized_keys" root/home/eswin/.ssh/authorized_keys
    chroot root chown eswin:eswin /home/eswin/.ssh /home/eswin/.ssh/authorized_keys
fi
# Custom logins are for console/sudo. Never expose a preset password over SSH.
if [[ ! -f $login/generated || -f $login/root.password || -f $login/authorized_keys ]]; then
    test -s root/etc/ssh/sshd_config
    sed -i '1i PermitRootLogin no\nAuthenticationMethods publickey\nPasswordAuthentication no\nKbdInteractiveAuthentication no' root/etc/ssh/sshd_config
fi
install -m 755 inputs/addons/opt/firstboot.sh root/opt/firstboot.sh
cp inputs/addons/opt/firstboot.service root/etc/systemd/system/
chroot root systemctl enable firstboot.service
rm -f root/etc/ssh/ssh_host_*key*
: > root/etc/machine-id
if [[ $side == normal ]]; then
    # Only U-Boot reads eMMC boot. Normal Linux owns SATA and cannot mount eMMC.
    printf 'UUID=%s / ext4 defaults 0 1\n' "$uuid" > root/etc/fstab
    cat >root/etc/default/u-boot <<UBOOT
U_BOOT_PROMPT="2"
U_BOOT_MENU_LABEL="HF106 RockOS (SATA root)"
U_BOOT_PARAMETERS="console=tty3 console=ttyS3,115200 rootfstype=ext4 rootwait rw earlycon"
U_BOOT_ROOT="root=UUID=$uuid"
U_BOOT_FDT_DIR="/dtbs/linux-image-"
UBOOT
    cp -r inputs/penglai-files root/home/eswin/penglai
    chroot root chown -R eswin:eswin /home/eswin/penglai
    chroot root /bin/sh -ec 'command -v taskset; command -v sudo'
    mount -t tmpfs -o mode=0755,size=100M tmpfs root/boot
    cp inputs/kernel.deb root/tmp/kernel.deb
    chroot root /bin/sh -ec 'command -v update-initramfs >/dev/null'
    chroot root dpkg -i /tmp/kernel.deb
    rm root/tmp/kernel.deb
    chroot root u-boot-update
    test -s "root/boot/initrd.img-$version"
    test -s "root/boot/dtbs/linux-image-$version/eswin/eic7700-hifive-premier-p550.dtb"
    grep -q "linux /vmlinuz-$version" root/boot/extlinux/extlinux.conf
    grep -q "initrd /initrd.img-$version" root/boot/extlinux/extlinux.conf
    grep -q "fdtdir /dtbs/linux-image-$version" root/boot/extlinux/extlinux.conf
    cp -a root/boot boot
    umount root/boot
    mkfs.ext4 -q -O ^metadata_csum -U "$boot_uuid" -d boot "boot-HF106-$stamp.ext4" 100M
    prefix=root
    size=5G
else
    echo 'PARTLABEL=secure-root / ext4 errors=remount-ro 0 1' >root/etc/fstab
    # The signed kernel is loaded by the normal host. Only modules are needed on eMMC.
    dpkg-deb -x inputs/kernel.deb inputs/unpacked
    mkdir -p root/usr/lib/modules
    cp -a "inputs/unpacked/lib/modules/$version" root/usr/lib/modules/
    install -m 644 inputs/penglai-files/penglai_secure.ko root/home/eswin/
    prefix=secure-root
    size=4000M
    uuid=$(cat /proc/sys/kernel/random/uuid)
fi
umount root/proc
umount -R root/dev
mkfs.ext4 -q -O ^metadata_csum -U "$uuid" -d root "$prefix-HF106-$stamp.ext4" "$size"
tar cSf - ./*.ext4 >&4
