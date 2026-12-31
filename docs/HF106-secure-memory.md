# HF106 安全内存划分与启动排错

适用于 `p550/3plus1-2g`。普通 Linux 使用 hart 0、1、2，安全 Linux 使用 hart 3。本文中的区间均为物理地址，含起点、不含终点。烧录分区和串口接线见 [HF106 部署说明](HF106.md)。

调整 hart 分配或安全 RAM 时，请对照[配置示例与重建检查清单](HF106-hart-memory.md)。下图和实测日志对应 3+1、2 GiB。

## 当前布局

![HF106 物理地址从上到下递增。普通侧预留整段安全 RAM，安全侧在分配 CMA 前固定保留证明页和 DTB 窗口。](images/hf106-memory.svg)

左图仅展示 16 GiB DRAM，范围为 `[0x80000000, 0x480000000)`。普通侧 MMZ 固定在 `[0x400000000, 0x480000000)`，调整方法见 [MMZ 说明](HF106-uboot-mmz.md)。图中省略了 G2D 边界的三个 4 KiB 预留页。另有 4 MiB NPU SPRAM 位于 `0x59000000`，在这段 DRAM 之外。

右图放大左图的安全域。黄色窗口是固定预留区。斜线区域是本次 QEMU 早期启动时安全内核分配的 CMA。普通侧也有 512 MiB 可复用 CMA，图中未指定起点。两侧实际选址分别查看各自串口的 `created CMA memory pool` 日志。

| 用途 | 地址范围 | 说明 |
|---|---|---|
| 安全 RAM 总范围 | `[0xc0000000, 0x140000000)` | 长度 `0x80000000`，即 2 GiB。普通 Linux 保留整段 |
| 安全内核 Image | 从 `0xc0000000` 开始 | 入口按 2 MiB 对齐。包括 BSS 在内的有效占用必须止于证明页之前，或恰好到其起点 |
| 证明信息 | `[0x100000000, 0x100001000)` | 固定保留 4 KiB，当前 OpenSBI 读取前 512 字节 |
| 安全 DTB | `[0x110000000, 0x110200000)` | 固定保留 2 MiB，文件从窗口首字节加载 |
| 安全侧 CMA | 预期 `[0x120000000, 0x140000000)` | 512 MiB 可复用连续内存池，启动时动态选址，实际范围以串口为准 |

后三块都在 2 GiB 内。旧 5 GiB 版的 `0x140000000` 是**长度**，加起点得到结束地址 `0x200000000`。本版中 `0x140000000` 是**结束地址**。旧版 DTB 地址 `0x186000000` 已越界。早期 2 GiB 版选用的 `0x120000000` 又恰好落在实测 CMA 起点。

[安全内核 setup_bootmem](../source/secure-linux-eswin/arch/riscv/mm/init.c) 先扫描 reserved-memory，之后才为外部 DTB 调用 memblock_reserve。动态 CMA 在扫描期间就可能选中 DTB 所在位置，即使启动时能读出设备树，后续分配也可能覆盖它。因此在[安全侧板级 DTS](../source/secure-linux-eswin/arch/riscv/boot/dts/eswin/eic7700-hifive-premier-p550.dts) 用两个固定 reg 提前占位。两个节点均保持映射，不加 `reusable` 或 `no-map`。

证明页存放启动标记和自定义信息。[sm_attest_sec_linux](../source/opensbi-eswin/lib/sbi/sm/sm.c) 先核对前 16 字节，再读取自定义字段。保留内存不会自动生成标记。迁移此页时需同时核对安全侧写入程序、写入时机和 [TEE_CUSTOM_FIELD_SIZE](../source/opensbi-eswin/include/sm/enclave_args.h)，并确保实际写入不越过页尾。

## 修改时按启动顺序核对

