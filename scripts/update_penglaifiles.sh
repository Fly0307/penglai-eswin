#!/bin/bash
set -euo pipefail
: "${WORK_DIR:?Source setenv.sh from the repository root first}"
export CROSS_COMPILE=${CROSS_COMPILE:-riscv64-linux-gnu-}
build="$WORK_DIR/HF106"
out="$WORK_DIR/source/penglai-files"
boot="$build/secure-linux-eswin/debian/linux-image/boot"
dtb=eic7700-hifive-premier-p550.dtb
release=6.6.18-eic7x
key="${PENGLAI_SIGN_KEY:-$WORK_DIR/penglai-selinux-sdk/sign_tool/eswin-test/SM2PrivateKey.pem}"
[[ -s "$key" ]] || { echo "Missing signing key" >&2; exit 1; }
tmp=$(mktemp -d "$build/stage.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
stage="$tmp/files"
mkdir -p "$stage" "$out"
# Do not reuse checked-in libraries or leave objects in the Git checkout.
rsync -a --exclude='*.pem' --exclude='*.a' --exclude='*.o' --exclude='*.ko' \
    "$WORK_DIR"/penglai-selinux-{driver,sdk} "$tmp/"
driver="$tmp/penglai-selinux-driver"
sdk="$tmp/penglai-selinux-sdk"
make -C "$driver" clean
make -C "$driver"
cp "$driver/penglai_linux.ko" "$stage/"
make -C "$driver" clean
make -C "$driver" secure
cp "$driver/penglai_linux.ko" "$stage/penglai_secure.ko"

make -C "$sdk" CC="${CROSS_COMPILE}gcc" AR="${CROSS_COMPILE}ar"
make -C "$sdk/sign_tool" ARCH= CC=gcc AR=ar
cp "$sdk/host/host" "$sdk/get_secretkey/get_secretkey" "$sdk/run.sh" "$stage/"
cp "$boot/dtbs/linux-image-$release/eswin/$dtb" "$stage/"
gzip -dc "$boot/vmlinuz-$release" > "$stage/secure_img.img"
cmp "$stage/secure_img.img" "$build/secure-linux-eswin/arch/riscv/boot/Image"
cat >"$stage/test.sh" <<'TEST'
#!/bin/bash
set -e
cd "$(dirname "$0")"
exec ./host attest -nonce "${1:-0x1234}"
TEST
chmod +x "$stage/"*.sh
"$sdk/sign_tool/penglai_sign" sign -image "$stage/secure_img.img" -imageaddr 0xc0000000 \
    -dtb "$stage/$dtb" -dtbaddr 0x110000000 -key "$key" -out "$stage/ccs-file"
test "$(stat -c %s "$stage/ccs-file")" = 160
cp -a "$stage/." "$out/"
