# HF106 / P550 调整 hart 分配和安全内存

适用于 `p550/3plus1-2g` 的四核、16 GiB 配置。`3+1` 表示普通 Linux 使用物理 hart 0、1、2，安全 Linux 使用 hart 3。`2g` 表示划给安全 Linux 的 RAM 总量为 2 GiB。SATA 分区容量与此独立。

| 目标 | 阅读顺序 | 改动范围 |
|---|---|---|
| 按现有 3+1、2 GiB 部署 | [部署与验收](HF106.md) | 直接用该配置的成套镜像 |
| 换安全启动 hart，或尝试 2+2、1+3 | 第 1、2、4、5 节 | 两个域、OpenSBI 启动目标、两份 Linux 设备树和中断映射 |
| 保留 3+1，把安全内存调到 3、4 或 5 GiB | 第 1、3、4、5 节 | 共享布局、域内存段、两份 Linux 设备树和安全内核命令行 |
| 只想释放普通侧多媒体预留 | [MMZ 调整说明](HF106-uboot-mmz.md) | 单独评估 MMZ 和使用它的设备 |

建议每次只改一个维度，先验证新 hart 分配，再调整内存。下文以 3+1、2 GiB 为基线，其他组合是移植示例，尚需实板验证。尤其要区分“安全启动 hart 已通过验签”和“安全侧其余 hart 已上线”。

## 1. 确认起点和源码位置

