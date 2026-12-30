# HF106 烧录 boot 和 root 分区
先按厂商手册备份和核对已有分区表。以下示例仅适用于已有 boot 和 root 分区的 eMMC。
将 T 替换为同一批构建时间戳。boot 至少 100 MiB，root 至少 5 GiB。
安全侧的 secure-root-HF106-T.ext4 单独写到 SATA 第一分区，至少 4000 MiB。
-> in uboot
fastboot usb 0

-> host
fastboot flash boot boot-HF106-T.ext4
fastboot flash root root-HF106-T.ext4

-> in boot
boot

登录用户 eswin，普通侧口令见 normal-T.password，安全侧口令见 secure-T.password。

# mkrootfs.sh（旧入口，HF106 构建请看下节）
需要在debian环境下运行

依赖：
sudo apt install -y gdisk dosfstools build-essential autoconf automake autotools-dev ninja-build make \
                                  libncurses-dev gawk flex bison openssl libssl-dev tree \
                                  gcc-riscv64-linux-gnu gfortran-riscv64-linux-gnu libgomp1-riscv64-cross \
                                  qemu-user-static binfmt-support mmdebstrap


# HF106 双 Linux 制镜

从主仓库根目录用 Bash 加载 setenv.sh，选 4。make_minimal_images 在本板型调用
hf106-images.sh 和 hf106-root.sh。mkrootfs_minimal.sh、mkboot.sh 和桌面版是旧入口，
其中部分依赖 sudo、固定分区或 CPIO。不要用旧脚本直接处理现有盘。

本次环境为 Ubuntu 22.04 x86-64、riscv64-linux-gnu-gcc 11.4、mmdebstrap 0.8.4。
在 Ubuntu 22.04 构建机上安装依赖（软件包名称按发行版调整）。

sudo apt install git bash rsync build-essential gcc-riscv64-linux-gnu binutils-riscv64-linux-gnu \
    libc6-dev-riscv64-cross bc bison flex libssl-dev libelf-dev libncurses-dev gawk \
    debhelper dpkg-dev fakeroot device-tree-compiler kmod cpio gzip openssl ca-certificates \
    python3 python3-setuptools swig u-boot-tools mmdebstrap uidmap qemu-user-static \
    binfmt-support util-linux e2fsprogs tar initramfs-tools-core file xz-utils zstd

可选的早期内存测试还需要 qemu-system-riscv64，在 Ubuntu 22.04 上可安装 qemu-system-misc。
离线摘要检查要求 python3 -c 'import hashlib; hashlib.new("sm3")' 能正常退出。
检查 /proc/sys/fs/binfmt_misc/qemu-riscv64 已启用，当前用户有 subuid、subgid 范围并允许
用户命名空间。可执行 mmdebstrap --unshare-helper id 检查映射。不要用 sudo 执行新入口。

指定 ROCKOS_TAR 时请使用绝对路径，指向可直接解包到 / 的 riscv64 基础系统 tar，保留数字 UID/GID。
它应具有 systemd、sudo、util-linux、openssh-server、initramfs-tools、u-boot-menu 等工具，
无已安装的板级内核和 eswin 用户。它与 Partclone 备份、ext4 镜像、rootfs.cpio.gz 格式不同。
只接受可信输入。没有缓存时，可在隔离测试机显式设置 ALLOW_LEGACY_ROCKOS=1，从原项目
20240830 HTTPS 快照源构建。该路径沿用 trusted=yes，不验证软件源签名。生成镜像内已注释
这些源，使用 apt 前需配置可验证的仓库。构建机器需要足够的 /tmp 和工作区空间。

构建机在用户命名空间内安装普通内核、生成 initramfs 与 extlinux，再用 mkfs.ext4 -d
填充镜像。安全侧复用基础用户空间并安装安全内核模块。只处理文件，不操作板上分区。
分区用途、首启登录、验证方法和已知限制见 ../../docs/HF106.md。

# 可选：为隔离测试缓存 RockOS 20240830 基础 tar

以下命令等价于 hf106-images.sh 中的历史源引导步骤，但把结果保留在构建目录以外。
它使用五个 riscv64 软件源。旧签名密钥已过期，trusted=yes 跳过源签名验证，
仅限隔离测试。校验和只用于检测缓存文件是否发生变化，不能证明上游可信。
生产构建请自行提供从可信、签名有效的软件源制作并核验过的基础 tar。

在已配置用户命名空间和 binfmt 的联网测试机上，以普通用户在 Bash 中执行。
若已存在缓存，先核实其来源，勿直接覆盖。失败时不要使用残缺的 tar。

(
    set -eu
    umask 077
    cache="$HOME/.cache/hf106/rockos-20240830"
    mkdir -p "$cache"
    cd "$cache"
    test ! -e base.tar
    mirror=https://mirror.iscas.ac.cn/rockos/20240830
    mmdebstrap --mode=unshare --architectures=riscv64 --aptopt='Acquire::Retries "2"' \
        --include='ca-certificates cloud-guest-utils network-manager rockos-keyring u-boot-menu sudo initramfs-tools openssh-server vim wget openssh-client iptables systemd-resolved systemd-timesyncd' \
        sid "$PWD/base.tar" \
        "deb [trusted=yes] $mirror/rockos-gles/ rockos-gles main" \
        "deb [trusted=yes] $mirror/rockos-media-new/ rockos-media-new main" \
        "deb [trusted=yes] $mirror/rockos-kernels/ rockos-kernels main" \
        "deb [trusted=yes] $mirror/rockos-addons/ rockos-addons main" \
        "deb [trusted=yes] $mirror/rockos-base/ sid main contrib non-free non-free-firmware"
    tar -tf base.tar >/dev/null
    sha256sum base.tar >base.tar.sha256
)

成功后在执行 make_all 或 make_minimal_images 的 Bash 会话中指定缓存文件。
离线复用时一同拷贝 base.tar 和 base.tar.sha256，先核对摘要。校验失败请停止制镜。

unset ROCKOS_TAR ALLOW_LEGACY_ROCKOS
cache="$HOME/.cache/hf106/rockos-20240830"
(cd "$cache" && sha256sum -c base.tar.sha256) && export ROCKOS_TAR="$cache/base.tar"
