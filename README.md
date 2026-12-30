# Penglai-secure-world
## RISC-V TEE 安全/非安全世界模型

实现安全/非安全世界间内存隔离，为安全世界提供设备安全能力。在安全世界中运行Linux，从而实现对现有成熟Linux程序的后向兼容。

![alt arch.png](images/arch.png)

## 仓库结构

需要编译的 Artifacts 包括 opensbi 固件、 normal Linux minimal镜像和secure Linux镜像。

本分支适用于 HF106 的 3+1 配置。整板冷启动由 hart 0 引导。普通 Linux 运行后，用户执行 `./run.sh`，由安全域的 hart 3 度量和验证安全内核、设备树及其加载地址。两阶段的串口日志和核对方法见 [HF106 部署说明](docs/HF106.md)。

| 项目 | 普通 Linux | 安全 Linux |
|---|---|---|
| 物理 hart | 0、1、2 | 3 |
| 内存 | 在 16 GiB 板上，安全区外 14 GiB，另有 MMZ 等预留 | 2 GiB，物理范围 `[0xc0000000, 0x140000000)` |
| 根文件系统 | eMMC，按 UUID 挂载 | SATA `/dev/sda1`，ext4 |
| 控制台 | UART3，115200 8N1 | UART0，115200 8N1 |
| 内核配置 | `eic7700_TUN_defconfig` | `eic7700_defconfig` |

安全 DTB 在 `0x110000000`，安全 Linux 为它保留 2 MiB，另在 `0x100000000` 保留 4 KiB 证明页。更换布局或从旧版升级时，先看[安全内存划分、签名与排错](docs/HF106-secure-memory.md)。

## 运行测试
介绍在HF106 p550开发板上的部署并测试的过程。
### 代码仓库初始化

克隆代码仓库，更新子模块，并安装编译所需依赖。

下面以离线增量包为例。若已经检出本分支并同步了四个子模块，跳过导入步骤。新检出中将 `/absolute/path/to` 替换为增量包解压位置。

```bash
git clone https://github.com/Fly0307/penglai-eswin.git
cd penglai-eswin
git switch --detach 6acb804
git submodule update --init --recursive
bash /absolute/path/to/p550-3plus1-2g/import.sh
git submodule status
```

确保本地有相关的交叉编译工具，脚本中默认使用riscv64-linux-gnu-gcc(gcc version 11.4.0)

使用 Bash，按[制镜说明](source/mkimg-eswin/readme.txt)安装依赖。若实际工具前缀为 `riscv64-unknown-linux-gnu-`，在加载环境前设置 `export CROSS_COMPILE=riscv64-unknown-linux-gnu-`。加载环境后用 `"${CROSS_COMPILE}gcc" -dumpmachine` 检查目标为 RISC-V 64 位 Linux，再确认目标 libc 和 ABI 匹配。本次仅验证了默认工具链。`gpu` 与 `gnu` 拼写不同，请按实际编译器文件名核对。

主要的编译指令都已通过脚本实现，进入工作目录`penglai-eswin`按照如下指令依次运行实现在本地编译。

原版预编译镜像下载链接：https://ipads.se.sjtu.edu.cn:1313/d/616ab288e0154390856e/
旧镜像仅供原配置参考，请勿与本分支的固件或分区镜像混用。

### 编译opensbi固件

在仓库根目录执行，菜单选择 `4`（HF106）。后续步骤在同一个 Bash 会话中依次执行，避免两套内核同时打包。

```bash
source setenv.sh
cd ${WORK_DIR}
make_bootchain
```

编译后目录`HF106/output`中产物如下：
```
bootloader_HF106.bin
fw_payload.bin
u-boot.bin
u-boot.dtb
```


### 编译normal linux

```bash
cd ${WORK_DIR}
make_kernel
```

编译后目录`HF106/output`中产物如下：
```
linux-headers-6.6.18-eic7x_6.6.18-{build_date}+_riscv64.deb
linux-image-6.6.18-eic7x_6.6.18-{build_date}+_riscv64.deb
linux-libc-dev_6.6.18-{build_date}+_riscv64.deb
```


### 编译secure linux

本分支的安全 Linux 使用 SATA 第一分区 `/dev/sda1`。本步只编译内核和模块，下一步生成根文件系统。原来的 `rootfs.cpio.gz` 下载与复制步骤仅适用于旧版内置文件系统。