1. **先画出新范围。** 计算终点 `base + size`，核对板上实际 DRAM、固件、普通内核、initramfs、MMZ、DMA 池和其他保留段。检查安全 Image 的文件长度和头部偏移 16 处的 64 位小端有效长度，按两者较大值计算结束地址。当前驱动直接复制未压缩 Image，固件直接跳转入口，不要把 Image 头的 text_offset 再加到入口上。若添加安全侧 initrd，也要单独安排空间。
2. **更新 U-Boot 中的域配置。** 在 [U-Boot 板级 DTS](../source/uboot-eswin/arch/riscv/dts/eic7700-hifive-premier-p550.dts) 的 `/chosen/opensbi-domains` 核对 `tmem1/2`、`untrusted-domain/regions` 和 `trusted-domain`。每段长度是 `2^order` 字节，基址须按段长对齐。当前起点不能按 2 GiB 对齐，所以拆为从 `0xc0000000` 和 `0x100000000` 开始的两段 1 GiB，order 均为 30，普通域对两段的权限均为 0。新增段还需检查硬件 PMP 表项和项目中的临时授权、回收逻辑。安全域仍引用 `allmem 0x7`，单看 Linux 内存范围无法确认双向硬件隔离。
3. **同步普通侧预留。** 修改[普通侧板级 DTS](../source/linux-eswin/arch/riscv/boot/dts/eswin/eic7700-hifive-premier-p550.dts) 中 `reservedtmemory@c0000000`（沿用原拼写）的节点名和 reg，覆盖整个安全区。保留线性映射，[装载驱动](../penglai-selinux-driver/penglai-enclave-ioctl.c) 要通过 `__va()` 复制内容。不要只在普通侧预留 DTB，也不要全局替换相同数字的设备地址或 dma-ranges。普通侧 MMZ 另见 [U-Boot 与 MMZ](HF106-uboot-mmz.md)。
4. **同步安全侧可见 RAM。** 检查安全 DTS 中的 `memory@c0000000`、`MEMORY_SIZE_H/L`、`linux,cma` 的 `alloc-ranges` 和 `CMA_SIZE`，以及两个固定预留节点。reg 四个数依次是地址高、低 32 位和长度高、低 32 位。保留 `&L50 { status = "disabled"; };`，否则还会继承 `memory@80000000`。本内核的 early_mem 只解析容量，旧写法 `mem=5G@0xc0000000` 不能修正错误起点。同步检查 [eic7700_defconfig](../source/secure-linux-eswin/arch/riscv/configs/eic7700_defconfig) 和生成的 .config，当前 `CONFIG_CMDLINE_FORCE=y` 且 `mem=2G`，只改 U-Boot 环境变量无法解除限制。
5. **对齐装载、度量和跳转地址。** 修改驱动与 OpenSBI 共用的 [tee_layout.h](../source/opensbi-eswin/include/sm/tee_layout.h)。当前校验假设从低到高依次是 Image、证明页、DTB。如果改变顺序，需一起调整编译期和运行时边界判断。同步 [制镜签名参数](../scripts/update_penglaifiles.sh)、[run.sh](../penglai-selinux-sdk/run.sh)、[手动签名示例](../penglai-selinux-sdk/sign_tool/README.md) 和固件的两个属性。

   | 载荷 | 签名及 host 参数 | trusted-domain | 传入安全内核 |
   |---|---|---|---|
   | Image | `-imageaddr 0xc0000000` | `next-addr = <0x0 0xc0000000>` | PC |
   | DTB | `-dtbaddr 0x110000000` | `next-arg1 = <0x1 0x10000000>` | a1 |

   OpenSBI 启动域时将参数写入目标 hart 的 scratch。[sm_run_sec_linux](../source/opensbi-eswin/lib/sbi/sm/sm.c) 在回收普通侧临时访问权限后、发送 IPI 前检查装载范围和目标参数。[hart 3 验签通过后](../source/opensbi-eswin/lib/sbi/sbi_init.c) 将 a1 传给安全内核。普通 U-Boot 的 fdtfile、fdt_addr_r 和普通域的 next-arg1 控制另一条启动路径。[旧的 case 89](../source/opensbi-eswin/lib/sbi/sbi_ecall_penglai.c) 也使用 TEE_DTB_ADDR，但仍传 a0=0，本次未验证该路径。