在无本地改动的仓库根目录操作。有未提交的父仓库或子模块修改时先保存。新环境按[从零准备构建机](HF106-rootfs.md#2-从零准备构建机)克隆，跟随本分支，跳过固定旧镜像提交的可选步骤。

```bash
git status --short --branch
git switch p550/3plus1-2g
git submodule update --init --recursive
git branch --show-current
git submodule status --recursive
```

确认分支名一致，四个子模块状态行以空格开头。记录当前提交和原镜像校验清单。建议使用独立的干净构建目录，避免混入其他分支的 `HF106/` 产物。修改下表的源码，`setenv.sh` 会把它们同步到 `HF106/` 下编译。

| 下文简称 | 相对仓库根目录的文件 |
|---|---|
| U-Boot DTS | `source/uboot-eswin/arch/riscv/dts/eic7700-hifive-premier-p550.dts` |
| 普通 DTS | `source/linux-eswin/arch/riscv/boot/dts/eswin/eic7700-hifive-premier-p550.dts` |
| 安全 DTS | `source/secure-linux-eswin/arch/riscv/boot/dts/eswin/eic7700-hifive-premier-p550.dts` |
| 安全 defconfig | `source/secure-linux-eswin/arch/riscv/configs/eic7700_defconfig` |
| 安全启动 hart | `source/opensbi-eswin/include/sm/sm.h` |
| 固件与加载驱动共享的地址 | `source/opensbi-eswin/include/sm/tee_layout.h` |

U-Boot DTS 会嵌入启动固件。普通 DTB 在 eMMC 的 boot 分区，安全 DTB 随安全 Image 和签名文件 `ccs-file` 放在普通 root 的 `/home/eswin/penglai/`。两个 Linux DTB 文件名相同，内容不同。

## 2. 修改 hart 分配

### 先看物理编号

按两份 Linux DTS 同目录下的 `eswin-win2030-arch.dtsi` 中 CPU 节点的 `reg` 判断物理 hart。Linux 的逻辑 CPU 序号由各自内核分配。安全侧当前看到的 `processor 0` 对应 hart 3。

| 物理 hart（reg） | U-Boot | 普通 DTS | 安全 DTS | 安全侧中断控制器 |
|---|---|---|---|---|
| 0 | `&cpu0` | `&cpu_0` | `&L17`，`cpu@3` | `&L14` |
| 1 | `&cpu1` | `&cpu_1` | `&L22`，`cpu@0` | `&L19` |
| 2 | `&cpu2` | `&cpu_2` | `&L27`，`cpu@1` | `&L24` |
| 3 | `&cpu3` | `&cpu_3` | `&L32`，`cpu@2` | `&L29` |

保留 hart 0 给普通域启动。OpenSBI 的 `lib/sbi/sbi_init.c` 指定 hart 0 冷启动，普通侧 [run.sh](../penglai-selinux-sdk/run.sh) 用 `taskset -c 0` 固定加载进程。这里的 0 是普通 Linux 逻辑 CPU，切换安全启动 hart 时保留它。把 hart 0 交给安全域还涉及冷启动、加载和授权流程的重新设计。

### 以 2+2 为例

下表每组的第一个 hart 是该域的 `boot-hart`。两个集合必须互斥，合起来覆盖 0 到 3。普通侧始终由 hart 0 启动。

| 方案 | 普通域 | 安全域 | `SECURE_HART_ID` | 安全 DTS 启用 |
|---|---|---|---|---|
| 3+1 基线 | 0、1、2 | 3 | 3 | `&L32` |
| 3+1 换核 | 0、1、3 | 2 | 2 | `&L27` |
| 2+2 | 0、1 | 2、3 | 2 | `&L27`、`&L32` |
| 1+3 | 0 | 1、2、3 | 1 | `&L22`、`&L27`、`&L32` |

**第一步，改 U-Boot DTS。** 在 `/chosen/opensbi-domains` 的两个已有节点内分别替换以下属性。保留 `regions`、`next-addr`、`next-arg1`、`next-mode` 等其他属性。

```dts
/* untrusted-domain */
possible-harts = <&cpu0 &cpu1>;
boot-hart = <&cpu0>;

/* trusted-domain */
possible-harts = <&cpu2 &cpu3>;
boot-hart = <&cpu2>;
```

同一文件下方将 `&cpu2` 的 `opensbi-domain` 改为 `<&tdomain>`。核对 `&cpu0`、`&cpu1` 指向 `&udomain`，`&cpu2`、`&cpu3` 指向 `&tdomain`。U-Boot 中四个节点都保持 `status = "okay"`，`cpu4` 到 `cpu7` 继续禁用。只改 `possible-harts` 会留下错误的实际归属。

**第二步，改 OpenSBI。** 在 `sm.h` 将 `#define SECURE_HART_ID 3` 改为 `#define SECURE_HART_ID 2`，与安全域的 `boot-hart` 一致。该宏指定唯一的验签启动核。`lib/sbi/sm/sm.c` 中的 `sm_run_sec_linux` 检查该 hart 的入口和 DTB 参数并向它发送 IPI，`lib/sbi/sbi_init.c` 的 `init_warmboot` 在该 hart 上等待、度量、验签并进入安全内核。

**第三步，改两份 Linux DTS。** 普通侧将 `&cpu_2` 改为 `disabled`，保留 0、1 为 `okay`，3 为 `disabled`。安全侧只将 `&L27` 改为 `okay`，保留 `&L32` 为 `okay`，`&L17`、`&L22` 为 `disabled`。核对两侧生成的 `.config` 均有 `CONFIG_SMP=y` 且 `CONFIG_NR_CPUS` 足够。保留现有 SATA、eMMC、串口和邮箱归属。

普通 DTS 末尾的中断列表也要同步。2+2 中普通侧只保留连续的前两个 hart，可将两个覆盖块改为以下内容。

```dts
&plic0 {
    interrupts-extended = <&cpu0_intc 0xffffffff &cpu0_intc 9
                           &cpu1_intc 0xffffffff &cpu1_intc 9>;
};

&PMU0 {
    interrupts-extended = <&cpu0_intc 13 &cpu1_intc 13>;
};
```

安全侧继承的 PLIC 列表已经按物理 hart 0、1、2、3 排列，保留原有上下文槽位。**非连续分配时不能把中间的 PLIC 项删掉再向前挪。** 例如普通域用 0、1、3 时，需补齐普通侧 hart 3 的中断描述，并保留 hart 2 的上下文位置，核对禁用节点处理及 PMU 路由。`drivers/irqchip/irq-sifive-plic.c` 按列表索引计算寄存器偏移。换核后要实测各侧中断和外设。

**第四步，验证安全从核。** 2+2 中只有 hart 2 执行上述度量流程。按 `lib/sbi/sbi_domain.c`、`lib/sbi/sbi_hsm.c` 和安全内核 `arch/riscv/kernel/cpu_ops_sbi.c` 的启动路径，hart 3 应先等待，由验签后运行的安全 Linux 通过 SBI HSM 启动到从核入口。不要把两个 hart 同时送到安全 Image 主入口。若只有 hart 2 上线，需检查 hart 3 的域归属、HSM 等待与启动返回值、从核入口、IPI 和中断映射。还应确认验签失败时安全主核与从核都没有进入安全 Linux。多核行为需单独验收。

## 3. 调整安全内存

### 固定起点，先算范围

以下方案保持 `TEE_ADDR = 0xc0000000`、证明页 `0x100000000`、安全 DTB `0x110000000` 和 512 MiB 动态 CMA 不变。区间均为左闭右开，结束地址等于起点加长度。DTS 的 `reg` 依次写起点高、低 32 位和**长度**高、低 32 位。

| 安全 RAM | `TEE_SIZE` | 结束地址 | 两侧对应的 `reg` | 安全命令行 | 按基址递增的各段十进制 order |
|---|---|---|---|---|---|
| 2 GiB | `0x80000000UL` | `0x140000000` | `<0x0 0xc0000000 0x0 0x80000000>` | `mem=2G` | 30 / 30 |
| 3 GiB | `0xc0000000UL` | `0x180000000` | `<0x0 0xc0000000 0x0 0xc0000000>` | `mem=3G` | 30 / 31 |
| 4 GiB | `0x100000000UL` | `0x1c0000000` | `<0x0 0xc0000000 0x1 0x0>` | `mem=4G` | 30 / 31 / 30，新增第三段 |
| 5 GiB | `0x140000000UL` | `0x200000000` | `<0x0 0xc0000000 0x1 0x40000000>` | `mem=5G` | 30 / 32 |

例如 5 GiB 的长度恰好等于当前 2 GiB 的结束地址。不要把结束地址填进长度栏。普通侧的整板 DRAM 描述保持 16 GiB，普通系统通过预留安全 RAM 让出空间。在原有 2 GiB MMZ 不变时，划给安全侧 3 GiB 后普通侧约剩 11 GiB，尚未扣除内核等开销。

### 以从 2 GiB 扩到 3 GiB 为例

1. **共享布局。** 在 `tee_layout.h` 设置 `#define TEE_SIZE 0xc0000000UL`。保留其他地址、窗口大小和边界检查。
2. **U-Boot DTS。** `tmem1` 继续从 `<0x0 0xc0000000>` 起，`order = <30>`，覆盖前 1 GiB。`tmem2` 继续从 `<0x1 0x00000000>` 起，将其 `order` 改成 `<31>`，覆盖余下 2 GiB。保留普通域 `regions = <&tmem1 0x0>, <&tmem2 0x0>, <&allmem 0x7>;` 和安全域原有配置。安全入口和 DTB 地址没变，`next-addr` 和 `next-arg1` 保持原值。
3. **普通 DTS。** 只改 `/reserved-memory/reservedtmemory@c0000000` 的 `reg` 为表中 3 GiB 对应值。节点名中的 `reservedtmemory` 沿用源码拼写。该区必须从普通页分配器中保留，且普通加载驱动需要线性映射，保持无 `no-map`、无 `reusable`。不要把普通侧整板 `MEMORY_SIZE_H/L` 改成安全内存大小。
4. **安全 DTS。** 将 `MEMORY_SIZE_H` 设为 `0x0`，`MEMORY_SIZE_L` 设为 `0xc0000000`。`memory@c0000000/reg` 和 `linux,cma/alloc-ranges` 共用这两个宏。保留 `&L50 { status = "disabled"; };`，防止继承另一段 `memory@80000000`。保留 `tee-report@100000000` 和 `secure-dtb@110000000` 两个固定预留。`CMA_SIZE` 仍为 `0x20000000`。
5. **安全 defconfig。** 仅将 `CONFIG_CMDLINE` 中的 `mem=2G` 改成 `mem=3G`，保留 `root=/dev/sda1` 和其他参数。此处 `CONFIG_CMDLINE_FORCE=y`，修改 U-Boot 环境变量不能覆盖它。起点由 DTS 给出。
6. **同步检查。** 更新源码中描述旧布局的注释及第 4 节中的检查预期。若改为 5 GiB，同样按表替换长度高低位、第二段 order 和命令行，无需恢复历史 DTB 地址。

### 其他容量和缩容限制

- 每个 `tmem` 段的长度是 `2^order` 字节，基址须按该段长度对齐。按地址递增拆分到恰好覆盖整个安全区。例如 4 GiB 需拆为从 `0xc0000000` 起的 1 GiB、从 `0x100000000` 起的 2 GiB、从 `0x180000000` 起的 1 GiB。新增 `tmem3` 后也要把 `<&tmem3 0x0>` 加入普通域的 `regions`，核对 PMP 表项容量和对应检查。不要扩大对齐范围侵占普通 RAM 或 MMZ。
- **不能直接缩到 1 GiB。** 此时结束地址为 `0x100000000`，证明页和 DTB 都越界。若缩容或搬移起点，按[安全内存布局与启动排错](HF106-secure-memory.md)重新安排 Image（含 BSS）、4 KiB 证明页、2 MiB DTB 窗口及 CMA，检查固定预留和普通侧 G2D 边界页。安全区不能与普通系统在用内存、设备区或 `[0x400000000, 0x480000000)` 的 MMZ 冲突。
- 若移动 Image 或 DTB，联动修改 `tee_layout.h`、U-Boot 域的 `next-addr` 和 `next-arg1`、两侧内存与预留节点、[签名脚本](../scripts/update_penglaifiles.sh)和 [run.sh](../penglai-selinux-sdk/run.sh) 的 `-imageaddr`、`-dtbaddr`。若移动证明页，还要同步写入方和固件读取方。重新签名并检查实际装载地址。
- **独立核验硬件隔离。** 当前安全域引用 `allmem 0x7`。OpenSBI 的 `lib/sbi/sbi_hart.c` 有启动时临时清理 PMP 表项的逻辑，`lib/sbi/sm/domain.c` 负责临时授权和回收。逐 hart 核验启动后和加载结束时的实际权限。设备树预留、验签成功和 Linux 可见容量均不能单独证明硬件隔离成立。

## 4. 重新构建、签名和离线检查

先按[制镜指南第 2 节](HF106-rootfs.md#2-从零准备构建机)装好依赖，在同一个 Bash 会话中从仓库根目录执行 `source ./setenv.sh`，输入 `4` 选择 HF106，准备可信的 `ROCKOS_TAR` 和所需登录配置。然后执行以下命令。

```bash
cd "$WORK_DIR"
make_all
```

构建失败时先解决报错。`make_all` 依次构建启动链、普通内核、安全内核和三份分区镜像。最后一步调用 `scripts/update_penglaifiles.sh`，重编驱动并根据实际安全 Image、DTB 和装载地址生成 `ccs-file`。**只改安全 DTS 中一个 CPU 的状态也需要重新签名。** 仅调整 hart 或 RAM 时可复用可信的用户空间基础 tar，仍建议成套重打包，确保内核、模块、DTB 和签名一致。

### 先读回构建结果

在同一 Bash 会话中查看生成的设备树。每个 CPU 节点依次显示节点路径、物理 hart 和状态。

```bash
cd "$WORK_DIR"
board_dtb=eic7700-hifive-premier-p550.dtb
normal=HF106/linux-eswin/arch/riscv/boot/dts/eswin/$board_dtb
secure=HF106/secure-linux-eswin/arch/riscv/boot/dts/eswin/$board_dtb
firmware=HF106/output/u-boot.dtb
for tree in "$normal" "$secure"; do
    echo "$tree"
    for node in /cpus/cpu@{0..3}; do
        printf '%s hart=%s status=%s\n' "$node" \
            "$(fdtget -tu "$tree" "$node" reg)" \
            "$(fdtget -ts "$tree" "$node" status)"
    done
done
fdtget -tx "$normal" /reserved-memory/reservedtmemory@c0000000 reg
fdtget -tx "$secure" /memory@c0000000 reg
fdtget -tx "$secure" /reserved-memory/linux,cma alloc-ranges
for region in tmem1 tmem2; do
    fdtget -tu "$firmware" "/chosen/opensbi-domains/$region" order
done
grep -E '^CONFIG_(CMDLINE|CMDLINE_FORCE|SMP|NR_CPUS)=' HF106/secure-linux-eswin/.config
```

以 2+2、3 GiB 为例，两个 `okay` 集合应分别为 `{0,1}` 和 `{2,3}`，三行地址和长度均为 `0 c0000000 0 c0000000`，两段 order 依次为 `30`、`31`。若增加了内存段，也要把它们加入循环。

### 再按目标配置检查成套镜像

仓库中的检查脚本固定以 3+1、2 GiB 为预期。自定义配置应同步修改对应断言，保留其他检查。下表列出 2+2、3 GiB 的例子。

| 文件 | 需同步的预期 |
|---|---|
| [check_hf106.sh](../scripts/check_hf106.sh) 的 CPU 和域检查 | `normal`、`secure` 的集合改成 `{0, 1}`、`{2, 3}`。域的 `ids` 分别为 `[0, 1]`、`[2, 3]`，首项对应启动 hart。核对每个 CPU 的域引用 |
| 同一脚本的 RAM 和 CMA 检查 | 匹配 `mem=3G`，两处 `reg` 改为 `0 c0000000 0 c0000000`，CMA 边界计算改为 `entry + 0xc0000000 - cma_size`。保留固定预留、Image 大小、签名摘要和镜像内容检查 |
| 同一脚本的域内存段检查 | 将统一判断 `order == '1e'` 改成逐段对照。脚本使用十六进制，`tmem1` 为 `1e`、`tmem2` 为 `1f`。5 GiB 时第二段为 `20`。若增减段，还要核对基址、phandle 和 `regions` 顺序 |
| [check_hf106_early.sh](../scripts/check_hf106_early.sh) | 将 `li a0, 3` 改成 `li a0, 2`。内核日志末地址为结束地址减一，即 `0x000000017fffffff`。512 MiB CMA 若贴顶分配，起点为 `0x160000000`，需对照实测日志。当前 QEMU 从 `0x80000000` 起提供 `-m 4G`，刚好覆盖 3 GiB 方案。5 GiB 方案需扩大模拟内存，例如 `-m 8G` |

若只改其中一个维度，保留另一维度的基线断言。4 GiB 方案也需扩大 QEMU 内存，可用 `-m 8G`。改过 CMA 容量时还要核对日志中的 MiB 和 `cma-reserved` 的 KiB 数值。不要通过删除断言来让检查通过。

```bash
cd "$WORK_DIR"
ls -lh HF106/output/{bootloader_HF106.bin,*-HF106-*.ext4}
read -rp '输入本次三份 ext4 共有的时间戳 YYYYMMDD-HHMMSS ' T
bash scripts/check_hf106.sh "$T" && bash scripts/check_hf106_early.sh "$T"
```

离线检查使用完整构建目录。QEMU 只模拟安全内核的早期寄存器交接和内存分配，无法验证板上 HSM 从核启动、真实中断路由、PMP、验签和 SATA。按[制镜指南第 3 节](HF106-rootfs.md#3-制作并检查镜像)为本次四个文件重新生成校验清单。

## 5. 上板验收和回退

先备份现有系统、业务数据及可回退的整套镜像。按[写盘前逐项对照](HF106-rootfs.md#4-写盘前逐项对照)及后续章节操作。使用本次的 `bootloader_HF106.bin` 更新 SPI NOR，`boot` 和 `root` 写到普通侧 eMMC 对应分区，`secure-root` 写到 SATA 第一分区。更新固件时注意文件名不带时间戳。不要混用旧批次的文件。

1. 冷启动后在 UART3 登录普通侧，核对普通 hart 集合及安全区预留。在普通侧 `cd /home/eswin/penglai` 后执行一次 `./run.sh`。
2. 从串口确认目标 hart 的 `measuring secure Linux and DTB` 和 `Authenticate succeed`。以 2+2 为例，度量核应为 hart 2。随后在 UART0 登录安全侧，确认 SATA 根挂载成功。
3. 两侧分别执行以下命令。对照第 2 节核对物理 hart 集合，观察串口、磁盘读写时中断计数是否增长。

```bash
grep -E '^(processor|hart)' /proc/cpuinfo
cat /sys/devices/system/cpu/online
findmnt -no SOURCE /
cat /proc/cmdline
sudo cat /proc/iomem
sudo dmesg | grep -Ei 'SMP|hart|PLIC|node +0:|reserved mem|CMA|Memory:'
grep -E '^(MemTotal|MemAvailable|CmaTotal|CmaFree):' /proc/meminfo
cat /proc/interrupts
```

4. 以 3 GiB 为例，安全侧早期 RAM 范围应为 `0xc0000000–0x17fffffff`（含末字节），普通侧应保留对应范围。确认固定预留和实际 CMA 不重叠。`MemTotal` 会扣除内核等开销，不能要求它恰好等于 3 GiB。再做双侧并发负载、存储和多次冷启动测试。
5. 若验签失败、两侧 hart 重合、从核缺失或内存范围异常，停止部署，保存两路串口日志，核对固件和分区批次。需要回退时恢复原配套固件及分区镜像。发布自定义配置时先保存各子模块提交，再在父仓库记录对应提交指针、检查脚本、配置表和测试结果。
