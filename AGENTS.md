# QingFeng 项目约定

## 依赖升级后主动跟进

- 每次新会话开始时，如果根目录的 `Manifest.toml` 和 `.runtime/dependency-review/Manifest.toml` 都存在，用 `cmp -s` 做一次只读比较。不同就核对实际包变化，不能只看 `git status`（Manifest 被忽略）。如果当前请求无关，简短提示待跟进的升级，不夹带无关改动。
- 用户说“升级了包”“更新了 Julia”“同步了依赖”“检查上游”等，或在本任务中改变 Julia、`Project.toml`、Manifest、`desktop/Cargo.toml`、`desktop/Cargo.lock` 或参考仓库版本时，主动执行下面的完整流程，不必等用户逐项提出。只要求分析时不改代码；有明确范围时遵循该范围。
- **只在 GitHub Actions 上验证。** 本机限于读取、静态比对、修改文件和按授权提交推送；不在本地运行 Julia/Pkg、应用、构建、测试、基准或 lint。不要为检查而升级包或重建环境。

### 1. 先确定真实版本和影响范围

1. 读 `docs/dependency-review.md`。比较升级前后 Manifest，按 UUID 核对包名、版本、`git-tree-sha1`、来源和 Julia 版本，包含增删、降级、同版本换源码及传递依赖。检查根和 `packages/*/Project.toml` 的 `[deps]`、`[weakdeps]`、`[extensions]`、`[extras]`、`[compat]`，区分运行、可选和测试依赖。涉及桌面桥接或打包时同时核对 Julia、JlrsCore、jlrs、Cargo.lock 和 `scripts/sysimage/Project.toml`。
2. 本机上游源码在仓库旁的 `../julia依赖包/`（当前为 `/home/custompkgs/julia依赖包/`）。先读 `VERSIONS.md` 查目录、使用方和 API 线索；版本依据是实际 Manifest、对应提交的源码树和 CI 解析日志，不是索引、最新分支或版本号相同这一点。注意 `arrow-julia/`、`Makie.jl/CairoMakie/` 子树及 `JlrsCore.jl.UPSTREAM.toml`。
3. 参考源码只读，不能写进 `[sources]`、`develop` 或打包。发现缺失、漂移时先说明；需要更新且获授权后，检查各仓库工作区、保留旧提交号，再用该目录的 `sync_dep_repos.py --update-drifted` 同步，不能覆盖本地改动。同步后复核版本和源码树。
4. 若旧快照缺失，用审查记录、过去的 CI 版本日志、上游 tags/reflog 交叉还原。浅克隆要比较两个实际版本，不把 `HEAD@{1}` 当成上次安装版本。证据不足就标为待确认，不声称检查过全部依赖。

### 2. 逐包检查、迁移和优化

- 对每个变动包比较对应版本的发布说明、`Project.toml`、源码、文档和上游测试。用 `rg` 追到 QingFeng 的实际调用，覆盖导入后未带模块前缀的函数、宏、扩展、动态调用、桌面桥接、预编译和测试；不能只看导出名或语义版本。
- 核对删除、改名、弃用、签名、关键字、默认值、返回类型、异常和资源生命周期。按涉及模块检查数值精度、随机种子、缺失值、表结构、`.qf` 往返、线程与 ABI 兼容。优先修复破坏性变化，再把已弃用或私有调用迁往稳定公开 API，保留 QingFeng 对外接口与原有数据兼容性。
- 主动查找能替代自实现或热点路径的新接口，例如批处理、预分配、减少复制和编译开销。落实有证据、语义等价、风险低的改进；改变统计结果、文件格式、默认行为或需重大升级的方案先说明取舍。只在确实需要时提高最低兼容版本，未测量不宣称加速。

### 3. 验证和交接

- 补针对变更的回归测试和必要文档。按用户授权只推送本次相关文件，用 GitHub Actions 检查受影响子包、根项目及相关桌面平台。核对实际解析版本、跳过项和失败原因；有性能结论时提供同条件的远程基准。没有代码变化时可复用已覆盖目标版本的 CI，不制造空提交。
- 用中文汇总“包名与旧版 → 新版、上游变化、项目调用点、必须迁移 / 可选优化 / 无需改动、已实施项、CI 链接与未验证项”。将审查记录更新到 `docs/dependency-review.md`，保留未完成事项。只有对应审查和验证完成后才更新本机 `.runtime/dependency-review/Manifest.toml` 快照；失败、部分完成或未确认时保留旧快照。不要提交本机 Manifest 或参考源码。
