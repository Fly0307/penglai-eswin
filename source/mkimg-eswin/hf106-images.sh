#!/bin/bash
# Run from HF106/mkimg-eswin. All mount points live in a private namespace.
set -euo pipefail
umask 077
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
python3 -I hf106-login.py "$tmp"
base=${ROCKOS_TAR:-"$tmp/rockos.tar"}
if [[ -z ${ROCKOS_TAR:-} ]]; then
    if [[ ${ALLOW_LEGACY_ROCKOS:-0} != 1 ]]; then
        echo "Provide ROCKOS_TAR or set ALLOW_LEGACY_ROCKOS=1 for the historical unsigned-trust test build." >&2
        exit 1
    fi
    mirror=https://mirror.iscas.ac.cn/rockos/20240830
    mmdebstrap --mode=unshare --architectures=riscv64 --aptopt='Acquire::Retries "2"' \
        --include='ca-certificates cloud-guest-utils network-manager rockos-keyring u-boot-menu sudo initramfs-tools openssh-server vim wget openssh-client iptables systemd-resolved systemd-timesyncd' \
        sid "$base" \
        "deb [trusted=yes] $mirror/rockos-gles/ rockos-gles main" \
        "deb [trusted=yes] $mirror/rockos-media-new/ rockos-media-new main" \
        "deb [trusted=yes] $mirror/rockos-kernels/ rockos-kernels main" \
        "deb [trusted=yes] $mirror/rockos-addons/ rockos-addons main" \
        "deb [trusted=yes] $mirror/rockos-base/ sid main contrib non-free non-free-firmware"
fi
[[ -s "$base" ]] || { echo "Missing RockOS tarball: $base" >&2; exit 1; }
stamp=$(date +%Y%m%d-%H%M%S)
mkdir "$tmp/images"
for side in normal secure; do
    packages=../output
    if [[ $side == secure ]]; then packages+=/secure; fi
    kernels=("$packages"/linux-image-6.6.18-eic7x_*.deb)
    [[ ${#kernels[@]} == 1 && -s ${kernels[0]} ]] || exit 1
    cp "${kernels[0]}" "$tmp/kernel.deb"
    tar cf "$tmp/inputs.tar" addons firmware rules -C ../ penglai-files \
        -C "$tmp" kernel.deb "$side"
    # Pass files on inherited descriptors. The subordinate UID cannot access $HOME.
    mmdebstrap --unshare-helper unshare --mount --pid --fork --mount-proc \
        bash -c "$(cat hf106-root.sh)" hf106-root "$side" "$stamp" \
        < "$base" 3< "$tmp/inputs.tar" | tar -C "$tmp/images" -xf -
    if [[ -f "$tmp/$side/generated" ]]; then
        install -m 600 "$tmp/$side/eswin.password" "$tmp/images/$side-$stamp.password"
    fi
done
for partition in boot root secure-root; do
    img="$tmp/images/$partition-HF106-$stamp.ext4"
    e2fsck -fn "$img"
done
mv "$tmp/images/"* ../output/
