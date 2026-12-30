# HF106 P550 双 Linux 复现指南

适用 [Fly0307/penglai-eswin 的 p550/3plus1-2g 分支](https://github.com/Fly0307/penglai-eswin/tree/p550/3plus1-2g)，核对基线为 [ec39bce](https://github.com/Fly0307/penglai-eswin/tree/ec39bce2be17fb92ddfd25b17e698cb7923cad43)。硬件为 16 GiB HF106，普通系统用 hart 0–2 和 eMMC，安全系统用 hart 3、2 GiB RAM 和独立 SATA 硬盘。本文从源码或成品出发，验收终点是两个串口都能登录，安全系统已从 SATA 挂载根分区。

## 1. 先决定要不要制作 rootfs

**直接部署请下载成品，已包含安全 rootfs。** 自行构建时，`make_all` 中的 `make_minimal_images` 会同时生成普通 boot、普通 root 和安全 root。两种方式都无需另找旧版 `rootfs.cpio.gz` 或恢复历史硬盘。

### 下载并校验预编译镜像

[打开 Seafile 的 HF106 双系统镜像目录](https://ipads.sjtu.edu.cn:1313/d/0469a42d0ab14da7a636/)（无需登录 Seafile）。本批次 `20261230-211317` 对应提交 `ec39bce`，仅供开发板测试。

**批次 `20261230-211317` 的串口登录和 sudo**

| 系统 | 串口 | 用户名 | 初始登录密码 | 初始 sudo 密码 |
|---|---|---|---|---|
| 普通系统 `hf106-normal` | UART3 | `eswin` | `eswin` | `eswin` |
| 安全系统 `hf106-secure` | UART0 | `eswin` | `eswin` | `eswin` |

首次启动先断网。分别在两个串口执行 `passwd`，设置不同的新密码。sudo 随后使用本侧的新密码。root 密码锁定。两侧只允许 SSH 公钥认证，均已授权仓库的 `secure_rsa.pub` 测试公钥。**改密不会撤销测试公钥。接入业务网络前，务必在两侧分别换成个人公钥或移除测试授权。**

[第 7 节](#ssh-连接与换钥)提供换钥和验证步骤。请按文件名和校验清单确认批次。分享目录沿用旧名称，旧批次 `20261230-202939` 的随机密码没有改变。自行构建的默认密码见 `HF106/output/` 中的两份 `*.password` 文件。

**SATA 安全根文件系统已包含在内。** `secure-root-HF106-20261230-211317.ext4.zst` 下载约 120 MiB，解压后为 4000 MiB。它包含最小 RockOS、systemd 和安全侧模块，`/etc/fstab` 指定 `/dev/sda1`。空盘先按第 5 节建立第一分区。普通 root 内的 `secure_img.img` 是安全内核，不能代替 SATA 根文件系统。

在 Linux 主机准备一个空目录和至少 11 GiB 可用空间。下载 Seafile 目录内全部 8 个文件（约 272 MiB），包括固件、三个压缩分区镜像、两份校验清单、`README.md` 和 `HF106-flash.md`。保留文件名。安装 `zstd`、`e2fsprogs`，按需准备 `parted` 和 `fastboot`。在下载目录用 Bash 执行以下命令。

```bash
(
  set -euo pipefail
  T=20261230-211317
  echo 'd619380ae3a68796283d251caff889c2a4c66f9c51f3a510b20ed3e7904245eb  SHA256SUMS' | sha256sum -c -
  sha256sum -c SHA256SUMS
  for part in boot root secure-root; do
    zstd -d --sparse "$part-HF106-$T.ext4.zst"
  done
  sha256sum -c "SHA256SUMS-$T"
)
```

全部通过后，跳到[第 4 节](#4-写盘前逐项对照)，按第 5–7 节写入 SATA、SPI 和 eMMC，再验收双串口。**只烧录原始 bin 和解压后的三个 ext4。** 任一步失败都先停止，不要混用其他批次的文件。预编译包无需执行第 2、3 节的源码构建和检查脚本。

### 其他部署场景

| 手头有什么                                        | 建议操作                                                                                          |
| ------------------------------------------------- | ------------------------------------------------------------------------------------------------- |
| 只有源码和一块空 SATA 盘                          | 从第 2 节开始，准备 RockOS 基础包，构建后分别写入 SPI、eMMC 和 SATA                               |
| 有同一批固件、三个 ext4、校验清单及本批次登录说明 | 跳到第 4 节校验与烧录，不需要源码和 base.tar                                                      |
| 固件、两套内核及打包目录完整，只有安全根镜像缺失  | 指定基础包后执行 `make_minimal_images`。它会重做三个镜像，默认重新生成口令，保留旧批次。详见第 3 节 |
| 已有可启动、需保留数据的安全盘                    | 不要覆盖。核对分区、fstab、init、模块和服务。若只替换内核，按第 8 节判断是否需要更新用户空间      |
| 目标是恢复原来服务器、隔离目录和用户数据          | 看第 9 节。旧业务环境还依赖第二分区、交换区和专用服务，不能由最小镜像自动恢复                     |

### 启动时各文件在哪里

```text
SPI NOR   bootloader_HF106.bin
          └─ OpenSBI + U-Boot，普通 hart 0 冷启动，安全 hart 3 等待
eMMC      boot → extlinux、普通内核、普通 initramfs、普通 DTB
          root → 普通系统 /home/eswin/penglai/run.sh
                 └─ host + 驱动加载 secure_img.img、DTB 和 ccs-file
                    └─ hart 3 度量并验签，通过后进入安全内核
SATA      第一分区 /dev/sda1 → ext4 → /sbin/init → 安全系统登录
```

`secure_img.img` 是解压后的安全内核 Image。安全 DTB 在 `0x110000000`，内核在 `0xc0000000`。实际安全内核配置为 `CONFIG_INITRAMFS_SOURCE=""`、`CONFIG_CMDLINE_FORCE=y` 和 `root=/dev/sda1 rootfstype=ext4 rootwait rw … mem=2G`。安全侧的 AHCI、ESWIN AHCI、SCSI 磁盘、GPT 与 ext4 支持内建。即使签名通过，没接 SATA 盘也可能一直等根设备。当前度量覆盖安全内核、DTB 和相应地址，**不覆盖 SATA 文件系统内容**。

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
sudo apt install qemu-system-misc

git clone --branch p550/3plus1-2g https://github.com/Fly0307/penglai-eswin.git hf106-lab
cd hf106-lab
# 复现本批制镜脚本时可取消下一行的注释。
# git switch --detach ec39bce2be17fb92ddfd25b17e698cb7923cad43
git submodule update --init --recursive --jobs 4
git rev-parse HEAD
git submodule status --recursive
```

四行子模块状态应以空格开头。核对普通内核 `42d8f3d5a9f1`、安全内核 `65b63aea9369`、OpenSBI `46fee46`、U-Boot `1029fc7954`。跟随分支时请重新核对地址和介质。禁止混用 main 旧配置或叠加早期 3+1 补丁。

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

如需自定义账号请先完成下节，否则直接执行第 3 节。仓库的 `hf106-images.sh` 会调用 [mmdebstrap](https://manpages.debian.org/unstable/mmdebstrap/mmdebstrap.1.en.html)，使用 riscv64、sid 和 RockOS 20240830 的 base、gles、media-new、kernels、addons 五个仓库，退出时清理临时 tar。想留存 tar 供下一次离线制镜，改用 [readme.txt 末尾的缓存命令](https://github.com/Fly0307/penglai-eswin/blob/ec39bce2be17fb92ddfd25b17e698cb7923cad43/source/mkimg-eswin/readme.txt)，确认完成后按 A 使用。记录 tar 的 SHA256、提交与工具链版本。索引或软件包失效时请向团队取已核验的缓存，不要混用其他版本的包。

### 自定义登录和 SSH

本批次在默认配置上额外设置了两侧的 `eswin` 密码和测试公钥。若要复现同样的登录配置，在下方两次密码提示时均输入 `eswin`，并保留两份测试公钥。仅用于隔离实验。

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

若要预装个人公钥，在客户端生成个人密钥对，把公钥分别复制到配置目录覆盖 `normal.pub` 和 `secure.pub`。按[第 7 节](#ssh-连接与换钥)核对指纹。需要复现本批登录配置时跳过替换。构建完成后执行 `unset HF106_LOGIN_DIR`，防止下次沿用测试配置。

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

构建成功后，从三个文件名选择相同时间戳 T。下例 T 为预编译批次，自行构建时请替换。不要把 `*.password` 的内容粘贴进工单或日志。

```bash
cd "$WORK_DIR"
ls -lh HF106/output/*.ext4
T=20261230-211317       # 换成自己的时间戳
bash scripts/check_hf106.sh "$T"
# 可选，仅验证早期 RAM、DTB、证明页和 CMA
bash scripts/check_hf106_early.sh "$T"
```

前者应输出 `HF106 image checks passed (offline)`。它需要完整构建目录。后者用 QEMU virt，不能验证真实 SATA 和板端验签。建议构建人员另存四个文件的校验清单，随文件交付，并独立传递可信摘要和两份口令。以下步骤不会自动收集私钥或口令。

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
| `boot-HF106-T.ext4`        | eMMC 的 `boot` 分区             |    100 MiB | 普通侧 `/boot`                 |
| `root-HF106-T.ext4`        | eMMC 的 `root` 分区             |      5 GiB | 普通侧 `/`，含签名后的安全载荷 |
| `secure-root-HF106-T.ext4` | 独立 SATA 盘的第 1 分区           |   4000 MiB | 安全侧 `/`                     |

**三个 ext4 都是分区镜像，没有整盘分区表。** 禁止将 ext4 直接写入整盘。`fastboot flash root` 指向普通侧 eMMC，绝不能向它发送 secure-root。安全侧 2 GiB 是 RAM 容量，4000 MiB 是文件系统大小。

在 Linux 烧录主机进入本批次文件所在目录。后续步骤使用同一个 Bash 会话。重新打开终端时，先恢复本节的批次和路径变量。使用预编译文件时请先核对来源及摘要。任何检查失败都先停止。

```bash
T=20261230-211317                 # 换成实际批次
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

普通 boot 文件系统 UUID 为 `44b7cb94-f58c-4ba6-bfa4-7d2dce09a3a5`，root 为 `80a5a8e9-c744-491a-93c1-4f4194fd690a`。安全根 UUID 随机制成，fstab 使用 `/dev/sda1`。文件系统 UUID 和 GPT 的 PARTUUID 是两个字段。普通根的 extlinux 与内核强制参数必须一致。先保存原固件、U-Boot 环境、原分区表和各分区数据，并确认有可用恢复介质。已有系统的板子先分别记录 `lsblk -f`、`findmnt /`、`findmnt /boot` 和 `cat /proc/cmdline`。

## 5. 给安全系统准备 SATA

在 **Linux 烧录主机** 上操作。建议只接一块空白备用 SATA 盘。主机看到的设备名取决于转接器，不能把板上的 `/dev/sda1` 直接代入主机写盘命令。硬盘拔插前先正常卸载并断电。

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
mkpart secure-root ext4 1MiB 8193MiB
print
quit
```

上例得到 8 GiB 的第一分区，剩余容量保留。如需 100 GiB，先确认空盘容量大于 102401 MiB，再将上例的结束位置 `8193MiB` 改为 `102401MiB`。当前最小系统不依赖 sda2 或 sda3。不用另外格式化。若分区未出现，等待 udev 或断开后重接，重新识别设备。

### 5.2 写第一分区并回读

以下命令沿用第 4 节 `SEC`。把两个目标改为 `/dev/disk/by-id/` 下同一设备的整盘和 `-part1` 链接。核实设备名、容量、父盘、分区号、挂载状态和备份。写入会覆盖该分区原文件系统。先执行只读检查。

```bash
DISK=/dev/disk/by-id/替换为备用整盘ID
PART=/dev/disk/by-id/替换为备用整盘ID-part1
lsblk -o NAME,PATH,MODEL,SERIAL,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$DISK"
sudo parted "$DISK" unit MiB print
sudo blockdev --getsize64 "$PART"
stat -c %s "$SEC"
```

在主机上核对镜像名称以 secure-root-HF106 开头，确认没有挂载该盘的任何分区，且 `PART` 至少 4194304000 字节。下列保护检查不能判断盘中数据是否有价值。只有确认目标可覆盖，才执行整个子 shell。

```bash
(
  set -euo pipefail
  test -b "$DISK" && test -b "$PART" && test -f "$SEC" || exit 1
  test "$(lsblk -dnro TYPE "$DISK")" = disk
  test "$(lsblk -dnro TYPE "$PART")" = part
  test "$(lsblk -dnro PKNAME "$PART")" = "$(basename "$(readlink -f "$DISK")")"
  test "$(cat "/sys/class/block/$(basename "$(readlink -f "$PART")")/partition")" = 1
  mounted=$(lsblk -nr -o MOUNTPOINTS "$DISK" | tr -d '[:space:]')
  test -z "$mounted"
  bytes=$(stat -c %s "$SEC")
  test "$bytes" = 4194304000
  test "$(sudo blockdev --getsize64 "$PART")" -ge "$bytes"
  sudo dd if="$SEC" of="$PART" bs=4M conv=fsync status=progress
  sudo cmp -n "$bytes" "$SEC" "$PART"
  sudo e2fsck -fn "$PART"
)
```

`cmp` 成功时无输出。确认整个命令块退出状态为 0，才能继续。需要使用第一分区的全部容量时，先做 5.3，再按 5.4 接回开发板。保留 4000 MiB 文件系统可直接跳到 5.4。

### 5.3 烧录后离线扩容

**本分支首次启动不会自动扩容。** 写入后 ext4 仍为 4000 MiB。若按 5.1 建了 8 GiB 的第一分区，可以将 ext4 扩到约 8 GiB。如需更大容量，在 5.1 创建空盘分区时就要留足空间。[resize2fs](https://man7.org/linux/man-pages/man8/resize2fs.8.html) 省略大小时会使用当前分区的全部容量，不会修改分区表、占用分区外的空间或合并第二分区。

只在 **Linux 烧录主机** 上对刚写入并通过 5.2 回读的 SATA 第一分区操作。在交互式 Bash 终端中沿用 5.2 的 `DISK`、`PART`、`SEC`，再次核对磁盘序列号和分区编号。确保已有备份、供电稳定、目标盘未被使用。如果桌面自动挂载了目标分区，先安全卸载并重新检查。**不要在运行中的安全系统上对已挂载的根分区执行 [e2fsck](https://man7.org/linux/man-pages/man8/e2fsck.8.html)。**

```bash
lsblk -o NAME,PATH,MODEL,SERIAL,SIZE,TYPE,FSTYPE,MOUNTPOINTS "$DISK"
sudo blockdev --getsize64 "$PART"
```

确认 `PART` 指向该盘的 `-part1`，且容量大于 4194304000 字节，再执行整个命令块。若检查失败或提示需要修复，停止操作，核实目标及镜像，不要强制扩容。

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
  test "$(sudo blockdev --getsize64 "$PART")" -gt 4194304000
  test "$(sudo blkid -p -s TYPE -o value "$PART")" = ext4
  uuid=$(blkid -p -s UUID -o value "$SEC")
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

完成检查后，安全弹出硬盘，断电接到板载 SATA。第一次启动只接这块 SATA 盘，拔下不需要的 USB 存储，避免磁盘枚举改变。进入安全系统后按第 7 节确认根挂载和实际容量。

## 6. 固件与普通侧 eMMC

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

已有足够大的 `boot` 和 `root` 分区则保留 GPT。仅对已备份、允许整盘重建的空白测试 eMMC，核对 `emmc_dev=0`、`gpt_partition` 实际写 MMC 0、`partitions` 容量适合板卡后，才逐行执行 `run gpt_partition`、`mmc part`。**此操作会替换整张分区表。** 本分支 [板级默认环境](https://github.com/Fly0307/u-boot-eswin/blob/1029fc79544098db1f731bec07c93fe9e77395bf/include/configs/hifive_premier_p550.h) 规划 boot 1 GiB、swap 4 GiB、root 30 GiB、userdata 使用余量，小容量 eMMC 不可照用。不要套用旧脚本的 p4、p6 分区号。新 firstboot 只生成 SSH 主机密钥，不会自动重分区或扩容。

### 6.4 用 USB Fastboot 写普通系统

用数据线将 USB0 接到主机。板端输入 `fastboot usb 0`。本分支默认目标是 MMC 0，[U-Boot Fastboot](https://docs.u-boot.org/en/latest/android/fastboot.html) 按 GPT 分区名匹配。回到第 4 节的 **Linux 烧录主机**，先执行 `fastboot devices`，只保留目标板，检查序列号。以下示例限单板。主机无 USB 权限时请先配置设备权限。

```bash
fastboot devices
fastboot getvar max-download-size
fastboot getvar partition-size:boot
fastboot getvar partition-size:root
```

个别固件不支持全部 getvar，请回到 `mmc part` 核对。目标或容量不明时停止。本版 Fastboot 缓冲区为 256 MiB，主机用 `-S 128M` 分块传输大镜像。确认目标后逐条执行，前一条成功才继续。

```bash
fastboot -S 128M flash boot "$BOOT"
fastboot -S 128M flash root "$ROOT"
```

检查主机所有分块均为 OKAY，板端无写入错误。完成后用 `fastboot reboot` 重启，或按板端提示退出 Fastboot 后在 U-Boot 执行 `boot`。使用 SPI 启动，拔下多余启动介质。若固件不接受稀疏分块，停止并核对厂商客户端和 U-Boot 版本，避免将整个 5 GiB 镜像载入安全域地址。

## 7. 登录、启动与验收

**UART3 普通系统**。看到 `hf106-normal` 后以 `eswin` 登录。本批初始密码为 `eswin`，自行构建时使用预设的普通侧密码或 `normal-T.password` 中的随机密码。先改密。安全 Linux 此时尚未启动，UART0 没有登录提示是正常的。

```bash
passwd
hostname
findmnt /
findmnt /boot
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
| 进入安全内核 | UART0 有内核输出，命令行含 `root=/dev/sda1` 与 `mem=2G`，发现 SATA 磁盘和第一分区 |
| 完成启动     | UART0 出现 `hf106-secure` 登录提示，能登录并确认实际根挂载                          |

**UART0 安全系统**。看到 `hf106-secure` 后以 `eswin` 登录。本批初始密码仍为 `eswin`，普通侧改密不影响安全侧。自行构建时使用预设的安全侧密码或 `secure-T.password` 中的随机密码。执行 `passwd` 设置独立的新密码。

```bash
passwd
hostname
uname -r
cat /proc/cmdline
findmnt -no SOURCE,FSTYPE,OPTIONS /
lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINTS /dev/sda
df -hT /
grep -E '^(processor|hart)' /proc/cpuinfo
grep -E 'MemTotal|CmaTotal|CmaFree' /proc/meminfo
sudo cat /proc/iomem
sudo dmesg | grep -Ei 'ahci|ata[0-9]|sda|mounted root|EXT4-fs'
systemctl --failed
ip -br addr
```

预期安全根为 `/dev/sda1`、ext4、可读写。若显示 `/dev/root`，用 `findmnt -no MAJ:MIN /` 与 `lsblk -o NAME,MAJ:MIN,FSTYPE,MOUNTPOINTS` 核对。完成 5.3 后，对照 `lsblk` 的第一分区容量和 `df -hT /` 的文件系统总量。8 GiB 分区的总量应接近 8 GiB，元数据、已用空间和预留块会减少可用容量。

普通侧物理 hart 为 0、1、2，安全侧逻辑 CPU0 对应物理 hart 3。安全 RAM 范围为 `[0xc0000000,0x140000000)`，预留区及内核会影响可用内存，CMA 为 512 MiB。两个内核版本均为 `6.6.18-eic7x`，仅凭版本字符串不能确认模块配套。

串口验收通过后再配置网络和 SSH。不要假定旧静态 IP、旧密钥、Java、业务服务或隔离目录已部署。普通侧的 `./test.sh` 另测证明接口，可能需要额外启动标识。不要以它代替串口和根挂载检查。重启或断电前先分别正常停止业务并同步两个文件系统。按板级复位设计操作，不能假定重启普通 Linux 会安全卸载 SATA。

### SSH 连接与换钥

**先在离线串口换钥。** 本批两侧均信任仓库测试公钥，指纹为 `SHA256:yZHvMvmOXtVXiXHQxZwiv+37uEacsSd3ouVQqnzYixw`。持有对应私钥并能解锁的人可使用这项授权。请在客户端使用自己的密钥。若尚未准备，在客户端执行以下命令并设置独立的私钥口令。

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

**仅在隔离实验网测试仓库密钥。** 若要在换钥前验证测试授权，在客户端从[本批源码](https://github.com/Fly0307/penglai-eswin/tree/ec39bce2be17fb92ddfd25b17e698cb7923cad43)根目录执行以下命令。`secure_rsa` 有独立的私钥解锁口令，不能用板上登录密码代替。没有解锁口令时直接按上文换钥。完成实验后必须在两侧撤销测试授权。

```bash
client_dir=$(mktemp -d)
install -m 600 secure_rsa "$client_dir/test-key"
ssh -o IdentitiesOnly=yes -i "$client_dir/test-key" "eswin@${BOARD_IP}"
```

## 8. 修改后要重刷什么

| 改动                                | 建议                                                                                                                                              |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| 只加普通应用、日志目录              | 只改普通系统，无须制作安全镜像                                                                                                                    |
| 只改安全用户空间                    | 可在安全侧做有备份的增量更新，或只更换配套的 secure-root。内核、DTB 及加载地址不变时无需为文件系统重新签名                                        |
| 修改安全内核、模块或安全 DTB        | 重新构建安全内核并重新打包签名。更新普通根中的安全载荷和签名，并同步安全侧匹配的模块与 penglai_secure.ko。若更换整个普通 root，注意会覆盖本地配置 |
| 调整 hart、内存、DTB 地址、固件验签公钥 | 重新核对固件、两套设备树、内核、驱动和签名。先用新批次整套产物在备用介质验收                                                                      |
| 升级旧的 1+3 或早期 3+1             | 不沿用旧 `run.sh` 和 `ccs-file`。当前 DTB 地址为 `0x110000000`，不要使用 `0x186000000` 或 `0x120000000`                                 |

检查现有安全盘时，确认 ext4 完整，`/sbin/init` 可执行，内核能直接找到 sda1，fstab 没有指向缺失的必需分区，模块和设备固件匹配。旧盘里的 `/boot/vmlinuz-*` 不参与本分支的安全启动。两侧使用 `CONFIG_CMDLINE_FORCE=y`。迁移到其他设备需要同步改内核配置、设备树、制镜与 fstab，再更新签名载荷。不要同时让两套 Linux 驱动同一 SATA 控制器。

## 9. 历史安全盘与备份

早期版本使用内嵌 CPIO 或单独部署的 SATA 业务盘。部分业务盘将用户数据放在第二分区，并依赖交换区、加密目录和配套服务。当前最小系统只需要第一分区，不含旧业务和用户数据。首次测试请使用独立备用盘。

迁移前备份原分区表、各分区及必要的密钥，在隔离的副本上检查 `/etc/fstab`、模块、服务和首次启动脚本。部分旧脚本会改动 eMMC 分区。Partclone 备份须用匹配工具恢复，不能把压缩备份当成 ext4 直接烧录。需要保留业务时请先在副本上完成恢复验收。

## 10. 按现象定位故障

| 现象                                                    | 优先检查                                                                                                 |
| ------------------------------------------------------- | -------------------------------------------------------------------------------------------------------- |
| 仍提示找不到 rootfs.cpio.gz 或 penglai-files            | 核对提交、选项 4 和四个子模块。不要走旧的 CPIO 或桌面制镜入口                                            |
| `newuidmap` 失败、`Exec format error`               | 检查用户命名空间、subuid/subgid、binfmt 和 qemu-user-static。核对基础 tar 是 riscv64                     |
| 制镜只出现一部分文件                                    | 查第一个报错、临时空间、两侧 deb 的数量及版本、签名材料。失败文件不要烧录                                |
| Fastboot 找不到 boot/root 或提示下载过大                | 核对 USB0、MMC 0、GPT 分区名、容量、缓冲区与主机分块选项。不要把安全镜像发到 root                        |
| 普通侧能登录，UART0 无输出                              | 先运行普通侧 run.sh。核对串口、host 和模块错误、hart 3 唤醒与签名日志                                    |
| `Authenticate failed`                                 | 核对固件授权公钥、Image、DTB、加载地址和 ccs-file 是否同批。不要关闭验签                                 |
| `Waiting for root device /dev/sda1`                   | 核查 SATA 供电、线缆、枚举、AHCI、中断和第一分区。不要在普通侧开启同一 SATA 控制器排查                   |
| 第一分区明显大于 4000 MiB，安全侧根文件系统仍约 3.9 GiB | 核对实际根设备，确认是否漏做 5.3。已经使用的盘先备份、正常关机，离线核实分区和文件系统后再扩容，不要重刷 |
| VFS 无法挂载、找不到 init、进入 emergency               | 检查 ext4 是否写到分区、`/sbin/init`、模块和 fstab。旧盘缺 sda2、sda3 或隔离挂载时尤其常见             |
| 只能登录，旧服务或认证接口不可用                        | 最小系统未还原原业务、加密目录或启动标识，逐项迁移并单独验收                                             |

**回退与交付记录。** 保留原始固件、原 GPT、旧的两侧分区及业务数据。出错时先保存两个串口日志，断电换回原 SATA，按原板级恢复流程还原匹配的 SPI 与 eMMC。

**验证范围**覆盖 `20261230-211317` 批次。使用本分支已编译的 HF106 固件、内核包和签名载荷，按 `ec39bce` 的制镜脚本重新生成三个分区镜像。已核对账号口令、sudo、SSH 公钥及认证配置、文件系统、载荷与设备树和 QEMU 早期内存布局。尚需实板验证启动、串口登录、SSH 连接、验签、SATA 挂载和硬件隔离。
