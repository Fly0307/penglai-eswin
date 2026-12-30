# Penglai-secure-world

## RISC-V TEE 安全/非安全世界模型

实现安全/非安全世界间内存隔离，为安全世界提供设备安全能力。在安全世界中运行Linux，从而实现对现有成熟Linux程序的后向兼容。

![alt arch.png](images/arch.png)

## 仓库结构

本项目构建包含 OpenSBI 和 U-Boot 的启动固件、普通 Linux 启动与根分区镜像，以及安全 Linux 根分区镜像。

本分支适用于 HF106 的 3+1 配置。整板冷启动由 hart 0 引导。普通 Linux 运行后，用户执行 `./run.sh`，由安全域的 hart 3 度量和验证安全内核、设备树及其加载地址。两阶段的串口日志和核对方法见 [HF106 部署说明](docs/HF106.md)。

| 项目       | 普通 Linux                                       | 安全 Linux                                    |
| ---------- | ------------------------------------------------ | --------------------------------------------- |
| 物理 hart  | 0、1、2                                          | 3                                             |
| 内存       | 在 16 GiB 板上，安全区外 14 GiB，另有 MMZ 等预留 | 2 GiB，物理范围 `[0xc0000000, 0x140000000)` |
| 根文件系统 | eMMC，按 UUID 挂载                               | SATA `/dev/sda1`，ext4                      |
| 控制台     | UART3，115200 8N1                                | UART0，115200 8N1                             |
| 内核配置   | `eic7700_TUN_defconfig`                        | `eic7700_defconfig`                         |

### 物理内存布局

![HF106 的 16 GiB DRAM 中，安全域和普通侧 MMZ 各占 2 GiB。右图放大安全域，标出内核入口、证明页、DTB 和 CMA。](docs/images/hf106-memory.svg)

