---
name: triqs
description: 编写、部署、验证和诊断 TRIQS DMFT/DFT+DMFT 工作流，涵盖 CTHYB、CTSEG、DFTkit、DFTTools、solid_dmft、MaxEnt、MPI/HDF5、并行扩展、收敛、解析延拓和输运后处理。适用于本地工作站及通用 HPC 环境。
type: prompt
whenToUse: 用户需要编写或诊断 TRIQS/DMFT 脚本、安装 TRIQS 软件栈、配置 CT-QMC/MPI/HDF5、分析收敛、进行解析延拓或计算电导率等输运性质时使用。
---

# TRIQS / DMFT

本技能提供平台无关的 TRIQS 工作流。安装路径、编译器、MPI、模块系统、镜像和调度器均通过配置指定；不得把某台机器的用户名、主机名、IP、绝对路径、分区、账号、作业号或内部镜像写入通用正文和脚本。

## 版本与已验证经验

参考软件栈：TRIQS 4.0.2、CTHYB 4.0.1、CTSEG 4.0.1、Hubbard-I 4.0.0、Hartree-Fock 4.0.0、DFTkit 4.0.1、DFTTools 4.0.0、MaxEnt 4.0.1、solid_dmft 4.0.0。保持各组件稳定大版本兼容，记录 Git commit 或源码包 SHA256，不混用 `unstable`。

一次实际 Linux 部署使用 GCC 14.2、Intel MPI 2021.11 和 MKL 顺序线程版本完成验证：TRIQS 377/377、CTHYB 29/29、CTSEG 19/19、Hubbard-I 7/7、Hartree-Fock 3/3、DFTkit 20/20、DFTTools 13/13、solid_dmft 23/23 测试通过。串行及双 MPI rank 下均通过包导入、HDF5 往返和两步 Bethe DMFT 功能测试。该功能测试不替代生产计算的收敛验证。

MaxEnt 的一个上游 `Py_maxent_result` 随机 SVD 比较在该环境中出现约 15.9% 最大相对差；固定 SVD 子空间的后续严格比较通过，其余 32 项测试通过。不得将该例外描述成原始 33 项全部通过。

## TRIQS 4 接口规则

- 使用 `triqs.gfs` 和 `triqs.mesh`；旧代码中的 `pytriqs` 或 `triqs.gf` 需要迁移。
- `gf_struct` 使用 `[("up", 1), ("down", 1)]` 形式的字符串块名和整数尺寸。
- CTHYB 的 `h_int` 只包含相互作用项；二次项通过 `G0_iw` 或 `hloc0` 输入。
- 直接 CTHYB 接口的 `n_cycles` 是每个 MPI rank 的测量次数；solid_dmft 的 `n_cycles_tot` 是总测量次数。
- 共享 HDF5 只由主 rank 写入；主 rank 读入后按需 `mpi.bcast`，避免多 rank 同时写同一文件。
- 记录物理参数、求解器参数、源码版本和运行脚本。保存每轮 `G0_iw`、`G_iw`、`Sigma_iw`、占据数、化学势和收敛指标。

## 安装前检查

TRIQS 4 及其应用的联合构建建议具备：

- GCC >= 14、Clang >= 19 或 IntelLLVM >= 2023.1；检查编译器实际使用的 C++ 标准库，而不只看版本号。
- CMake >= 3.22、GNU Make 或 Ninja、Git（若使用 Git 获取源码）。
- MPI、FFTW、HDF5、Boost >= 1.70、GMP/GMPXX、BLAS/LAPACK、OpenMP。
- 独立 Python 环境，推荐 Python 3.12；安装 NumPy、SciPy、matplotlib、Mako、SymPy、Cython、scikit-image、numpydoc、decorator、tomli（旧 Python）及 clang Python 绑定。
- `mpi4py` 必须与最终使用的 MPI 匹配。HPC 上优先从源码构建并检查 `MPI.get_vendor()`，避免 Conda 或系统包意外引入另一套 MPI。

先复用系统或模块中的成熟依赖。缺少管理员权限时，将依赖安装到独立用户环境。不要把登录节点独有的库路径当作计算节点必然可用的路径。

## 可配置目录与脚本

建议用以下变量定义目录，默认值仅为通用约定：

```bash
export TRIQS_VERSION=4.0.2
export TRIQS_WORK_ROOT="${TRIQS_WORK_ROOT:-$HOME/triqs-stack/$TRIQS_VERSION}"
export TRIQS_BUILD_ROOT="${TRIQS_BUILD_ROOT:-$HOME/.cache/triqs-build/$TRIQS_VERSION}"
export TRIQS_PREFIX="${TRIQS_PREFIX:-$HOME/software/triqs/$TRIQS_VERSION}"
export TRIQS_CONDA_ENV="${TRIQS_CONDA_ENV:-$HOME/.conda/envs/triqs-$TRIQS_VERSION}"
```

