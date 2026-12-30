# HF106 P550 双 Linux 复现指南

适用 `p550/3plus1-2g-sata-root`（从 `p550/3plus1-2g` 的 `7df6a19` 分出），硬件为 16 GiB HF106。普通系统使用 hart 0–2 和 SATA，安全系统使用 hart 3、2 GiB RAM 和 eMMC。验收时应在两个串口分别登录并核实实际根设备。

## 1. 先决定要不要制作 rootfs

自行构建时，`make_all` 中的 `make_minimal_images` 会同时生成普通 boot、普通 root 和安全 root。已拿到本分支成套镜像时直接从第 4 节开始。无需另找旧版 `rootfs.cpio.gz`。

**原分支 Seafile 发布包（包括 `20261230-211317`）使用 eMMC 普通根、SATA 安全根，切勿按本文刷入。** 新布局需要新的两套 DTB、内核、签名和挂载表。默认两侧使用 `eswin` 用户，密码分别在同批次的 `normal-T.password`、`secure-T.password` 中。请单独安全交付，断网首次登录后分别执行 `passwd`。旧发布包的固定口令与测试公钥授权不适用。

**先做回退准备。** 记录原 SPI、U-Boot 环境和启动顺序，备份 eMMC GPT、boot、普通根及业务数据并核验恢复方法。关机断电拆下原安全 SATA 盘，后续用另一块盘。新版普通侧可访问整块 SATA。不要把旧安全盘接入新版普通系统，也不要让两侧同时驱动同一个控制器。

### 其他部署场景

| 手头有什么                                        | 建议操作                                                                                          |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| 只有源码和一块空 SATA 盘                          | 从第 2 节开始，准备 RockOS 基础包，构建后分别写入 SPI、eMMC 和 SATA                               |
| 有同一批固件、三个 ext4、校验清单及本批次登录说明 | 跳到第 4 节校验与烧录，不需要源码和 base.tar                                                      |
| 固件、两套内核及打包目录完整，只有安全根镜像缺失  | 指定基础包后执行 `make_minimal_images`。它会重做三个镜像，默认重新生成口令，保留旧批次。详见第 3 节 |
| 已有需保留数据的安全盘                    | 不要覆盖。先分离原盘，按第 9 节迁移业务。更换内核参照第 8 节      |
| 目标是恢复原来服务器、隔离目录和用户数据          | 看第 9 节。旧业务环境还依赖第二分区、交换区和专用服务，不能由最小镜像自动恢复                     |

### 启动时各文件在哪里

```text
SPI NOR   bootloader_HF106.bin
          └─ OpenSBI + U-Boot，普通 hart 0 冷启动，安全 hart 3 等待
eMMC      boot → extlinux、普通内核、普通 initramfs、普通 DTB
SATA      root → 普通系统 /home/eswin/penglai/run.sh
                 └─ host + 驱动加载 secure_img.img、DTB 和 ccs-file
                    └─ hart 3 度量并验签，通过后进入安全内核
eMMC      GPT 分区 secure-root → ext4 → /sbin/init → 安全系统登录
```

U-Boot 从 eMMC 的 `boot` 读取普通内核、initramfs 和 DTB。普通内核启用 ESWIN AHCI、SCSI 磁盘和 ext4，禁用板载 eMMC 节点。initramfs 按文件系统 UUID 找到 SATA 普通根。普通 `/etc/fstab` 仅挂载根。普通侧运行中的 `/boot` 位于 SATA，更新它不会改变 eMMC 引导分区。不要在普通侧启用 eMMC swap 或数据分区。

`secure_img.img` 是解压后的安全内核 Image。安全 DTB 在 `0x110000000`，内核在 `0xc0000000`。安全内核使用 `CONFIG_INITRAMFS_SOURCE=""`、`CONFIG_CMDLINE_FORCE=y` 和 `root=PARTLABEL=secure-root rootfstype=ext4 rootwait rw … mem=2G`。ESWIN SDHCI、MMC 块设备、GPT 与 ext4 均内建。内核按 [GPT 分区名](../source/secure-linux-eswin/block/early-lookup.c) 找根，无需预判 mmcblk 编号。安全系统可以看到 eMMC 上的其他分区，包括普通引导文件，默认挂载表只挂载安全根。当前度量覆盖安全内核、DTB 和相应地址，**不覆盖根文件系统内容**。

## 2. 从零准备构建机

建议在独立的 Ubuntu 22.04 x86-64 测试机用普通用户和 Bash 操作，工作路径不含空格。准备足够的源码、内核编译与临时空间。先检查 `df -h . /tmp` 和 `df -i . /tmp`。板端准备两路串口、支持数据传输的 USB 线、ext4 U 盘、独立备用 SATA 盘和可将 SATA 盘接到主机的转接器。首次测试不要接载有业务数据的硬盘。

### 2.1 依赖和源码

```bash
sudo apt update
sudo apt install git bash rsync build-essential gcc-riscv64-linux-gnu \
  binutils-riscv64-linux-gnu libc6-dev-riscv64-cross bc bison flex \
  libssl-dev libelf-dev libncurses-dev gawk debhelper dpkg-dev fakeroot \
  device-tree-compiler kmod cpio gzip openssl openssh-client ca-certificates python3 \
  python3-setuptools swig u-boot-tools mmdebstrap uidmap qemu-user-static \
  binfmt-support util-linux e2fsprogs tar initramfs-tools-core file xz-utils \
  zstd fastboot parted
# 可选，用于早期启动测试
sudo apt install qemu-system-misc fdisk

# 远端发布主仓库及两个内核分支后使用。已有配套检出时从子模块检查开始。
git clone --branch p550/3plus1-2g-sata-root https://github.com/Fly0307/penglai-eswin.git hf106-lab
cd hf106-lab
git submodule update --init --recursive --jobs 4
git rev-parse HEAD
git submodule status --recursive
```

