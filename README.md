# Penglai 双 Linux · HiFive Premier P550 / HF106

本分支在主仓库 `6acb804` 的基础上将四个物理 hart 按 3+1 分配。普通 Linux 先从 eMMC 启动。普通侧用户执行 `run.sh` 后，驱动装载安全内核及设备树，OpenSBI 在 hart 3 上度量、验签并检查授权公钥，成功后进入安全 Linux，挂载 SATA 第一分区。

| 项目 | 普通 Linux | 安全 Linux |
|---|---|---|
| 物理 hart | 0、1、2 | 3 |
| 内存 | 在 16 GiB 板上，安全区外 14 GiB，另有 MMZ 等预留 | 2 GiB，物理范围 `[0xc0000000, 0x140000000)` |
| 根文件系统 | eMMC，按 UUID 挂载 | SATA `/dev/sda1`，ext4 |
| 控制台 | UART3，115200 8N1 | UART0，115200 8N1 |
| 内核配置 | `eic7700_TUN_defconfig` | `eic7700_defconfig` |

已完成交叉编译和镜像离线检查。首次上板前阅读[部署和验收说明](docs/HF106.md)。现有测试密钥、历史软件源和设备权限仅适用于隔离实验环境。启动验证范围包括安全内核、DTB 和对应加载地址，不包括 SATA 根文件系统。厂商打包配置为 plain，不能据此确认硬件安全启动。

## 获取源码

本分支包含主仓库及四个子模块的新提交。若使用离线增量包，先按包内说明导入五个提交。若使用已同步这些提交的仓库，在新检出根目录执行以下命令。

```bash
git submodule update --init --recursive
git submodule status
```

检查上面输出行首没有 `-`、`+` 或 `U`。本次对应的提交如下。不要把子模块切到各自远端的最新分支，也不要重复套用旧补丁包。

| 目录 | 提交 | 作用 |
|---|---|---|
| [source/uboot-eswin](source/uboot-eswin) | `ce13383810` | 板级初始化、OpenSBI 域和 hart 分配 |
| [source/opensbi-eswin](source/opensbi-eswin) | `e7eadc6` | 安全启动、内存范围和固件打包依赖 |
| [source/linux-eswin](source/linux-eswin) | `334b3ca74c0f` | 普通侧 SMP、中断和预留内存 |
| [source/secure-linux-eswin](source/secure-linux-eswin) | `c41604f61950` | 安全侧物理 hart 3、2 GiB 和 SATA 启动 |

## 构建

使用 x86-64 Linux 和 Bash，在路径不含空格的干净检出中构建。脚本会重建 HF106 下的部分目录。源码修改放在 source 和 SDK 中。依赖、基础系统选择和历史镜像源的限制见[制镜说明](source/mkimg-eswin/readme.txt)。

```bash
export CROSS_COMPILE=riscv64-linux-gnu-
export JOBS=12
source ./setenv.sh       # 选择 4，HF106
make_bootchain && make_kernel && make_secure_kernel
```

接下来二选一准备基础系统。优先使用已核验来源、符合本项目布局的 riscv64 RockOS 基础 tar。

```bash
export ROCKOS_TAR=/absolute/path/to/base.tar
```

若在隔离实验环境复现原始 RockOS 20240830 快照，且接受旧源使用 `trusted=yes` 的风险，可以改用下面的方式。该快照的历史签名公钥已过期。

```bash
unset ROCKOS_TAR
export ALLOW_LEGACY_ROCKOS=1
```

保持同一 Bash 会话。基础系统变量也可以在执行 `make_all` 前设置。两个内核的打包目录相邻，使用默认串行流程。

```bash
make_minimal_images
cd "$WORK_DIR"
ls -l HF106/output/
# 用同一批镜像文件名中的时间戳替换下方示例
bash scripts/check_hf106.sh 20261230-152815
```

`make_minimal_images` 自动生成 `source/penglai-files/`，不需要从别的机器复制。目录被 Git 忽略。驱动分别用两套内核构建，SDK 使用目标交叉编译器，[签名工具](penglai-selinux-sdk/sign_tool/README.md)使用构建机 GCC。生成的 `secure_img.img` 是安全内核，另有独立 SATA 根分区镜像。旧 README 的 CPIO 下载、手动拷贝和 `make_secure_boot` 流程不适用于此分支。

## 部署入口

`HF106/output/` 下的 `bootloader_HF106.bin`、`boot-HF106-*.ext4`、`root-HF106-*.ext4` 与 `secure-root-HF106-*.ext4` 需要成套使用。两个系统分别生成随机初始口令，用户名均为 `eswin`。按[分区和登录说明](docs/HF106.md)确认板端布局并备份后再部署。普通侧登录后执行以下命令。

```bash
cd /home/eswin/penglai
./run.sh
```

观察 UART0 和 UART3，根据验签日志、物理 hart、内存范围和实际挂载点判断是否启动成功。另见[Python 应用示例](docs/run_python.md)。
