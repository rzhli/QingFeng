# QingFeng 依赖升级记录

这里记录已审查范围和后续事项，不参与依赖解析。升级流程见根目录 `AGENTS.md`。每轮记录日期、版本差异、调用点、迁移决定、性能证据、CI 和遗留项；不要用新记录抹掉尚未验证的事项。

## 2026-12-31 · 初始对比基线

根 Manifest 的 Julia 版本为 `1.13.6`。下表是本机直接外部依赖的版本索引，不是对全部上游代码的审查结论。`Survival` 仅用于测试，未在根 Manifest 中解析。桌面锁文件为 `jlrs 0.25.0`、`jl-sys 0.29.0`、`jlrs-sys 0.4.0`、`jlrs-macros 0.8.0`。

| 用途 | 已解析版本（跨包共享依赖仅列一次） |
| --- | --- |
| 数据与文件 | Arrow 2.8.1、CSV 0.10.17、CodecZlib 0.7.9、DataFrames 1.8.3、JSON 1.15.0 |
| 统计与建模 | Clustering 0.15.9、Distributions 0.25.137、GLM 1.9.5、HypothesisTests 0.12.3、MultivariateStats 0.10.5、Optim 2.3.2、StatsBase 0.34.14、StatsModels 0.7.10、Turing 0.49.1 |
| 图形、桥接与编译 | CairoMakie 0.15.16、JlrsCore 0.8.0、PrecompileTools 1.4.0 |
| 连接器 | DBInterface 2.8.0、HDF5 0.17.5、ODBC 1.3.2、Parquet2 0.2.37、Postgres 2.9.0、SQLite 1.11.0、Tables 1.14.0、XLSX 0.12.4、ZipArchives 2.6.1 |

### 本轮实际审查

旧版本来自本机参考仓库同步历史，不是旧 Manifest。三个新版本的源码树已与本机 Manifest 核对；[原调用的 CI](https://github.com/rzhli/QingFeng/actions/runs/52700284936) 使用这三个版本，数据库集成当时跳过。

- **Distributions 0.25.136 → 0.25.137**：三角分布 CDF 数值稳定性修复，项目未直接使用 `TriangularDist`，无需迁移。
- **JSON 1.13.4 → 1.15.0**：`packages/QFData/src/io_qf.jl` 的 `JSON.json` / `JSON.parse` 保持兼容，无需修改文件格式。若元数据写入成为瓶颈，再评估 `json_into!`，同时验证旧文件往返。
- **Postgres 2.8.1 → 2.9.0**：`packages/QFConnectors/src/db.jl` 和桌面已在 `734c55e` 接入可选的 `read_timeout`，最低版本改为 `2.9`。[后续 CI](https://github.com/rzhli/QingFeng/actions/runs/52896095304) 的 PostgreSQL 17 真实读写、超时及两端桌面测试均通过。批量写入和 `prepare=true` 尚未采用；评估时比较往返次数、吞吐量、事务失败语义及连接池兼容性。

### 还原升级差异

从仓库根目录执行以下只读比对。完整快照位于本机忽略目录；新克隆或清理 `.runtime` 后若缺少快照，按 `AGENTS.md` 使用上面的版本索引及历史 CI 恢复可确认部分。不要直接用升级后的 Manifest 冒充旧版。

```bash
python3 - <<'PY'
from pathlib import Path
import tomllib

def inventory(path):
    data = tomllib.loads(Path(path).read_text(encoding="utf-8"))
    packages = {"Julia": (data["julia_version"],)}
    for name, entries in data["deps"].items():
        for entry in entries:
            packages[entry["uuid"]] = (name, entry.get("version"), entry.get("git-tree-sha1"), entry.get("path"))
    return packages

before = inventory(".runtime/dependency-review/Manifest.toml")
after = inventory("Manifest.toml")
for key in sorted(before.keys() | after.keys()):
    if before.get(key) != after.get(key):
        print(key, before.get(key), "->", after.get(key))
PY
```