四行子模块状态应以空格开头。核对普通内核 `a6973674b7c6`、安全内核 `bbd0dd5e6fa1`、OpenSBI `46fee46`、U-Boot `1029fc7954`。跟随分支时请重新核对地址和介质。禁止混用 main 旧配置或叠加早期 3+1 补丁。

```bash
export CROSS_COMPILE=riscv64-linux-gnu-
export JOBS=8
source ./setenv.sh          # 输入 4，选择 HF106
echo "$WORK_DIR $board_name"
"${CROSS_COMPILE}gcc" -dumpmachine
"${CROSS_COMPILE}gcc" -dumpfullversion
cat /proc/sys/fs/binfmt_misc/qemu-riscv64
mmdebstrap --unshare-helper id
python3 -c 'import hashlib; hashlib.new("sm3")'
```

参考机用 GCC 11.4。确认板型为 HF106、编译目标为 RISC-V Linux、binfmt 显示 enabled 且有 F 标记、命名空间内显示 uid 和 gid 为 0。若映射失败，检查 `/etc/subuid`、`/etc/subgid`、newuidmap、newgidmap 和宿主机的用户命名空间策略。容器可能无法执行这些操作。请回到已配置的构建机，勿用 sudo 跑整个构建。下面沿用同一 Bash 会话。

### 2.2 二选一准备 RockOS

**A. 复用团队核验过的 tar。** 仓库不含该文件。它是 riscv64 根目录 tar，顶层直接包含 etc、usr 等，保留数字 UID/GID，含 systemd、sudo、util-linux、OpenSSH、initramfs-tools 和 u-boot-menu，不预装板级内核或 eswin 账户。请通过独立渠道取得可信摘要。不要把 ext4、Partclone 或 CPIO 改名成 tar。

```bash
unset ALLOW_LEGACY_ROCKOS
export ROCKOS_TAR=/absolute/path/to/base.tar
sha256sum "$ROCKOS_TAR"
tar -tf "$ROCKOS_TAR" | sed -n '1,12p'
```

**B. 没有任何 tar 时，从历史源创建。** 只限与业务网络隔离、可丢弃的实验构建环境，按需开放镜像站访问。此路径使用 `trusted=yes`，无法依靠软件源签名确认包的真实性。请勿作为生产镜像的信任来源。需要可信供应链时，使用经核验的签名源和方式 A。

```bash
unset ROCKOS_TAR
export ALLOW_LEGACY_ROCKOS=1
```

