# Python 程序运行示例

本页是可选的应用示例。新建的 HF106 根镜像没有预装示例所需的完整环境。请使用相同的 RISC-V 架构和兼容运行库打包，并按实际网络配置传输文件。首次登录方式见 [HF106 部署说明](HF106.md)。

为节省安全侧的内存和磁盘空间，可以在普通侧开发和打包。请在传输前核验程序及其依赖的来源，安全内核启动时的度量不涵盖 eMMC 安全根内的应用程序。

下面以一个随机数生成程序为例，它依赖 numpy 库。先在非安全环境编写程序 `random_array.py`，内容如下：

```python
import numpy as np

def main():
    # 生成一个随机数组
    random_array = np.random.rand(10)
    print("随机数组:", random_array)

    # 计算数组的均值
    mean_value = np.mean(random_array)
    print("数组的均值:", mean_value)

if __name__ == "__main__":
    main()

```

在普通侧准备可用的 Python 3、venv 和 pip。先配置可信软件源，确认所选版本支持 riscv64。进入 `random_array.py` 所在目录，在独立 Python 环境中打包。如缺少适配的 NumPy 或 PyInstaller 启动程序，需先准备对应架构的构建依赖或软件包。

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install numpy pyinstaller
python random_array.py
pyinstaller --onefile --collect-binaries numpy random_array.py
./dist/random_array
```

运行 `pyinstaller` 打包后，输出大致如下：

![run_pyinstaller](./images/run_pyinstaller.png)

确认安全侧 SSH 服务可用，将 `SECURE_IP` 设为安全侧实际地址，再传输单文件。

```bash
scp ./dist/random_array "eswin@${SECURE_IP}:/home/eswin/"
```

登录安全侧，执行 `~/random_array`。输出结果如下：

![runrandom](./images/run_random.png)


**常用参数**

- `--onefile`（`-F`）生成单个可执行文件。默认目录模式需要复制整个 `dist/random_array/`。
- `--collect-binaries numpy` 收集 NumPy 的二进制依赖。若还需数据文件和子模块，可按实际缺失内容选择 `--collect-data`、`--collect-submodules` 或 `--collect-all`。
- `-p` 用于添加模块搜索目录。可重复传入多个目录。