左图按物理地址划分整板内存，右图放大同一段安全域。默认配置下，普通侧扣除安全域和 MMZ 后还剩 12 GiB，实际 `MemTotal` 还要扣除内核等占用。安全侧在 `0x100000000` 保留 4 KiB 证明页，在 `0x110000000` 保留 2 MiB DTB 窗口。详见[安全内存划分、签名与排错](docs/HF106-secure-memory.md#当前布局)。

## 运行测试

### 直接下载镜像部署

[下载 HF106 预编译镜像（Seafile 公开分享，约 272 MiB）](https://ipads.sjtu.edu.cn:1313/d/0469a42d0ab14da7a636/) · [校验与解压](docs/HF106-rootfs.md#下载并校验预编译镜像) · [烧录与启动](docs/HF106-rootfs.md#4-写盘前逐项对照)

批次 `20261230-211317` 基于 [ec39bce](https://github.com/Fly0307/penglai-eswin/tree/ec39bce2be17fb92ddfd25b17e698cb7923cad43)，适用于 16 GiB P550 HF106。下载全部 8 个文件。无需编译、下载 `base.tar` 或另做安全 rootfs。该批次已通过离线检查和 QEMU 早期内存检查，仍需实板验收。

**普通系统（UART3）和安全系统（UART0）的用户名、初始登录密码及初始 sudo 密码均为 `eswin`。** 仅限本批次隔离测试。两侧首次登录后分别执行 `passwd`，sudo 随后使用本侧新密码。root 密码锁定，SSH 只允许公钥认证。两侧都已安装仓库测试公钥 `secure_rsa.pub`。联网部署前务必[更换或移除两侧测试公钥](docs/HF106-rootfs.md#ssh-连接与换钥)。

| 下载文件                                                 | 烧录目标                                                                              |
| -------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| `bootloader_HF106.bin`                                 | SPI NOR                                                                               |
| `boot-HF106-20261230-211317.ext4.zst`                  | 解压后写入 eMMC 的 boot 分区                                                          |
| `root-HF106-20261230-211317.ext4.zst`                  | 解压后写入 eMMC 的 root 分区，含安全内核、DTB 和签名                                  |
| **`secure-root-HF106-20261230-211317.ext4.zst`** | **安全根文件系统**，解压后为 4000 MiB，写入 SATA 第一分区（板上 `/dev/sda1`） |

三个 ext4 都是分区镜像。空 SATA 盘先按[分区与写入步骤](docs/HF106-rootfs.md#5-给安全系统准备-sata)准备，已有业务数据的盘请勿覆盖。若第一分区大于 4000 MiB，写入并回读校验通过后，可在烧录主机上[离线扩容 SATA 根文件系统](docs/HF106-rootfs.md#53-烧录后离线扩容)。首次启动不会自动扩容。

需要修改固件、内核或用户空间时，再按下文从源码构建。

### 代码仓库初始化

首次构建请直接拉取 `p550/3plus1-2g` 和主仓库指定的四个子模块提交。下面使用浅克隆减少历史记录的下载量，开发时如需完整历史可去掉 `--depth 1 --shallow-submodules`。不需要离线增量包或另行打补丁。

```bash
git clone --branch p550/3plus1-2g --depth 1 --shallow-submodules \
    --recurse-submodules --jobs 4 https://github.com/Fly0307/penglai-eswin.git
cd penglai-eswin
git submodule status --recursive
```

更新现有检出时，先保存主仓库和子模块的本地修改，再在主仓库根目录依次执行。如果只克隆过默认分支且找不到目标分支，先执行 `git remote set-branches --add origin p550/3plus1-2g` 和 `git fetch origin`。下列命令也会初始化缺失的子模块。

```bash
git switch p550/3plus1-2g
git pull --ff-only origin p550/3plus1-2g
git submodule sync --recursive
git submodule update --init --recursive
git submodule status --recursive
```

四行状态均应以空格开头。若显示 `-`、`+` 或 `U`，先检查[子模块版本](docs/HF106.md#源码和配置核对)。普通更新按主仓库记录的提交检出，子模块处于分离 HEAD 属于正常现象。两套 Linux 共用同一远程仓库，各自使用不同的提交。

[.gitmodules](.gitmodules) 的 `branch` 用于开发者主动跟踪远端分支。部署时请使用上面的命令，避免 `git submodule update --remote` 拉到尚未配套测试的提交。浅克隆可能只跟踪子模块的默认分支，开发时可按需显式拉取目标分支，例如在普通内核子模块中执行 `git fetch origin p550/3plus1-2g-linux-eswin`，核对 `FETCH_HEAD` 后再创建工作分支。

### 编译环境

在 Ubuntu 22.04 x86-64 上用 Bash 构建，选择不含空格的工作路径。按[制镜说明](source/mkimg-eswin/readme.txt)安装依赖。已验证 `riscv64-linux-gnu-gcc` 11.4.0。若实际工具前缀为 `riscv64-unknown-linux-gnu-`，在加载环境前设置 `export CROSS_COMPILE=riscv64-unknown-linux-gnu-`。

在仓库根目录执行下列命令，选择 `4`（HF106），后续步骤保持在同一个 Bash 会话中。可按主机资源调整并行度。若切换了内核版本或配置，建议先将旧 `HF106/` 移到工作区外备份，避免构建脚本复用旧文件。

```bash
export JOBS=8
source ./setenv.sh
echo "$board_name"
"${CROSS_COMPILE}gcc" -dumpmachine
```

确认板型为 `HF106`，编译器目标为 RISC-V 64 位 Linux。只编译固件或内核时无需准备 RockOS。需要完整制镜时，请先从下面两种方式中选择一种。

### 获取 RockOS 基础文件系统

两套根镜像由同一个 riscv64 用户空间分别生成。仓库不包含 `base.tar`。[预编译镜像](#直接下载镜像部署)、整盘备份、分区 ext4 和 `rootfs.cpio.gz` 均不能直接作为 `ROCKOS_TAR`。

**方式一，使用已有的可信基础包。** 向提供构建环境的团队获取已核验的 riscv64 RockOS 根目录 tar 和独立提供的校验值。解包后顶层应直接包含 `etc/`、`usr/` 等目录，保留数字 UID/GID，不含预装板级内核和 `eswin` 用户。包清单及格式要求见[制镜说明](source/mkimg-eswin/readme.txt)。将示例路径改成构建机上的绝对路径，核对摘要后再继续。

```bash
unset ALLOW_LEGACY_ROCKOS
export ROCKOS_TAR=/absolute/path/to/base.tar
sha256sum "$ROCKOS_TAR"
tar -tf "$ROCKOS_TAR" | sed -n '1,12p'
```

**方式二，仅在隔离测试机上从历史软件源生成。** 没有缓存时，[制镜脚本](source/mkimg-eswin/hf106-images.sh) 可通过 mmdebstrap 从 [ISCAS RockOS 20240830 快照](https://mirror.iscas.ac.cn/rockos/20240830/) 下载软件包并组装临时 tar。该快照的签名密钥已过期，脚本使用 `trusted=yes`，软件源签名无法提供可信校验。请勿用于生产。此方式需要联网、可用的用户命名空间和 RISC-V binfmt 支持。

```bash
unset ROCKOS_TAR
export ALLOW_LEGACY_ROCKOS=1
```

执行 `make_minimal_images` 或 `make_all` 时才开始下载。脚本退出后清理临时 tar。若要保存一份供后续离线测试复用，见[制镜说明末尾的缓存步骤](source/mkimg-eswin/readme.txt)。仅设置 `ALLOW_LEGACY_ROCKOS=1` 无法覆盖非空的 `ROCKOS_TAR`。

### 自行制镜时设置账号和密钥

自行构建默认配置与本批预编译包不同。两侧的 `eswin` 登录密码也用于该侧 sudo。默认独立随机生成，root 密码锁定。需要预设 `eswin` 或本地 root 密码、安装 SSH 登录公钥时，在构建前按[自定义登录和 SSH](docs/HF106-rootfs.md#自定义登录和-ssh)设置 `HF106_LOGIN_DIR`。预设密码不会再写入输出目录。配置过的系统仅允许 SSH 公钥认证，未提供公钥时请从串口登录。

### 完整构建或分步构建

已选择板型和基础系统后，可在当前 Bash 会话中一次执行全部四步。

```bash
cd "$WORK_DIR"
make_all
```

成功后直接跳到[镜像校验](#镜像校验)。分步构建时每一步成功后再继续，两套内核共用打包目录，请勿同时打包。以下命令均以普通用户执行。

### 编译 OpenSBI 和 U-Boot 固件

```bash
cd "$WORK_DIR"
make_bootchain
```

构建成功后，`HF106/output/` 中应包含以下文件。

```
bootloader_HF106.bin
fw_payload.bin
u-boot.bin
u-boot.dtb
```

### 编译普通 Linux

```bash
cd "$WORK_DIR"
make_kernel
```

构建成功后，`HF106/output/` 中应包含以下文件。

```
linux-headers-6.6.18-eic7x_6.6.18-{build_date}+_riscv64.deb
linux-image-6.6.18-eic7x_6.6.18-{build_date}+_riscv64.deb
linux-libc-dev_6.6.18-{build_date}+_riscv64.deb
```

### 编译安全 Linux

本分支的安全 Linux 使用 SATA 第一分区 `/dev/sda1`。本步只编译内核和模块，下一步生成根文件系统。原来的 `rootfs.cpio.gz` 下载与复制步骤仅适用于旧版内置文件系统。

```bash
cd "$WORK_DIR"
make_secure_kernel
```

构建成功后，`HF106/output/secure/` 中应包含以下文件。

```text
linux-headers-6.6.18-eic7x_6.6.18-{build_date}+_riscv64.deb
linux-image-6.6.18-eic7x_6.6.18-{build_date}+_riscv64.deb
linux-libc-dev_6.6.18-{build_date}+_riscv64.deb
vmlinux
```

### 制作启动镜像和文件系统镜像

完成两套内核打包并选择上述 RockOS 来源后运行。脚本自动编译两侧驱动、SDK 和签名工具，提取安全 Image 和 DTB，生成[签名文件](penglai-selinux-sdk/sign_tool/README.md)。`source/penglai-files/` 和 `HF106/penglai-files/` 都是构建产物，无需预先复制。默认使用仓库中的 SM2 测试签名密钥，仅用于测试。

```bash
cd "$WORK_DIR"
make_minimal_images
```

默认构建成功后，`HF106/output/` 中应包含以下文件。

```text
boot-HF106-{build_date}-{build_time}.ext4
root-HF106-{build_date}-{build_time}.ext4
secure-root-HF106-{build_date}-{build_time}.ext4
normal-{build_date}-{build_time}.password
secure-{build_date}-{build_time}.password
```

### 镜像校验

下载版按[预编译镜像校验步骤](docs/HF106-rootfs.md#下载并校验预编译镜像)操作。以下脚本仅适用于自行构建且保留完整构建目录的情况。用三份 ext4 文件名中相同的实际时间戳替换示例值，执行离线检查。

```bash
cd "$WORK_DIR"
bash scripts/check_hf106.sh 20261230-211317
# 可选，使用 qemu-system-riscv64 检查安全内核早期内存分配
bash scripts/check_hf106_early.sh 20261230-211317
```

### 镜像烧录启动

按[写盘前检查、烧录和验收](docs/HF106-rootfs.md#4-写盘前逐项对照)操作，同时核对板型对应的《开发板镜像安装与升级手册_CN_v1.2.pdf》。

先备份并核对分区容量。普通侧 eMMC 的 boot 和 root 分别需要至少 100 MiB 和 5 GiB，安全侧 SATA 第一分区至少 4000 MiB。三个 ext4 都是分区镜像。固件与分区的对应关系见[部署说明](docs/HF106.md)。如需使用整个 SATA 第一分区，请在接回开发板前完成[第 5.3 节的扩容和复检](docs/HF106-rootfs.md#53-烧录后离线扩容)。

1. 断开网络，上电后在 UART3 用 `eswin` 和普通系统初始密码登录，执行 `passwd` 修改密码。自行构建时优先使用各侧的预设密码，默认随机密码分别见构建机 `HF106/output/` 下同批次的 `normal-*.password` 与 `secure-*.password`。
2. 在 `/home/eswin/penglai` 检查安全内核 `secure_img.img`、驱动、签名和启动程序。安全根文件系统位于 SATA 第一分区。

   ```bash
   eswin@hf106-normal:~$ ls
   penglai
   eswin@hf106-normal:~$ cd penglai/
   eswin@hf106-normal:~/penglai$ ls
   ccs-file                        get_secretkey  host
   eic7700-hifive-premier-p550.dtb  run.sh         secure_img.img
   penglai_linux.ko                test.sh        penglai_secure.ko
   ```
3. 启动安全 Linux。sudo 提示输入密码时，使用普通系统刚修改的新密码。

   ```bash
   eswin@hf106-normal:~/penglai$ ./run.sh
   [sudo] password for eswin:
   ……
   ```

   ![board](images/board.png)
   ![normal_secure shell](images/normal_secure.png)
   左侧为secure linux环境（使用uart0），右侧为normal linux环境（使用uart3）

   `run.sh` 成功返回只说明普通侧请求已提交。请在串口确认验签成功、安全 Linux 进入登录界面并挂载 SATA 根分区。在 UART0 用 `eswin` 和安全系统初始密码登录，执行 `passwd` 设置独立的新密码，再用 `df -hT /` 核对扩容后的文件系统容量。两侧改密并撤销测试密钥授权后再接入业务网络。
4. 要使用 SSH，请先按[SSH 连接与换钥](docs/HF106-rootfs.md#ssh-连接与换钥)在两侧安装自己的公钥并核对主机指纹。仅在隔离实验网测试仓库密钥，客户端需持有私钥及其独立解锁口令。

5. 在secure侧执行简单的java程序（需自行安装 Java 和示例）。

   ```plain
   #cd ~/
   #java HelloWorld
   Hello,World!
   ```

## secure Linux安全连接和通信

本批预编译镜像已授权仓库 `secure_rsa.pub`。首次启动自动生成 SSH 主机密钥。客户端私钥 `secure_rsa` 有独立解锁口令，镜像不含该私钥。没有口令也可通过串口直接[安装自己的公钥](docs/HF106-rootfs.md#ssh-连接与换钥)，无需重新烧录。

<details>
<summary>旧版 CPIO 镜像的静态网络与重新打包示例（仅供维护旧版时参考）</summary>

secure Linux文件系统下载：https://ipads.se.sjtu.edu.cn:1313/f/c0ec5102ece64f6dabb4/

下面是旧版带 SSH、OpenJDK 的文件系统示例，固定 IP 只适用于原实验网络。请在独立的临时环境中处理已核验的归档，保留原文件属主与权限。

```
eth0
ip 192.168.28.117
netmask 255.255.240.0
gateway 192.168.16.1

#/etc/resolv.conf
nameserver 192.168.10.1
nameserver 223.5.5.5
```

如果需要修改，可按照下述操作重新配置：

```bash
#下载secure Linux文件系统镜像
cd "$WORK_DIR"
wget -O rootfs.cpio.gz https://ipads.se.sjtu.edu.cn:1313/f/c0ec5102ece64f6dabb4/?dl=1
gunzip ./rootfs.cpio.gz

mkdir -p secure_fs && cd secure_fs
sudo cpio -id --no-absolute-filenames < ../rootfs.cpio

#根据需要修改，配置下述网络启动设置
sudoedit etc/init.d/S60plconf
# 以下内容为配置文件片段
ip_address="192.168.28.117"
netmask="255.255.240.0"
gateway="192.168.16.1"
route=" 192.168.16.1"
DNS_1="192.168.10.1"
DNS_2="223.5.5.5"


#重新打包镜像
sudo find . | sudo cpio -o -H newc | gzip > ../rootfs.cpio.gz
```

也可按照上述过程，配置secure Linux中的其他设置，如ssh连接设置(`etc/ssh/sshd_config`)、连接认证(`root/.ssh/authorized_keys`)等

旧版打包后将 `rootfs.cpio.gz` 复制到对应旧分支的 `source/secure-linux-eswin/`，按该分支流程重新编译。

</details>

## 运行python程序

旧版曾经提供了一个含有Python环境的secure 镜像：https://ipads.se.sjtu.edu.cn:1313/f/56dc252e21204e7581e6/

[安全环境python程序运行说明](./docs/run_python.md)

下表仅列出旧版 Python 3.11.10 镜像中的软件包。当前最小 RockOS 镜像不保证包含这些python版本,但含文件系统，支持按需安装和管理开发。

```bash
Package            Version
------------------ ----------
certifi            2023.11.17
charset-normalizer 3.3.2
idna               3.6
pip                23.3.2
requests           2.31.0
setuptools         69.0.3
urllib3            2.0.7
```

使用 pip 安装依赖前，先检查板端时间和网络配置。