`TRIQS_BUILD_ROOT` 可指向高速临时存储，但必须先确认其自动清理策略。安装前缀、Python 环境、版本清单、配置和重要日志放在持久存储。最终验证必须证明运行不依赖 build 目录。

技能脚本位于 `${KIMI_SKILL_DIR}/scripts/`：

| 脚本 | 用途 |
|---|---|
| `config.example.sh` | 可复制的平台配置模板 |
| `prepare_triqs.sh` | 创建 Python 环境、下载源码、记录 SHA256、准备离线依赖 |
| `build_triqs.sh` | 调度器无关的配置、编译、CTest 和安装 |
| `build_triqs.slurm` | 通用 Slurm 构建入口，不绑定分区或账号 |
| `verify_triqs.slurm` | 串行和双 rank 验证入口 |
| `verify_triqs.py` | 导入路径、HDF5、CTHYB 和 Bethe DMFT 功能测试 |

复制配置模板为 `config.local.sh` 后修改；本地配置不应进入公开分享包。常用平台变量包括：

| 变量 | 含义 |
|---|---|
| `TRIQS_CC/CXX/FC` | C、C++、Fortran 编译器 |
| `TRIQS_MPICC/MPICXX` | 与目标 MPI 匹配的包装器 |
| `TRIQS_MPIEXEC`、`TRIQS_MPIEXEC_NUMPROC_FLAG` | MPI 启动器及进程数参数 |
| `TRIQS_MODULES` | 可选的空格分隔模块列表；为空时继承当前环境 |
| `TRIQS_CMAKE_ARGS` | 额外的、以空白分隔的 CMake 参数 |
| `TRIQS_BLAS_VENDOR` | 可选 CMake `BLA_VENDOR`，如 `Intel10_64lp_seq` |
| `TRIQS_GMP_ROOT`、`TRIQS_LIBCLANG` | 可选依赖路径 |
| `TRIQS_CONDA_CHANNEL`、`TRIQS_PIP_INDEX` | 可替换的 Conda/PyPI 镜像 |
| `TRIQS_CODELOAD_BASE` | 可替换的源码 tarball 服务 |
| `TRIQS_BUILD_JOBS`、`TRIQS_TEST_JOBS` | 编译和测试并发数 |
| `TRIQS_COMPONENTS` | 需要构建的组件列表 |

## 通用安装流程

1. 阅读目标系统的调度器、模块、存储和网络文档，填写本地配置。
2. 运行 `prepare_triqs.sh`。它只准备环境和源码，不执行计算。
3. 在计算节点或交互式开发节点运行构建，不在受限登录节点编译或测试。
4. 默认顺序为 `triqs cthyb ctseg hubbardI hartree_fock dftkit dft_tools maxent solid_dmft`。DFTTools 4.0 的 converters 依赖 DFTkit；solid_dmft 的完整测试需要多个求解器和 MaxEnt。
5. 对每个组件运行 CTest。失败时先定位真实原因，不通过删除构建目录或跳过未知测试来掩盖问题。
6. 运行串行及双 rank `verify_triqs.py`，检查导入位置、HDF5 和实际 DMFT 功能。
7. 在最终加载环境中用 `ldd` 检查核心库和 Python 扩展，不应存在 `not found` 或指向临时 build/源码目录的依赖。

Slurm 示例：

```bash
source config.local.sh
bash "${KIMI_SKILL_DIR}/scripts/prepare_triqs.sh"
sbatch --export=ALL "${KIMI_SKILL_DIR}/scripts/build_triqs.slurm"
sbatch --export=ALL "${KIMI_SKILL_DIR}/scripts/verify_triqs.slurm"
```

分区、账号、QOS 和时间限制通过本地配置或 `sbatch` 选项指定。其他调度器直接调用同一个 `build_triqs.sh` 和验证脚本。

已有安装通常可通过以下方式加载：

```bash
export PYTHONPATH="${PYTHONPATH:-}"
export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}"
export CMAKE_PREFIX_PATH="${CMAKE_PREFIX_PATH:-}"
source "$TRIQS_PREFIX/share/triqs/triqsvars.sh"
```

若使用个人 Environment Modules/Lmod 文件，将模块依赖放在平台适配配置中，不写入通用技能。

## 并行与资源配置

- **参数扫描**：不同 `U/J/beta/mu/doping` 点优先拆成独立作业，每个作业使用适量 rank。
- **QMC 采样**：CTHYB/CTSEG/CTINT 主要通过 MPI 独立 Markov 链并行并归约测量。直接 CTHYB 的总测量数为 `N_rank * n_cycles`；固定每核采样会增加总样本，固定总样本时可减少每核采样。warmup 和许多状态会随 rank 重复，内存不会按 rank 分摊。
- **随机种子**：不同 rank 必须使用不同种子，例如 `34788 + 928374 * mpi.rank`。
- **k 点与输运**：`SumkDiscrete` 及 DFTTools 的多个 DOS、密度、谱函数和输运循环用 `mpi.slice_array` 分配 k 点，再 `all_reduce`。大 k 网格、多频率和多轨道更合适；小任务可能被通信和归约主导。
- **OpenMP/数学库**：部分 TRIQS 例程（如 `integrate_ptr`）支持 MPI + OpenMP，矩阵库也可多线程。CTHYB 4.0.1 的主要并行机制是 MPI，不能据此假设 OpenMP 或 GPU 加速。
- **AtomDiag**：不是分布式大规模 ED；广播本征值/本征矢不等于并行对角化，Hilbert 空间和内存仍受指数增长限制。
- **后处理**：逐模块检查。MaxEnt 的不同矩阵元或参数点可拆成独立任务，部分频率积分可用 MPI，但不能默认整个解析延拓自动并行。

