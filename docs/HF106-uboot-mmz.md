# HF106 部署后修改 U-Boot、保存环境变量与调整 MMZ

适用于 HiFive Premier P550（HF106，16 GiB），以 `p550/3plus1-2g-sata-root` 分支[部署说明](HF106.md#源码和配置核对)中列出的四个子模块提交为准。示例保持普通域 hart 0–2、安全域 hart 3、安全内存 2 GiB。下面三项可以分开做，建议每次只改一项。

| 需求 | 最小改动 | 需要更新的内容 |
|---|---|---|
| 一块板临时试参数 | 在 U-Boot 执行 `env set` | 仅当前会话，复位后恢复 |
| 断电后仍使用这些参数 | 核对整套环境后执行 `env save` | 板载 Boot SPI Flash 的环境区 |
| 批量修改出厂默认值或板级初始化 | 改 `source/uboot-eswin`，执行 `make_bootchain` | `bootloader_HF106.bin`，另行处理旧环境 |
| 给普通 Linux 释放 MMZ | 改普通 Linux 的板级 DTS | 可以先单独试用一个普通侧 DTB，无需改固件或重刷 rootfs |

> 测试前接好能看到 U-Boot 提示符的串口，备份可启动固件、板上环境和原 DTB，并确认有独立恢复途径。构建机命令在主仓库根目录用 Bash 执行。串口命令在倒计时期间按键进入 U-Boot 后逐条执行。板上操作以实际运行的固件和存储布局为准。

## 1. 保存和恢复 U-Boot 环境

### 本分支将环境存在哪里

已编译的 U-Boot 2024.01 启用了 `CONFIG_CMD_SAVEENV=y` 和 `CONFIG_ENV_IS_IN_SPI_FLASH=y`。二进制里有 `env_sf_load` 和 `env_sf_save`。环境位于 Boot SPI 的总线 0、片选 0，独立于 eMMC 和 SATA 文件系统。

| 项目 | 构建值 |
|---|---|
| `CONFIG_ENV_OFFSET` | `0xD80000`，相对该 Flash 起点的字节偏移 |
| `CONFIG_ENV_SIZE` | `0x80000`，512 KiB |
| `CONFIG_ENV_SECT_SIZE` | `0x10000`，64 KiB，共 8 个配置扇区 |
| 覆盖范围 | `[0xD80000, 0xE00000)`，不含结束地址 |
| 冗余环境 | `CONFIG_SYS_REDUNDAND_ENVIRONMENT` 未启用，仅一份 |

在构建机上用下面命令核实自己的版本。若板上是厂商其他版本或存储布局不同，先确认其环境后端、分区边界、擦除粒度和固件升级范围。不要把表中的偏移直接用于裸写 Flash。

```bash
grep -E 'CONFIG_(CMD_SAVEENV|ENV_IS_IN_SPI_FLASH|ENV_SPI_(BUS|CS)|ENV_(OFFSET|SIZE|SECT_SIZE)|SYS_REDUNDAND_ENVIRONMENT)' HF106/uboot-eswin/.config
riscv64-linux-gnu-nm HF106/uboot-eswin/u-boot | grep -E 'env_sf_(load|save)$'
```

### 先记录原值，再试一次断电保存

1. 在串口中检查命令、记录启动日志和当前环境。用串口工具在本地保存 `env print` 的完整输出，妥善保管板号、MAC 地址等信息。若提示 SPI 探测失败、读取失败或 `bad CRC`，当前输出可能是回退的默认环境，先排查原因。全新板首次使用也可能没有有效环境。

   ```text
   version
   help env
   env print bootcmd bootdelay preboot fdtfile
   env print
   ```

2. 确认下面的测试变量名未被占用。先仅在 RAM 修改，检查值。此时如果想取消，执行 `reset` 即可。

   ```text
   env set p550_env_test lab01
   env print p550_env_test
   ```

3. 确认没有遗留临时启动参数、试验 DTB 路径或其他无关改动，再保存。`env save`（别名 `saveenv`）会把当前**整套环境**写入 Flash。等待擦除和写入完成并确认成功，再复位。失败时停止写入，保留完整串口日志。

   ```text
   env save
   ```

4. 重新上电并再次中断倒计时，执行 `env print p550_env_test`，应看到 `p550_env_test=lab01`。再检查 `env print bootcmd fdtfile`。若只想测试功能，删除该变量并保存，再冷启动确认测试变量消失。

   ```text
   env delete p550_env_test
   env save
   ```

部署时可按同样步骤用 `env set bootdelay 5` 延长串口倒计时。若原值为 2，回退时用 `env set bootdelay 2` 恢复之前的值，或用 `env default bootdelay` 取当前固件的编译默认值，检查后再保存。两种值可能不同。不要为了更新一个变量执行全量恢复默认、擦除环境或重建 GPT。

### 将当前环境另存为文本文件（可选）

串口日志已经足够逐项核对原值。需要文件时，本版也编入了 `env export` 和 FAT 写入命令。下面示例仅适用于已经确认 USB 盘是 `usb 0:1` 的 FAT 分区、目标文件不存在，且 `0x90000000` 起至少 512 KiB 可作临时缓冲区的情况。该地址也被本板更新脚本和 fastboot 使用。先执行 `bdinfo` 并核对当前内存用途，不要在升级、下载或加载镜像期间复用它。

```text
usb start
fatls usb 0:1
env export -t 0x90000000
env print filesize
fatwrite usb 0:1 0x90000000 HF106ENV.TXT ${filesize}
fatls usb 0:1
```

每条检查成功后再进行下一条，特别是导出失败时不要沿用旧的 `filesize`。文本文件是运行时变量快照，可能包含板卡标识和临时地址，不能作为原始 SPI 镜像烧写，也不能直接套用到另一块板。导出会设置 `filesize`，建议复位后再进行单独的持久化操作。

### 保存失败或升级后变量不生效

- [SPI 环境实现](../source/uboot-eswin/env/sf.c)的非冗余保存路径会对环境区解锁、擦除、写入，成功后再上锁。失败路径可能跳过重新上锁。若有异常，暂停后续写操作，核查供电、启动介质、[SPI 驱动](../source/uboot-eswin/drivers/spi/es_spi.c)、写保护状态和板级布局。不要通过关闭全局写保护来排查。写入期间禁止断电。
- 在已保存有效环境的板上，更新固件后旧值可能继续生效，新增的默认变量也可能缺失。用 `env default p550_profile` 单独载入第 2 节示例的编译默认值，`env print p550_profile` 确认后再决定是否保存。若要恢复旧固件的配置，取升级前的记录。整片擦除式升级可能同时清掉环境。
- 板级 `misc_init_r()` 会设置 `ram_size`，并按条件补充 MAC 和板号。`preboot` 也会设置运行时变量。若仅某个变量不保留，检查这些赋值点。本配置没有启用 `CONFIG_CMD_NVEDIT_INFO`，不用 `env info` 作为成功依据。
- `env save` 不能修改 Linux 设备树里的预留内存。两侧内核都启用了 `CONFIG_CMDLINE_FORCE`，改 `bootargs` 也无法可靠替换内核内建的 `root=` 或 `mem=`。不要将密钥或口令保存在环境中。

命令语义可查 [U-Boot 2024.01 环境命令](https://docs.u-boot.org/en/v2024.01/usage/cmd/env.html)，可用子命令以板端 `help env` 为准。

## 2. 修改 U-Boot 代码和出厂默认环境

`make_bootchain` 会重建 `HF106/uboot-eswin/`。所有长期修改都放在 `source/uboot-eswin/` 子模块中。

| 修改目的 | 文件 |
|---|---|
| 板级串口输出、外设初始化、环境变量赋值 | [hifive_premier_p550.c](../source/uboot-eswin/board/eswin/hifive_premier_p550/hifive_premier_p550.c) |
| 默认变量、`fdtfile`、加载地址、默认启动命令 | [hifive_premier_p550.h](../source/uboot-eswin/include/configs/hifive_premier_p550.h) |
| 功能开关及环境存储后端 | [hifive_premier_p550_defconfig](../source/uboot-eswin/configs/hifive_premier_p550_defconfig) |
| OpenSBI 域、启动 hart 和访问区域 | [U-Boot 板级 DTS](../source/uboot-eswin/arch/riscv/dts/eic7700-hifive-premier-p550.dts)，本例保持不变 |

### 用启动日志识别自定义固件

在 `board_late_init()` 函数体开头增加一行，保留原有初始化和返回值。

```c
puts("HF106 lab-a\n");
```

在头文件 `CFG_EXTRA_ENV_SETTINGS` 宏开头插入 `p550_profile`。下例只展示宏的前三行，后面的原有变量全部保留。注意字符串的 `\0` 结束符和续行符。

```c
#define CFG_EXTRA_ENV_SETTINGS \
    "p550_profile=lab-a\0" \
    "bootdelay=2\0" \
```

**核对实际的默认启动命令。** 本版 `.config` 显示 `run distro_bootcmd`，板级头文件末尾重新定义了 `CONFIG_BOOTCOMMAND`，最终二进制中的 `bootcmd` 为 `bootflow scan;`。`bootdelay` 也同时出现在配置和头文件中。修改时同步核对这些定义、最终二进制和板上已保存的值。

```bash
source ./setenv.sh              # 选择 4，HF106
make_bootchain                  # 失败时停止，不使用目录中残留的旧文件
cd "$WORK_DIR"
grep '^#define CONFIG_BOOTCOMMAND' HF106/uboot-eswin/u-boot.cfg
for f in u-boot.bin fw_payload.bin bootloader_HF106.bin; do
    echo "$f"
    strings "HF106/output/$f" | grep -E '^(HF106 lab-a|p550_profile=|bootcmd=)'
done
sha256sum HF106/output/bootloader_HF106.bin
```

按[部署说明](HF106.md)及对应板卡的厂商升级流程使用新 `bootloader_HF106.bin`。单独替换 eMMC 上的 Linux 文件不会更新嵌入固件的 U-Boot。更新前确认升级工具保留环境区和板卡信息区。上电后核对 `HF106 lab-a`、环境变量及原启动顺序。仅修改上述日志和默认值无需重新制作 SATA 根镜像。如需回退，恢复原启动固件并复核持久化环境。

## 3. 缩小或移除普通侧 MMZ

**默认保持 2 GiB。** MMZ（Media Memory Zone）是 ESWIN 为视频缓冲区等用途划出的专用物理内存池。空闲时，这块固定预留也不能供普通 Linux 应用直接使用。只有普通侧确实需要更多通用内存时，才考虑下面两种改法。

| 选择 | MMZ 大小 | 普通侧理论容量¹ | 相对默认释放 | 适用条件 |
|---|---:|---:|---:|---|
| 保持默认 | 2 GiB | 12 GiB | 0 | 设备依赖或峰值用量尚未确认 |
| 方案 A | 512 MiB | 13.5 GiB | 1.5 GiB | 仍需 MMZ，且实际并发负载在小池上通过验证 |
| 方案 B | 0 | 14 GiB | 2 GiB | 已确认业务不使用 MMZ、VB 及下述 SCPU 分配路径 |

¹ 按板载 16 GiB 减去安全域 2 GiB 和 MMZ 计算，尚未扣除内核及其他固定预留。两种方案都只增加普通侧可用内存。

### 先确认是哪一块内存

当前[普通侧板级 DTS](../source/linux-eswin/arch/riscv/boot/dts/eswin/eic7700-hifive-premier-p550.dts)中，`/reserved-memory/mmz_nid_0_part_0` 带 `no-map`，由 [ESWIN 保留内存驱动](../source/linux-eswin/drivers/memory/eswin/eswin_memblock.c)接管。源文件附近还有注释掉的旧方案和过时的「6G」标注。以实际编译的 DTB 为准。

| 区域 | 当前范围或大小 | 本例处理 |
|---|---|---|
| 板载 DRAM | `[0x80000000, 0x480000000)`，16 GiB | 保留 `memory@80000000` 原有范围 |
| 安全域 | `[0xc0000000, 0x140000000)`，2 GiB | 保留普通侧 `reservedtmemory@c0000000`、OpenSBI 域和安全侧内存配置 |
| 普通侧 MMZ | `[0x400000000, 0x480000000)`，2 GiB | 只调整这一项 |
| 普通侧和安全侧 `linux,cma` | 每侧 512 MiB，`reusable` | 保持不变，不按固定 MMZ 重复扣减 |
| 其他区域 | G2D 边界、NPU SPRAM、固件保留等 | 保留 |

[安全侧 DTS](../source/secure-linux-eswin/arch/riscv/boot/dts/eswin/eic7700-hifive-premier-p550.dts)没有启用 MMZ。本例只把内存还给普通 Linux，安全侧仍为 2 GiB。关闭 MMZ 后，普通侧在扣除内核和其他保留区之前约有 14 GiB，实际以 `MemTotal` 为准。

### 哪些场景可以移除

- 若仅使用普通 Linux 服务，且业务、驱动和其他固件都不依赖该专用物理地址区，可试移除。若在使用厂商多媒体、NPU 或 SCPU 业务，先查运行时使用的 heap、分配接口和峰值需求，优先试缩小。大块连续内存申请要在实际负载下验证。
- [保留内存 heap 驱动](../source/linux-eswin/drivers/memory/eswin/es_rsvmem_heap/eswin_rsvmem_heap.c)会按块名创建 heap。移除最后一块 MMZ 后，`/dev/dma_heap/mmz_nid_0_part_0` 不再可用。[MMZ VB 驱动](../source/linux-eswin/drivers/memory/eswin/es_mmz_vb/mmz_vb.c)找不到分区时会报 `No VB memory block was found or correctly initialized!` 并注销 VB 设备。
- 本分支普通侧启用了 `d0_ipc_scpu`。[SCPU IPC 驱动](../source/linux-eswin/drivers/crypto/eswin/eswin-ipc-scpu.c)的 `SCPU_IOC_ALLOCATE_MEM_BY_DRIVER_WITH_DMA_HEAP` 明确请求 `mmz_nid_0_part_0`。移除后这条分配路径会失效。若应用依赖它，应保留满足负载的 MMZ，或另行适配并验证驱动。不能假定它会自动改用 CMA。
- 只关驱动配置仍可能由内核早期扫描保留这块物理内存。只删 `no-map` 也会留下 `reg` 预留。应改普通侧 DTS 中的实际预留节点。

### 两种改法，任选一种

在 `source/linux-eswin/arch/riscv/boot/dts/eswin/eic7700-hifive-premier-p550.dts` 中找到**未被注释**的完整节点。

```dts
mmz_nid_0_part_0 {
    compatible = "eswin-reserve-memory";
    reg = <0x4 0x0 0x0 0x80000000>;
    no-map;
};
```

**方案 A 将 MMZ 缩到 512 MiB。** 仅将该块中的 `reg` 改为下行，起点保持不变。四个单元依次是起始地址高、低 32 位和长度高、低 32 位。自定义其他大小时要满足 `eswin_rsvmem_init_reserved_mem()` 的起点和长度对齐要求。

```dts
reg = <0x4 0x0 0x0 0x20000000>;
```

缩小后仍保留同名 heap。单次大块分配或多个服务同时申请缓冲区时，可能出现分配失败、视频丢帧或业务启动失败。即使普通 Linux 的可用内存充足，专用池也可能耗尽。请按第 4 节验证实际峰值负载。

**方案 B 完全移除 MMZ。** 删除上面整个 `mmz_nid_0_part_0 { ... };` 节点。保留外层 `reserved-memory` 及其他子节点，勿对整个文件批量替换 `0x80000000`。不要将长度填成零，驱动会拒绝零长度内存块。此方案会失去上述 heap 和 VB 设备。

两种方案都不需要调整安全域 PMP、签名加载地址、U-Boot 的内存大小或安全系统的 `mem=2G`。如需分别试验，建议从相同的默认 DTS 开始，每次使用新的输出目录和不同的测试文件名。

### 只编译测试用的普通侧 DTB

构建机上使用独立输出目录，不覆盖现有 `HF106/output`。下面假定普通内核仍使用 `eic7700_TUN_defconfig`。若已换内核版本或配置，使用与板上内核配套的源码、配置和 DTB。

```bash
export ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu-
out=$(mktemp -d)
board=eic7700-hifive-premier-p550
make -C source/linux-eswin O="$out" eic7700_TUN_defconfig &&
make -C source/linux-eswin O="$out" -j6 "eswin/$board.dtb"
dtb="$out/arch/riscv/boot/dts/eswin/$board.dtb"
echo "$dtb"
fdtget -l "$dtb" /reserved-memory
fdtget -tx "$dtb" /reserved-memory/reservedtmemory@c0000000 reg
fdtget -tx "$dtb" /reserved-memory/linux,cma size
sha256sum "$dtb"
```

安全区必须仍为 `0 c0000000 0 80000000`，CMA 为 `0 20000000`。方案 A 再执行下面的检查，应得到 `4 0 0 20000000`。方案 B 的节点列表中应无 `mmz_nid_0_part_0`。若检查不符，停止部署。

```bash
fdtget -tx "$dtb" /reserved-memory/mmz_nid_0_part_0 reg
```

### 保留原 DTB，先试一次启动

1. 在普通 Linux 先记录第 4 节的基线。普通侧不能访问 eMMC，直接改 SATA 上的 `/boot` 无效。正常停机后，从独立救援系统启动，核实 eMMC 的 `boot` 分区并备份，将它挂载到空目录 `/mnt/hf106-boot`。检查 `/mnt/hf106-boot/extlinux/extlinux.conf` 中当前启动项。本分支的启动项使用 `fdtdir /dtbs/linux-image-6.6.18-eic7x/`。[U-Boot 的 extlinux 解析](../source/uboot-eswin/boot/pxe_utils.c)会把它与 `fdtfile` 拼接。若板上使用显式 `fdt`、FIT 或其他启动脚本，先按实际机制确认选树方式，以下临时切换不一定生效。

2. 将构建机上 `$dtb` 指向的文件传到救援系统的 `/tmp/hf106-mmz-test.dtb`。比对两端 SHA-256。下面命令在救援系统执行，仅新增一个测试文件。若目的文件已存在，请换一个新名称并同步修改下一步命令。

   ```bash
   dest=/mnt/hf106-boot/dtbs/linux-image-6.6.18-eic7x/eswin/hf106-mmz-test.dtb
   sha256sum /tmp/hf106-mmz-test.dtb
   mountpoint -q /mnt/hf106-boot && test ! -e "$dest" &&
       sudo install -m 0644 /tmp/hf106-mmz-test.dtb "$dest" &&
       sha256sum "$dest" && sync
   ```

3. 确认写入成功并执行 `sudo umount /mnt/hf106-boot`。退出救援系统，拔除救援介质，重启进入 U-Boot。记录 `bootcmd`、`fdtfile` 和 `fdt_addr_r`。仅在确认当前 `bootcmd` 走本分支的 `bootflow scan;`、`fdt_addr_r` 有效且文件位置正确后执行。**本次不执行 `env save`。**

   ```text
   env print bootcmd fdtfile fdt_addr_r
   env set fdtfile eswin/hf106-mmz-test.dtb
   run bootcmd
   ```

4. 串口确认实际加载了新 DTB。若文件加载失败，U-Boot 可能回退到另一份设备树。遇到回退、内存布局异常或启动失败时，先复位恢复原配置，勿启动安全侧。确认第 4 节检查和业务回归通过后，再考虑持久化。

5. 长期部署建议把 DTS 改动提交到普通内核子模块，并更新主仓库子模块指针。按[主仓库流程](../README.md)在配套固件、两套内核和基础 tar 已备好的情况下执行 `make_kernel`、`make_minimal_images`，校验新一批镜像。只改普通侧 DTS 时可以单独部署核验过的普通侧 DTB，避免覆盖已有 rootfs。若决定长期使用自定义 `fdtfile`，每次内核升级都要确保新 `fdtdir` 中也存在对应文件。回退时在 U-Boot 恢复原记录的 `fdtfile` 并保存，再复位。未保存过临时变量时直接复位。

### 将改动交给其他开发者

子模块可能处于分离 HEAD 状态。先在要改的子模块上新建工作分支，确认起点是本项目锁定的提交。编译通过后，在子模块内提交源码，再在主仓库提交更新后的子模块指针。例如只改普通侧 MMZ 时，按下面的顺序操作。若已有自己的分支，可跳过创建分支。

```bash
git -C source/linux-eswin switch -c hf106/mmz-lab
# 在此修改并验证普通侧 DTS
git -C source/linux-eswin add arch/riscv/boot/dts/eswin/eic7700-hifive-premier-p550.dts
git -C source/linux-eswin diff --cached
git -C source/linux-eswin commit -m "Adjust HF106 normal Linux MMZ reservation"
git add source/linux-eswin
git diff --cached --submodule=log
git commit -m "Pin HF106 Linux with adjusted MMZ"
```

修改 U-Boot 时同样处理 `source/uboot-eswin` 和对应的源码文件。分享版本时要让使用者先能获取子模块的新提交，再同步主仓库指针。离线交付需同时提供这些子模块对象。

## 4. 上板验收与回退

### 判断实际加载了哪份设备树

先用默认 2 GiB 配置保存基线，再用候选 DTB 启动，在普通 Linux 上重复以下检查。设备树的 `reg` 按大端字节顺序显示。

```bash
grep -E '^(processor|hart)' /proc/cpuinfo
grep -E '^(MemTotal|CmaTotal|CmaFree):' /proc/meminfo
ls -1 /proc/device-tree/reserved-memory/
od -An -tx1 /proc/device-tree/reserved-memory/reservedtmemory@c0000000/reg
mmz=/proc/device-tree/reserved-memory/mmz_nid_0_part_0
if [ -d "$mmz" ]; then
    od -An -tx1 "$mmz/reg"
else
    echo "MMZ node absent"
fi
sudo cat /proc/iomem
sudo dmesg | grep -Ei 'reserved mem|eswin_rsvmem|mmz|No VB memory|cma|scpu'
ls -l /dev/dma_heap/
if [ -e /proc/umap/vb ]; then sudo cat /proc/umap/vb; fi
```

确认 `/proc/device-tree/reserved-memory/` 可读后，对照下表。为便于阅读，表中将每四个字节合为一组。

| 配置 | MMZ 的 `reg` | 驱动正常时的预期结果 |
|---|---|---|
| 默认 | `00000004 00000000 00000000 80000000` | 日志显示 2048 MiB，同名 heap 和 `/dev/mmz_vb` 存在 |
| 方案 A | `00000004 00000000 00000000 20000000` | 日志显示 512 MiB，同名 heap 和 `/dev/mmz_vb` 仍存在 |
| 方案 B | 节点不存在 | 同名 heap 和 `/dev/mmz_vb` 消失，当前内核可能打印上述 `No VB memory block` 日志 |

### 验证内存收益和业务影响

1. 比较同一内核下的 `MemTotal`，增量应接近第 3 节预估值。内核管理开销可能造成差异。`MemFree` 随负载变化，不宜作为主要判据。若节点仍为默认值，先检查串口中实际加载的 DTB 路径。
2. 确认普通侧为 hart 0、1、2，安全区预留仍在（`reservedtmemory@c0000000/reg` 应为 `00000000 c0000000 00000000 80000000`），再按[原启动顺序](HF106.md)运行 `run.sh`，检查度量、验签、hart 3 和 eMMC 安全根挂载。
3. 在默认配置和方案 A 下，用实际业务同时运行最高分辨率、最大路数的视频任务及需要的 NPU、SCPU 任务。分别在空闲、峰值和停止后读取 `/proc/umap/vb`（若存在），对照 `total size` 和 `free mem size`，并检查分配、读写和释放能否完成。该接口显示十六进制字节数，**只读即可**，写入会触发 [VB 驱动](../source/linux-eswin/drivers/memory/eswin/es_mmz_vb/mmz_vb.c)释放缓冲池。
4. 在方案 B 下运行计划保留的全部业务，确认没有服务依赖已移除的设备。检查日志中有无新增的 `dmabuf-heap alloc from kernel fail`、内存分配错误或设备超时。仅能正常登录无法证明外设可用。

### 回退条件

- 安全区或 hart 分配不符时，停止启动安全侧。验签失败、必要外设不可用或高负载下出现分配失败时，恢复原 2 GiB DTB 并复测。临时试启动且未保存环境时，复位即可。已保存时按第 3 节恢复原 `fdtfile`。
- 保存环境后至少验证一次断电重启。固件回退、环境回退和普通侧 DTB 回退分别处理。仅恢复其中一项可能仍沿用旧的启动参数或文件路径。

**离线验证范围。** 此前在独立副本中已编译第 2 节两处改动，确认日志字符串和默认变量进入 `u-boot.bin`、`fw_payload.bin` 和 `bootloader_HF106.bin`。单独重编的原始普通侧 DTB 与本分支现有产物逐字节一致。两种 MMZ 示例均已编译，反编译对比只改变目标节点。尚未在实体板上写入 SPI、测量可用内存或验证外设。原分支默认固件和 MMZ 配置保持不变。