```bash
cd ${WORK_DIR}
make_secure_kernel
```

编译后目录`HF106/output/secure`中产物如下：
```bash
linux-headers-6.6.18-eic7x_6.6.18-{build_date}+_riscv64.deb
linux-image-6.6.18-eic7x_6.6.18-{build_date}+_riscv64.deb
linux-libc-dev_6.6.18-{build_date}+_riscv64.deb
vmlinux
```

### 制作启动镜像和文件系统镜像

准备已核验来源的 riscv64 RockOS 基础 tar，要求见[制镜说明](source/mkimg-eswin/readme.txt)。脚本从同一份基础系统分别制作两侧 rootfs。它会自动生成 Git 忽略的 `source/penglai-files/`，包含驱动、SDK 程序、安全内核、DTB 和[签名文件](penglai-selinux-sdk/sign_tool/README.md)，无需从其他机器复制。

没有基础 tar 时，隔离测试环境可将下面的 `export ROCKOS_TAR=...` 替换为 `unset ROCKOS_TAR` 和 `export ALLOW_LEGACY_ROCKOS=1`。旧版 20240830 快照签名密钥已过期，此路径使用 `trusted=yes`，跳过软件源签名验证。

```bash
cd ${WORK_DIR}
export ROCKOS_TAR=/absolute/path/to/base.tar
make_minimal_images
```

编译后目录`HF106/output`中产物如下：
```bash
boot-HF106-{build_date}-{build_time}.ext4
root-HF106-{build_date}-{build_time}.ext4
secure-root-HF106-{build_date}-{build_time}.ext4
normal-{build_date}-{build_time}.password
secure-{build_date}-{build_time}.password
```

用同一批镜像的实际时间戳替换示例值，执行离线检查。

```bash
cd "$WORK_DIR"
bash scripts/check_hf106.sh 20261230-163612
# 可选，使用 qemu-system-riscv64 检查安全内核早期内存分配
bash scripts/check_hf106_early.sh 20261230-163612
```

### 镜像烧录启动

参考文档《开发板镜像安装与升级手册_CN_v1.2.pdf》进行烧录

先备份并核对分区容量。普通侧 eMMC 的 boot 和 root 分别需要至少 100 MiB 和 5 GiB，安全侧 SATA 第一分区至少 4000 MiB。三个 ext4 都是分区镜像。固件与分区的对应关系见[部署说明](docs/HF106.md)。

1. 上电正常启动后会进入到normal Linux的终端登录界面中。两侧用户名均为 `eswin`，初始口令分别见构建机上的 `normal-*.password` 与 `secure-*.password`。首次登录后改密。
2. 进入终端后位于`/home/eswin`目录下，可以查看到当前目录有一个`penglai`目录，包含secure linux的镜像、penglai驱动和相关启动程序
    ```bash
    eswin@hf106-normal:~$ ls
    penglai
    eswin@hf106-normal:~$ cd penglai/
    eswin@hf106-normal:~/penglai$ ls
    ccs-file                        get_secretkey  host
    eic7700-hifive-premier-p550.dtb  run.sh         secure_img.img
    penglai_linux.ko                test.sh        penglai_secure.ko
    ```
3. 启动secure linux
    ```bash
    eswin@hf106-normal:~/penglai$ ./run.sh
    [sudo] password for eswin:
    ……
    ```
    ![board](images/board.png)
    ![normal_secure shell](images/normal_secure.png)
    左侧为secure linux环境（使用uart0），右侧为normal linux环境（使用uart3）

    `run.sh` 成功返回只说明普通侧请求已提交。请在串口确认验签成功、安全 Linux 进入登录界面并挂载 SATA 根分区。

4. 两侧网络互通且安全侧 SSH 服务已配置时，可从普通侧连接。将 `SECURE_IP` 设置为安全侧实际地址。
    ```bash
    ssh "eswin@${SECURE_IP}"
    ```

5. 在secure侧执行简单的java程序（需自行安装 Java 和示例）。
    ```plain
    #cd ~/
    #java HelloWorld
    Hello,World!
    ```

## secure Linux安全连接和通信

当前最小系统可通过串口运行 `ip -br addr` 查看地址，再检查 `systemctl status ssh`。请为部署单独配置网络和 SSH 密钥。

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
cd ${WORK_DIR}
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

对应版本为`python3.11.10`,python包含以下基础库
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