如需自定义账号请先完成下节，否则直接执行第 3 节。仓库的 `hf106-images.sh` 会调用 [mmdebstrap](https://manpages.debian.org/unstable/mmdebstrap/mmdebstrap.1.en.html)，使用 riscv64、sid 和 RockOS 20240830 的 base、gles、media-new、kernels、addons 五个仓库，退出时清理临时 tar。想留存 tar 供下一次离线制镜，改用 [readme.txt 末尾的缓存命令](../source/mkimg-eswin/readme.txt)，确认完成后按 A 使用。记录 tar 的 SHA256、提交与工具链版本。索引或软件包失效时请向团队取已核验的缓存，不要混用其他版本的包。

### 自定义登录和 SSH

**两侧都用 `eswin` 登录，sudo 提示时输入该侧 `eswin` 的当前密码。** 默认各生成一份随机密码，锁定 root 密码登录，不安装 SSH 用户公钥。需要预设时，在 `make_all` 或 `make_minimal_images` 前将 `HF106_LOGIN_DIR` 指向仓库外的专用绝对路径。按需创建下表中的文件。

| 普通侧 UART3 | 安全侧 UART0 | 用途 |
|---|---|---|
| `normal.password` | `secure.password` | 对应侧的 `eswin` 登录和 sudo 密码。只有未指定的那一侧会生成 `HF106/output/<侧名>-T.password` |
| `normal.root.password` | `secure.root.password` | 可选的本地 root 密码，缺省保持锁定。日常管理用 `sudo -i` 即可 |
| `normal.pub` | `secure.pub` | 各一行 OpenSSH Ed25519 或 RSA 登录公钥，写入该侧 `/home/eswin/.ssh/authorized_keys` |

**只要为某一侧提供表中任一文件，该侧就只接受公钥 SSH 登录并禁止 root 远程登录。** 如果只设密码，先用串口登录，再安装公钥。密码文件权限为 0600，只写一行非空密码，不含冒号，最长 256 字节。脚本不会再次导出指定的密码。配置目录中不要放私钥、其他文件或符号链接。

以下示例在构建机的 Bash 中分别设置两侧登录密码，为两侧安装同一个仓库测试公钥。密码由终端交互读取。若确需本地 root 密码，在循环列表中增加 `normal.root` 或 `secure.root`。

```bash
cd "$WORK_DIR"
test -f source/mkimg-eswin/hf106-login.py
HF106_LOGIN_DIR=$(mktemp -d "$HOME/hf106-login.XXXXXXXX")
export HF106_LOGIN_DIR
(
  set -eu
  test -d "${HF106_LOGIN_DIR:?}"
  umask 077
  for side in normal secure; do
    IFS= read -rs -p "设置 $side 密码 " secret
    echo
    printf '%s\n' "$secret" > "$HF106_LOGIN_DIR/$side.password"
    unset secret
    install -m 600 secure_rsa.pub "$HF106_LOGIN_DIR/$side.pub"
  done
)
```

**仅在隔离测试网使用仓库密钥。** `secure_rsa` 是带口令的 SSH 客户端私钥，公钥 `secure_rsa.pub` 的指纹为 `SHA256:yZHvMvmOXtVXiXHQxZwiv+37uEacsSd3ouVQqnzYixw`。私钥只留在发起连接的客户端。它的解锁口令独立于板上密码。请在制镜前用下列命令确认能解锁并比对两行指纹。没有口令时，请直接换用自己的 SSH 密钥。固件验签使用的 SM2 密钥和首次启动生成的 SSH 主机密钥都不用于用户登录。

```bash
client_dir=$(mktemp -d "$HOME/hf106-client.XXXXXXXX")
install -m 600 "$WORK_DIR/secure_rsa" "$client_dir/test-key"
ssh-keygen -y -f "$client_dir/test-key" | ssh-keygen -lf -
ssh-keygen -lf "$HF106_LOGIN_DIR/secure.pub"
```

若要预装个人公钥，在客户端生成个人密钥对，把公钥分别复制到配置目录覆盖 `normal.pub` 和 `secure.pub`。按[第 7 节](#ssh-连接与换钥)核对指纹。构建完成后执行 `unset HF106_LOGIN_DIR`，防止下次沿用测试配置。

## 3. 制作并检查镜像

```bash
cd "$WORK_DIR"
make_all
```

也可以分步定位故障，两种入口选一个即可。每步成功再继续，两个内核打包共用父目录，不要并行运行。

```bash
cd "$WORK_DIR"
make_bootchain && make_kernel && make_secure_kernel && make_minimal_images
```

| 阶段                                   | 实际工作与检查点                                                                                                                                                                   |
| -------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `make_bootchain`                     | 生成 U-Boot、OpenSBI 载荷，经厂商 nsign 生成 `bootloader_HF106.bin`                                                                                                              |
| `make_kernel`                        | 普通 `eic7700_TUN_defconfig`，包输出到 `HF106/output/`                                                                                                                         |
| `make_secure_kernel`                 | 安全 `eic7700_defconfig`，包在 `HF106/output/secure/`。此时尚无安全根镜像                                                                                                      |
| `scripts/update_penglaifiles.sh`     | 最后一步自动调用。为两侧编译各自模块，构建 host 和签名工具，提取安全 Image、DTB，生成 160 字节 ccs-file                                                                            |
| `source/mkimg-eswin/hf106-images.sh` | 依次使用同一 base.tar 和各自唯一的 linux-image deb，按配置设置两侧初始口令，再检查三个 ext4                                                                                              |
| `source/mkimg-eswin/hf106-root.sh`   | 为两侧分别解包、创建用户和 fstab。普通侧安装内核包、生成 initramfs 和 extlinux。安全侧提取匹配模块，安装 `/home/eswin/penglai_secure.ko`，用 `mkfs.ext4 -d` 填充 4000 MiB 镜像 |

仅重做文件系统时，保留两套内核的构建树（含 debian 打包目录）、对应 deb、固件及签名环境，再执行 `cd "$WORK_DIR" && make_minimal_images`。**只拿到两个 deb 不足以运行该入口。** 它还会重新生成签名和普通侧文件。切换源码或内核配置请使用新检出。不要运行旧入口 `make_secure_boot`、`mkrootfs_minimal.sh` 或 `update_dtb.sh`。

构建成功后，从三个文件名选择相同时间戳 T。在提示处输入实际时间戳。不要把 `*.password` 的内容粘贴进工单或日志。

```bash
cd "$WORK_DIR"
ls -lh HF106/output/*.ext4
read -r -p "镜像时间戳 YYYYMMDD-HHMMSS " T
bash scripts/check_hf106.sh "$T"
# 可选，仅验证早期 RAM、DTB、证明页和 CMA
bash scripts/check_hf106_early.sh "$T"
# 可选，分别用制成的两个根镜像启动到登录提示
bash scripts/check_hf106_roots.sh "$T"
```

第一项应输出 `HF106 image checks passed (offline)`，需完整构建目录。第二项用板级安全 DTB 检查早期内存。第三项需 `sfdisk`、QEMU 和支持稀疏文件的临时目录。脚本从成品提取内核和普通 initramfs，创建临时 GPT 磁盘，把普通根副本扩至 8 GiB，分别以 UUID 和 PARTLABEL 启动。观察 `hf106-normal login:` 和 `hf106-secure login:`。两个测试使用 QEMU virt，第三项使用虚拟机设备树和 virtio 磁盘。均无法验证实板的 U-Boot 引导、SATA、eMMC 和验签。

建议构建人员另存四个文件的校验清单，随文件交付，并独立传递可信摘要和两份口令。以下步骤不会自动收集私钥或口令。

```bash
cd "$WORK_DIR/HF106/output"
sha256sum bootloader_HF106.bin "boot-HF106-$T.ext4" \
  "root-HF106-$T.ext4" "secure-root-HF106-$T.ext4" > "SHA256SUMS-$T"
```

固件文件名没有时间戳，每次重新编译都可能覆盖。按批次归档。默认使用仓库测试签名材料，仅供实验。若另设 `PENGLAI_SIGN_KEY`，要保证固件中授权的公钥与之配套。

## 4. 写盘前逐项对照

| 文件                         | 写入目标                          |   最小容量 | 启动后用途                       |
| ---------------------------- | --------------------------------- | ---------: | -------------------------------- |
| `bootloader_HF106.bin`     | Boot SPI NOR，由厂商 es_burn 写入 | 按板级布局 | 固件与域配置                     |
| `boot-HF106-T.ext4`        | eMMC 的 `boot` 分区             |    100 MiB | U-Boot 读取普通启动文件                 |
| `root-HF106-T.ext4`        | SATA 盘的第 1 分区             |      5 GiB | 普通侧 `/`，含签名后的安全载荷 |
| `secure-root-HF106-T.ext4` | eMMC 的 `secure-root` 分区           |   4000 MiB | 安全侧 `/`                     |

**三个 ext4 都是分区镜像，没有整盘分区表。** 禁止将 ext4 直接写入整盘。旧命令 `fastboot flash root` 目标为 eMMC，不能用来写 SATA。仅在已确认 GPT 分区名和容量后按 6.4 操作。安全侧 2 GiB 是 RAM 容量，4000 MiB 是文件系统大小。

在 Linux 烧录主机进入本批次文件所在目录。后续步骤使用同一个 Bash 会话。重新打开终端时，先恢复本节的批次和路径变量。使用预编译文件时请先核对来源及摘要。任何检查失败都先停止。

```bash
read -r -p "镜像时间戳 YYYYMMDD-HHMMSS " T
OUT=$PWD
BOOT="$OUT/boot-HF106-$T.ext4"
ROOT="$OUT/root-HF106-$T.ext4"
SEC="$OUT/secure-root-HF106-$T.ext4"
(
  set -eu
  sha256sum -c "SHA256SUMS-$T"
  stat -c '%n %s' bootloader_HF106.bin "$BOOT" "$ROOT" "$SEC"
  for img in "$BOOT" "$ROOT" "$SEC"; do
    e2fsck -fn "$img"
    blkid -p "$img"
  done
  debugfs -R 'cat /extlinux/extlinux.conf' "$BOOT"
  debugfs -R 'cat /etc/fstab' "$ROOT"
  debugfs -R 'cat /etc/fstab' "$SEC"
  debugfs -R 'stat /usr/lib/systemd/systemd' "$SEC"
  debugfs -R 'stat /usr/lib/modules/6.6.18-eic7x/modules.dep' "$SEC"
  debugfs -R 'cat /home/eswin/penglai/run.sh' "$ROOT"
)
```

普通 boot 文件系统 UUID 为 `44b7cb94-f58c-4ba6-bfa4-7d2dce09a3a5`，root 为 `a4c95b9e-4ad6-4fcb-bce6-ae29f8281220`。安全根 UUID 随机制成，fstab 使用 `PARTLABEL=secure-root`。GPT 的 PARTLABEL、PARTUUID 和 ext4 的 LABEL、UUID 分别独立。写入分区镜像不会改变 GPT 名称。普通根的 extlinux 与内核强制参数必须一致。先保存原固件、U-Boot 环境、原分区表和各分区数据，并确认有可用恢复介质。已有系统的板子先分别记录 `lsblk -f`、`findmnt /`、`findmnt /boot` 和 `cat /proc/cmdline`。

## 5. 给普通系统准备 SATA

在 **Linux 烧录主机** 上操作。建议只接一块空白备用 SATA 盘。主机看到的设备名取决于转接器，请按磁盘序列号确认目标。硬盘拔插前先正常卸载并断电。

### 5.1 识别盘，准备第一分区

```bash
lsblk -o NAME,PATH,MODEL,SERIAL,TRAN,SIZE,TYPE,FSTYPE,MOUNTPOINTS
ls -l /dev/disk/by-id/
findmnt /
swapon --show
```

按序列号和容量确定目标。主机系统盘、挂载中的磁盘、在用的 swap、LVM、RAID 或加密卷都不能使用。已有合适第一分区的专用测试盘直接跳到 5.2。想保留旧数据时不要写该盘。

**仅对确认空白、可清空的备用盘**，在主机运行 `sudo parted /dev/disk/by-id/实际整盘ID` 进入交互界面，先用 `print` 再核对型号和容量。以下示例要求容量大于 8193 MiB。`mklabel gpt` 会替换已有分区表，逐行执行。

```text
print
mklabel gpt
mkpart normal-root ext4 1MiB 8193MiB
print
quit
```

上例得到 8 GiB 的第一分区，剩余容量保留。如需 100 GiB，先确认空盘容量大于 102401 MiB，再将上例的结束位置 `8193MiB` 改为 `102401MiB`。当前最小系统不依赖 sda2 或 sda3。不用另外格式化。若分区未出现，等待 udev 或断开后重接，重新识别设备。

### 5.2 写第一分区并回读

以下命令沿用第 4 节 `ROOT`。把两个目标改为 `/dev/disk/by-id/` 下同一设备的整盘和 `-part1` 链接。核实设备名、容量、父盘、分区号、挂载状态和备份。写入会覆盖该分区原文件系统。先执行只读检查。

```bash
DISK=/dev/disk/by-id/替换为备用整盘ID
PART=/dev/disk/by-id/替换为备用整盘ID-part1
lsblk -o NAME,PATH,MODEL,SERIAL,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$DISK"
sudo parted "$DISK" unit MiB print
sudo blockdev --getsize64 "$PART"
stat -c %s "$ROOT"
```

在主机上核对镜像名称以 root-HF106 开头，确认没有挂载该盘的任何分区，且 `PART` 至少 5368709120 字节。下列保护检查不能判断盘中数据是否有价值。只有确认目标可覆盖，才执行整个子 shell。

```bash
(
  set -euo pipefail
  test -b "$DISK" && test -b "$PART" && test -f "$ROOT" || exit 1
  test "$(lsblk -dnro TYPE "$DISK")" = disk
  test "$(lsblk -dnro TYPE "$PART")" = part
  test "$(lsblk -dnro PKNAME "$PART")" = "$(basename "$(readlink -f "$DISK")")"
  test "$(cat "/sys/class/block/$(basename "$(readlink -f "$PART")")/partition")" = 1
  mounted=$(lsblk -nr -o MOUNTPOINTS "$DISK" | tr -d '[:space:]')
  test -z "$mounted"
  bytes=$(stat -c %s "$ROOT")
  test "$bytes" = 5368709120
  test "$(blkid -p -s UUID -o value "$ROOT")" = a4c95b9e-4ad6-4fcb-bce6-ae29f8281220
  test "$(sudo blockdev --getsize64 "$PART")" -ge "$bytes"
  sudo dd if="$ROOT" of="$PART" bs=4M conv=fsync status=progress
  sudo cmp -n "$bytes" "$ROOT" "$PART"
  sudo e2fsck -fn "$PART"
)
```

`cmp` 成功时无输出。确认整个命令块退出状态为 0，才能继续。需要使用第一分区的全部容量时，先做 5.3，再按 5.4 接回开发板。保留 5 GiB 文件系统可直接跳到 5.4。

### 5.3 烧录后离线扩容

**本分支首次启动不会自动扩容。** 写入后 ext4 仍为 5 GiB。若按 5.1 建了 8 GiB 的第一分区，可以将 ext4 扩到约 8 GiB。如需更大容量，在 5.1 创建空盘分区时就要留足空间。[resize2fs](https://man7.org/linux/man-pages/man8/resize2fs.8.html) 省略大小时会使用当前分区的全部容量，不会修改分区表、占用分区外的空间或合并第二分区。

只在 **Linux 烧录主机** 上对刚写入并通过 5.2 回读的 SATA 第一分区操作。在交互式 Bash 终端中沿用 5.2 的 `DISK`、`PART`、`ROOT`，再次核对磁盘序列号和分区编号。确保已有备份、供电稳定、目标盘未被使用。如果桌面自动挂载了目标分区，先安全卸载并重新检查。**不要在运行中的普通系统上对已挂载的根分区执行 [e2fsck](https://man7.org/linux/man-pages/man8/e2fsck.8.html)。**

```bash
lsblk -o NAME,PATH,MODEL,SERIAL,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$DISK"
sudo blockdev --getsize64 "$PART"
```

确认 `PART` 指向该盘的 `-part1`，且容量大于 5368709120 字节，再执行整个命令块。若检查失败或提示需要修复，停止操作，核实目标及镜像，不要强制扩容。

```bash
(
  set -euo pipefail
  test -b "$DISK"
  test -b "$PART"
  test "$(lsblk -dnro TYPE "$DISK")" = disk
  test "$(lsblk -dnro TYPE "$PART")" = part
  test "$(lsblk -dnro PKNAME "$PART")" = "$(basename "$(readlink -f "$DISK")")"
  test "$(cat "/sys/class/block/$(basename "$(readlink -f "$PART")")/partition")" = 1
  mounted=$(lsblk -nr -o MOUNTPOINTS "$DISK" | tr -d '[:space:]')
  test -z "$mounted"
  test "$(sudo blockdev --getsize64 "$PART")" -gt 5368709120
  test "$(sudo blkid -p -s TYPE -o value "$PART")" = ext4
  uuid=$(blkid -p -s UUID -o value "$ROOT")
  test -n "$uuid"
  test "$(sudo blkid -p -s UUID -o value "$PART")" = "$uuid"

  sudo e2fsck -f "$PART"
  sudo resize2fs "$PART"
  sudo e2fsck -fn "$PART"
  sudo env LC_ALL=C dumpe2fs -h "$PART" | grep -E '^(Block count|Block size):'
)
```

确认复检无错误，`Block count × Block size` 应接近 `blockdev --getsize64` 显示的分区字节数。以 8 GiB 分区为例，扩容后为 `2097152 × 4096 = 8589934592` 字节。`e2fsck -f` 可能优化目录，扩容也会修改文件系统元数据，因此原镜像的逐字节比对必须在 5.2 完成。不要重新执行 5.2，否则会覆盖扩容结果和新增数据。

### 5.4 接回开发板

完成检查后，安全弹出硬盘，断电接到板载 SATA。第一次启动只接这块 SATA 盘，拔下不需要的 USB 存储，避免磁盘枚举改变。进入普通系统后按第 7 节确认根挂载和实际容量。

## 6. 固件与 eMMC 引导及安全根

以下命令按 ESWIN《开发板入门指南 HF106》正文 6.2、图 6-7、6-13 至 6-23，以及《开发板镜像安装与升级手册》v1.2 第 2–4 章整理。请先核对实际板卡版本、接线和拨码方向。厂商手册的地址和分区示例可能来自其他固件。**本分支普通域不能使用 `0x100000000` 作为下载缓冲区，该地址在安全预留内。**

### 6.1 进入 U-Boot

连接 Debug UART / UART3 和安全侧 UART0，均使用 115200、8N1、无流控。打开两路日志。Bootsel 按 BOOT_SEL3 到 BOOT_SEL0 排列，手册示例的 ON 表示 0，请以板上丝印和该版手册为准。断电后再切换。

- **已有可用 U-Boot**。从 SPI NOR 模式 `0010` 启动，倒计时按键进入命令行。若已确认运行同一批 3+1 固件，可跳过 6.2。
- **SPI 为空或无法启动**。用匹配该板的厂商 USB 恢复流程。断电选 USB Boot `0011`，Debug UART 和 USB0 接主机，USB1 插入存有固件的 ext4 U 盘。上电后按手册图 6-12～6-14 识别主机新出现的 ROM 下载卷，复制匹配的引导镜像到挂载卷根目录（手册示例文件名为 `nsign_bootloader_secboot_ddr.bin`，以实际 ROM 配套包为准），刷新并卸载，等待串口出现 U-Boot 提示符。这个临时下载步骤不等于写好 SPI。没有出现下载卷、ROM 拒绝镜像或板型不同，先用该板的官方恢复包恢复 U-Boot，避免猜测偏移裸写。

先记录 `version`、`env print`、`mmc list`、`mmc part`，并确认 `help es_burn`、`help ext4load` 和 `help fastboot` 可用。环境输出可能含设备标识，请妥善保存。

### 6.2 更新 SPI NOR

在主机把本批次 `bootloader_HF106.bin` 复制到 ext4 U 盘第一分区根目录，校验复制前后文件摘要一致，安全卸载并插入 USB1。U 盘不要带自动升级脚本或重分区标记。下面假设 U-Boot 枚举为 `usb 0:1`。**板端 U-Boot** 逐行执行，先检查文件。

```text
usb reset
ls usb 0:1 /
ext4load usb 0:1 0x90000000 bootloader_HF106.bin
echo ${filesize}
```

核对读入字节数与主机 `stat` 一致（`filesize` 为十六进制），确保没有读取错误，且当前 U-Boot 允许该缓冲地址。只在明确支持厂商 `es_burn write addr flash` 且有恢复路径时执行下面这条写入命令。

```text
es_burn write 0x90000000 flash
```

全程保持供电，核对各段写入结果与 `bootloader write OK`。完成后断电，拔出 U 盘，切回 SPI `0010`，上电再次中断自动启动。应看到 `[Penglai] cold boot hart 0, secure boot hart 3`，确认新版固件已经运行。旧 SPI 环境可能仍有效，先比较 `env print bootcmd fdtfile`，不要盲目重置或保存环境。

### 6.3 检查 eMMC 分区

**板端 U-Boot** 先读后写。确认 eMMC 是 MMC 0。

```text
mmc list
mmc dev 0
mmc info
mmc part
env print emmc_dev partitions gpt_partition
```

目标为 eMMC 用户区中的 GPT 分区 `boot`（至少 100 MiB）与 `secure-root`（至少 4000 MiB）。名称区分大小写，每个名称只能出现一次。`boot` 与硬件 boot0/boot1 区域无关。先核实备份与恢复介质。

**已有分区表时优先保留。** 两个分区已有且允许覆盖，可跳到 6.4。如需保留原普通根，优先选择独立的空闲分区。也可在备份后有意复用旧普通根，但之后写入会覆盖旧系统。本版 U-Boot 没有启用 `gpt rename`。在可访问 eMMC 的独立救援 Linux 中，确认所有目标分区均未挂载、未用作 swap 或其他存储，使用 `lsblk -o NAME,SIZE,TYPE,FSTYPE,PARTLABEL,PARTUUID,MOUNTPOINTS` 及 `sudo parted /dev/实际eMMC整盘 print` 核实设备、分区号和起止位置。对确认可用的 Linux 文件系统分区，在 parted 交互界面执行 `name 实际分区号 secure-root`，再 `print` 复核。不要改原分区起止位置，不要将 swap 直接改名复用。无合适空间时请先规划迁移。仅修改 ext4 卷标无法满足内核的 PARTLABEL 条件。

**只有已备份且允许清空整盘的测试 eMMC 才能新建 GPT。** 原固件的 [默认模板](../source/uboot-eswin/include/configs/hifive_premier_p550.h) 仍使用 `root`。不要运行旧的 `run gpt_partition`。下面是容量至少 8 GiB 的空白测试板示例，使用本版 U-Boot 支持的随机 GPT GUID。先确认 MMC 0、`help gpt` 和临时变量内容。此处无须保存环境。

```text
env set hf106_parts 'name=boot,start=1MiB,size=1024MiB,type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B;name=secure-root,size=-,type=0FC63DAF-8483-4772-8E79-3D69D8477DE4;'
env print hf106_parts
```

以下命令会替换 MMC 0 整张分区表，分配 1 GiB 给 boot，余量给安全根。确认目标可清空后才逐条执行。

```text
gpt write mmc 0 ${hf106_parts}
mmc rescan
mmc part
```

无论采用哪种方法，回到 U-Boot 复核 GPT、大小和所选设备，并检查 `env print fastboot_partition_alias_boot fastboot_partition_alias_secure-root`。变量未定义表示未设置别名。如有重定向或分区名不符，停止烧录。新 firstboot 只生成 SSH 主机密钥，不会自动改分区或扩容。

### 6.4 用 USB Fastboot 写 eMMC

用数据线将 USB0 接到主机。板端输入 `fastboot usb 0`。本分支默认目标是 MMC 0，[U-Boot Fastboot](https://docs.u-boot.org/en/latest/android/fastboot.html) 按 GPT 分区名匹配。回到第 4 节的 **Linux 烧录主机**，先执行 `fastboot devices`，只保留目标板，检查序列号。以下示例限单板。主机无 USB 权限时请先配置设备权限。

```bash
fastboot devices
fastboot getvar max-download-size
fastboot getvar partition-size:boot
fastboot getvar partition-size:secure-root
```

个别固件不支持全部 getvar，请回到 `mmc part` 核对。目标或容量不明时停止。本版 Fastboot 缓冲区为 256 MiB，主机用 `-S 128M` 分块传输大镜像。确认目标后逐条执行，前一条成功才继续。

```bash
fastboot -S 128M flash secure-root "$SEC"
fastboot -S 128M flash boot "$BOOT"
```

检查主机所有分块均为 OKAY，板端无写入错误。完成后用 `fastboot reboot` 重启，或按板端提示退出 Fastboot 后在 U-Boot 执行 `boot`。使用 SPI 启动，拔下多余启动介质。若固件不接受稀疏分块，停止并核对厂商客户端和 U-Boot 版本，避免将整个镜像载入安全域地址。核对串口实际从 eMMC boot 读取 extlinux、内核、initramfs 和普通 DTB。若有其他引导介质或历史环境抢先启动，先中止并核对启动顺序。安全根如需使用更大的分区，可从救援环境离线扩容，仅操作已核实、未挂载的 eMMC `secure-root`。第 5 节的脚本只适用于 SATA 普通根。

## 7. 登录、启动与验收

**UART3 普通系统**。看到 `hf106-normal` 后以 `eswin` 登录。使用预设的普通侧密码或 `normal-T.password` 中的随机密码。先改密。安全 Linux 此时尚未启动，UART0 没有登录提示是正常的。

```bash
passwd
hostname
cat /proc/cmdline
findmnt -no SOURCE,MAJ:MIN,FSTYPE,OPTIONS /
findmnt -M /boot
lsblk -o NAME,MAJ:MIN,SIZE,FSTYPE,UUID,PARTLABEL,MOUNTPOINTS
df -hT /
swapon --show
sudo dmesg | grep -Ei 'ahci|ata[0-9]|mounted root|EXT4-fs'
```

普通根应位于 SATA，UUID 与第 4 节一致。`findmnt -M /boot` 应无输出并返回 1。核对 SATA 分区和 `df` 容量，确认没有探测到板载 eMMC、没有使用其交换区。SD 卡可能也使用 mmcblk 编号。若看到原安全盘、意外挂载或存储错误，停止操作。检查通过后再继续。

```bash
grep -E '^(processor|hart)' /proc/cpuinfo
cd /home/eswin/penglai
ls -lh
cat run.sh
./run.sh
```

检查目录中有 `host`、`penglai_linux.ko`、`secure_img.img`、`eic7700-hifive-premier-p550.dtb`、`ccs-file`、`run.sh` 等。脚本加载普通侧模块，将 host 绑定在逻辑 CPU0。若 sudo 提示输入密码，使用刚通过 `passwd` 设置的普通系统新密码。只执行一次，保留两路串口输出。**普通侧脚本成功退出仅代表请求已提交。**

| 检查点       | 应观察到的现象                                                                        |
| ------------ | ------------------------------------------------------------------------------------- |
| 上电         | 固件日志出现 `cold boot hart 0, secure boot hart 3`，普通侧可登录                   |
| 运行 run.sh  | 固件输出 `hart 3 measuring secure Linux and DTB`，随后 `Authenticate succeed`     |
| 进入安全内核 | UART0 有内核输出，命令行含 `root=PARTLABEL=secure-root` 与 `mem=2G`，发现 eMMC 及 secure-root 分区 |
| 完成启动     | UART0 出现 `hf106-secure` 登录提示，能登录并确认实际根挂载                          |

**UART0 安全系统**。看到 `hf106-secure` 后以 `eswin` 登录。普通侧改密不影响安全侧。使用预设的安全侧密码或 `secure-T.password` 中的随机密码。执行 `passwd` 设置独立的新密码。

```bash
passwd
hostname
uname -r
cat /proc/cmdline
findmnt -no SOURCE,FSTYPE,OPTIONS /
lsblk -o NAME,MAJ:MIN,SIZE,FSTYPE,PARTLABEL,MOUNTPOINTS
df -hT /
grep -E '^(processor|hart)' /proc/cpuinfo
grep -E 'MemTotal|CmaTotal|CmaFree' /proc/meminfo
sudo cat /proc/iomem
sudo dmesg | grep -Ei 'mmc|sdhci|mounted root|EXT4-fs'
systemctl --failed
ip -br addr
```

预期安全根为 eMMC 的 `secure-root`，ext4 可读写。若显示 `/dev/root`，用 `findmnt -no MAJ:MIN /` 和 `lsblk` 的设备号核对。安全侧不应探测到板载 SATA。两侧同时读写各自的测试文件并校验内容，观察中断、超时、复位及 SMMU/TBU 错误，验证多次冷启动。设备树禁用节点只控制驱动探测，不能单独证明 MMIO 与 DMA 隔离。

普通侧物理 hart 为 0、1、2，安全侧逻辑 CPU0 对应物理 hart 3。安全 RAM 范围为 `[0xc0000000,0x140000000)`，预留区及内核会影响可用内存，CMA 为 512 MiB。两个内核版本均为 `6.6.18-eic7x`，仅凭版本字符串不能确认模块配套。

串口验收通过后再配置网络和 SSH。不要假定旧静态 IP、旧密钥、Java、业务服务或隔离目录已部署。普通侧的 `./test.sh` 另测证明接口，可能需要额外启动标识。不要以它代替串口和根挂载检查。重启或断电前先分别正常停止业务并同步两个文件系统。按板级复位设计操作，不能假定重启普通 Linux 会让安全系统安全卸载 eMMC。

### SSH 连接与换钥

**先在离线串口换钥。** 默认镜像不安装用户公钥。若按第 2 节配置了仓库测试公钥，指纹为 `SHA256:yZHvMvmOXtVXiXHQxZwiv+37uEacsSd3ouVQqnzYixw`。持有对应私钥并能解锁的人可使用这项授权。请在客户端使用自己的密钥。若尚未准备，在客户端执行以下命令并设置独立的私钥口令。

```bash
install -d -m 700 "$HOME/.ssh"
ssh-keygen -t ed25519 -f "$HOME/.ssh/hf106_deploy"
ssh-keygen -lf "$HOME/.ssh/hf106_deploy.pub"
cat "$HOME/.ssh/hf106_deploy.pub"
```

通过 UART3 和 UART0 以 `eswin` 登录，分别执行下面的命令。粘贴刚才输出的整行公钥，核对指纹与客户端一致。此步骤会替换整个授权文件，适用于新刷的测试镜像。多用户设备应只替换测试公钥所在行。私钥始终保留在客户端。

```bash
(
  set -eu
  umask 077
  install -d -m 700 "$HOME/.ssh"
  next=$(mktemp "$HOME/.ssh/new.XXXXXXXX")
  trap 'rm -f "$next"' EXIT
  IFS= read -r -p "粘贴个人 SSH 公钥 " pub
  printf '%s\n' "$pub" > "$next"
  ssh-keygen -lf "$next"
  IFS= read -r -p "已与个人公钥指纹核对一致？输入 yes 继续 " ok
  test "$ok" = yes
  mv "$next" "$HOME/.ssh/authorized_keys"
)
```

无需 SSH 时，在两侧移除测试授权。新刷且只有一条测试记录时，先用 `ssh-keygen -lf ~/.ssh/authorized_keys` 核对指纹，再将该文件改名为 `authorized_keys.disabled`。如已配置其他用户密钥，只移除测试行。每次重刷都要重新改密、换钥。

**连接验证。** 保留串口，在各侧执行 `ip -br addr`、`systemctl status ssh` 和 `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`。在客户端把 `BOARD_IP` 设置为该侧实际地址，再执行以下命令。首次连接核对板端主机指纹，登录后用 `hostname` 确认系统。两侧分别验证。

```bash
ssh -o IdentitiesOnly=yes -i "$HOME/.ssh/hf106_deploy" "eswin@${BOARD_IP}"
```

**仅在隔离实验网测试仓库密钥。** 若已预装测试公钥且要在换钥前验证授权，在客户端从本分支源码根目录执行以下命令。`secure_rsa` 有独立的私钥解锁口令，不能用板上登录密码代替。没有解锁口令时直接按上文换钥。完成实验后必须在两侧撤销测试授权。

```bash
client_dir=$(mktemp -d)
install -m 600 secure_rsa "$client_dir/test-key"
ssh -o IdentitiesOnly=yes -i "$client_dir/test-key" "eswin@${BOARD_IP}"
```

## 8. 修改后要重刷什么

| 改动                                | 建议                                                                                                                                              |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| 修改普通内核、模块或 DTB | 更新 eMMC boot 中的普通启动文件及 SATA 上匹配的模块和驱动。普通系统本地 `/boot` 不会同步到 eMMC，避免直接在普通侧升级内核包后重启 |
| 只加普通应用、日志目录              | 只改普通系统，无须制作安全镜像                                                                                                                    |
| 只改安全用户空间                    | 可在安全侧做有备份的增量更新，或只更换配套的 secure-root。内核、DTB 及加载地址不变时无需为文件系统重新签名                                        |
| 修改安全内核、模块或安全 DTB        | 重新构建安全内核并重新打包签名。更新普通根中的安全载荷和签名，并同步安全侧匹配的模块与 penglai_secure.ko。若更换整个普通 root，注意会覆盖本地配置 |
| 调整 hart、内存、DTB 地址、固件验签公钥 | 重新核对固件、两套设备树、内核、驱动和签名。先用新批次整套产物在备用介质验收                                                                      |
| 升级旧的 1+3 或早期 3+1             | 不沿用旧 `run.sh` 和 `ccs-file`。当前 DTB 地址为 `0x110000000`，不要使用 `0x186000000` 或 `0x120000000`                                 |

检查现有安全盘时，确认 ext4 完整，`/sbin/init` 可执行，内核能直接找到 `PARTLABEL=secure-root`，fstab 没有指向缺失的必需分区，模块和设备固件匹配。旧盘里的 `/boot/vmlinuz-*` 不参与本分支的安全启动。两侧使用 `CONFIG_CMDLINE_FORCE=y`。迁移到其他设备需要同步改内核配置、设备树、制镜与 fstab，再更新签名载荷。不要同时让两套 Linux 驱动同一 SATA 控制器。

## 9. 历史安全盘与备份

早期版本使用内嵌 CPIO 或单独部署的 SATA 业务盘。部分业务盘将用户数据放在第二分区，并依赖交换区、加密目录和配套服务。当前安全系统只需 eMMC 上的安全根分区，不含旧业务和用户数据。首次测试请使用独立备用盘。

迁移前备份原分区表、各分区及必要的密钥，在隔离的副本上检查 `/etc/fstab`、模块、服务和首次启动脚本。部分旧脚本会改动 eMMC 分区。Partclone 备份须用匹配工具恢复，不能把压缩备份当成 ext4 直接烧录。需要保留业务时请先在副本上完成恢复验收。

## 10. 按现象定位故障

| 现象                                                    | 优先检查                                                                                                 |
| ------------------------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| 仍提示找不到 rootfs.cpio.gz 或 penglai-files            | 核对提交、选项 4 和四个子模块。不要走旧的 CPIO 或桌面制镜入口                                            |
| `newuidmap` 失败、`Exec format error`               | 检查用户命名空间、subuid/subgid、binfmt 和 qemu-user-static。核对基础 tar 是 riscv64                     |
| 制镜只出现一部分文件                                    | 查第一个报错、临时空间、两侧 deb 的数量及版本、签名材料。失败文件不要烧录                                |
| Fastboot 找不到 boot/secure-root 或提示下载过大                | 核对 USB0、MMC 0、GPT 分区名、容量、缓冲区与主机分块选项。不要把安全镜像发到 root                        |
| 普通侧能登录，UART0 无输出                              | 先运行普通侧 run.sh。核对串口、host 和模块错误、hart 3 唤醒与签名日志                                    |
| `Authenticate failed`                                 | 核对固件授权公钥、Image、DTB、加载地址和 ccs-file 是否同批。不要关闭验签                                 |
| `Waiting for root device PARTLABEL=secure-root`                   | 核查 eMMC SDHCI 探测、中断和 GPT 名称，检查是否误用旧版 DTB 或只设置了 ext4 卷标                   |
| 普通侧进入 initramfs 或找不到 UUID | 检查 SATA 供电、AHCI、接线、initramfs、新 UUID 及 eMMC boot 中实际加载的普通 DTB |
| SATA 第一分区明显大于 5 GiB，普通根仍约 5 GiB | 核对实际根设备，确认是否漏做 5.3。已经使用的盘先备份、正常关机，离线核实分区和文件系统后再扩容，不要重刷 |
| VFS 无法挂载、找不到 init、进入 emergency               | 检查 ext4 是否写到分区、`/sbin/init`、模块和 fstab。旧盘缺 sda2、sda3 或隔离挂载时尤其常见             |
| 只能登录，旧服务或认证接口不可用                        | 最小系统未还原原业务、加密目录或启动标识，逐项迁移并单独验收                                             |

**回退与交付记录。** 保留原始固件、原 GPT、旧的两侧分区及业务数据。出错时先保存两个串口日志，断电移除测试盘，先按原板级恢复流程还原匹配的 SPI 与 eMMC（含 GPT、boot 和原普通根），确认原普通 DTB 禁用了 SATA 后再断电接回原安全 SATA。

**验证范围**见[部署与验收](HF106.md#已验证的内容)。模拟器无法代替实板的双串口、SATA 与 eMMC 并发读写、验签和隔离验证。