每节点满足 `rank 数 * 每 rank 线程数 <= 可用物理核数`。纯 MPI 或小矩阵计算先设置 `OMP_NUM_THREADS=1`、`MKL_NUM_THREADS=1`、`OPENBLAS_NUM_THREADS=1`、`NUMEXPR_NUM_THREADS=1`。MKL 顺序线程版本可避免与另一套 OpenMP 运行时混用。

`I_MPI_FABRICS=shm` 仅用于 Intel MPI 的单节点测试或诊断，不能用于多节点生产。多节点需验证高速网络配置。扩展测试应保持总样本数、网格和物理参数一致，记录运行时间、内存和统计误差。

## DMFT 工作流

模型 DMFT 通常依次定义模型和 `gf_struct`，构造 `h_int`，初始化 `Sigma_iw` 或 `G_iw`，计算局部格林函数，利用 Dyson 方程更新 Weiss 场，调用杂质求解器，混合并检查收敛，最后保存每轮数据。

Bethe 晶格半带宽 `D=2*t` 时：

```text
G0^{-1} = iOmega_n + mu - t**2 * G_imp
```

一般晶格使用 `G0^{-1}=G_loc^{-1}+Sigma`，不能把 Bethe 条件套到一般色散上。

生产计算至少检查 `G_imp-G_loc`、`G0`、`Sigma`、占据数、化学势、QMC 平均符号、自相关、高频尾部和统计误差。DFT+DMFT 还需明确相关子空间、轨道顺序、相互作用基、目标填充、双计数和投影/嵌入映射。

## 电导率与后处理

DFTTools 的 `SumkDFTTools` 可计算直流/光电导率、Seebeck 系数和电子热导率。CT-QMC 结果用于实频率输运前必须解析延拓，并检查费米能级附近自能、延拓稳定性、速度矩阵元、k 网格、频率网格和能量窗口。官方现成转换流程主要覆盖 Wien2k 和 Elk；其他输入需要确认速度矩阵元接口。

## 已验证的通用排错经验

- Git 克隆不稳定时，优先使用目标环境推荐的镜像；脚本支持可配置的 codeload/tarball 服务并记录 SHA256。
- 计算节点可能不能联网。提前准备 CPM、CPM 缓存、c2py、spdlog 及其他源码依赖。h5 的 `FetchContent(c2py)` 与应用的 `external_dependency(c2py)` 是不同路径，分别配置 `FETCHCONTENT_SOURCE_DIR_C2PY` 和 `deps/c2py` 软链接。
- CTSEG 4.0.1 上游指定 `spdlog v1.15.1`，不要无故替换为其他版本。
- 编译器过旧或标准库不完整时更换工具链，不修改 TRIQS 源码来绕过 C++23/OpenMP 要求。一次 IntelLLVM 2024.0.2 与 GCC 11 标准库组合即因此失败，GCC 14.2 可正常构建。
- `mpi4py 4.1.2` 离线构建需要 Cython。必须检查它最终链接到目标 MPI。
- GMP 和 libclang 可装在独立持久环境中，通过 `TRIQS_GMP_ROOT` 和 `TRIQS_LIBCLANG` 显式指定，避免节点系统库差异。
- Intel MPI 的 OFI/UCX 初始化错误可先在最短双 rank 作业中诊断；单节点 `I_MPI_FABRICS=shm` 曾解决此类测试初始化问题。
- 在 `set -u` 脚本中 source `triqsvars.sh` 前，初始化可能未定义的 `PYTHONPATH`、`LD_LIBRARY_PATH` 和 `CMAKE_PREFIX_PATH`。
- 对上游机器敏感测试保留完整证据和说明。只有明确了解的例外才可单独排除，其他测试继续运行。

## 参考资料

- [TRIQS 文档](https://triqs.github.io/triqs/latest/)
- [TRIQS 源码](https://github.com/TRIQS/triqs)
- [CTHYB 文档](https://triqs.github.io/cthyb/latest/)
- [DFTTools 输运教程](https://triqs.github.io/dft_tools/latest/guide/transport.html)
- [solid_dmft 文档](https://triqs.github.io/solid_dmft/latest/)
- [MaxEnt 文档](https://triqs.github.io/maxent/latest/)