6. **重新签名并成套更新。** 摘要输入依次是 64 位小端 Image 地址、原始 Image 字节、64 位小端 DTB 地址、原始 DTB 字节。只改地址也要重新签名。按 [README](../README.md) 重新执行 make_bootchain、两套内核构建和 make_minimal_images。修改持久源码应在 source 下进行，避免直接改 HF106 构建副本。同步修改下面两份检查脚本里的目标范围、节点名和预期日志。保留一套可回退的固件和分区备份，避免旧固件、已加载的旧模块和新载荷混用。安全 Image、DTB 与 ccs-file 位于普通 root 的 `/home/eswin/penglai/`，单独更新 SATA 根分区不会替换它们。

## 验证和排错

在新构建的仓库根目录运行，参数取自同批输出文件名。第一个脚本需要 debugfs、fdtget、lsinitramfs 和支持 SM3 的 Python hashlib，第二个还需 RISC-V 交叉工具链和 qemu-system-riscv64。

```bash
T=20261230-211317  # 自行构建时换成实际输出文件的时间戳
bash scripts/check_hf106.sh "$T"
bash scripts/check_hf106_early.sh "$T"
```

[离线检查](../scripts/check_hf106.sh) 比较固件内嵌 DTB、分区内容和启动参数，并复算 ccs-file 前 32 字节的 SM3 摘要。[早期启动检查](../scripts/check_hf106_early.sh) 使用 QEMU virt 默认固件和跳转程序模拟 a0、a1 与 PC，核对 Linux 打印的内存区间。它只采样早期日志，随后终止虚拟机。虚拟硬件无法覆盖板上 Penglai 验签、PMP、外设或 SATA 根挂载。

本次 `20261230-211317` 的安全 Image 头声明的有效占用结束于 `0xc1a6d000`。QEMU 显示两段固定预留均为 non-reusable，512 MiB CMA 从 `0x120000000` 开始。早期批次另用 QEMU 监视器在内存初始化后从 `0x110000000` 回读了 146005 字节，与镜像内 DTB 完全一致。这是一次早期采样，后续仍需做负载测试。

上板冷启动后，先在普通侧用 `sudo cat /proc/iomem` 核对安全区已保留，再执行 `./run.sh`，同时查看两路串口。

| 现象 | 优先检查 |
|---|---|
| 装载返回 EINVAL 或日志出现 `secure payload layout mismatch` | 核对实际运行的驱动、脚本、160 字节 ccs-file、Image/DTB 长度及固件 PC、a1。检查板上是否仍有旧启动固件或旧模块 |
| 度量失败或通过后无内核输出 | 核对签名公钥和文件原始字节，检查 `hart3 args` 的前两个值为 `110000000, c0000000`，再检查 UART0 和 earlycon |
| 可用内存起点偏低或容量不符 | 查 `Early memory node ranges`，预期含首尾地址 `0xc0000000–0x13fffffff`。核对继承的内存节点、强制命令行和高低 32 位，不能只看 MemTotal |
| CMA 分配失败或负载下出现异常 | 查 `tee-report@100000000`、`secure-dtb@110000000` 的 non-reusable 日志和 `created CMA memory pool` 的实际起点、大小，核对各段不重叠。检查 /proc/meminfo 的 CmaTotal、CmaFree，并测试实际 DMA 负载 |
| 已挂载 SATA，但证明失败 | 检查证明页写入端、启动标记和证明服务，分别验收启动与证明功能 |

若物理范围、预留或跳转参数不符，先停止部署并恢复匹配的整套版本。上板还需验证冷启动、重启、SATA 读写和证明流程。
