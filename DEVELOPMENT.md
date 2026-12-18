# 开发与发布

本项目是同时支持《怪物猎人：荒野》和《怪物猎人：崛起》的 REFramework MOD。REF 原生菜单独立可用；REFF 是可选网页界面，荒野全身预览使用其原生预览接口。

安装与操作见 [README.md](README.md)，版本变化见 [CHANGELOG.md](CHANGELOG.md)，协作和兼容规则见 [AGENTS.md](AGENTS.md)。

## 代码分支

main：主分支
dev：开发版本
MHWS-Beta：旧版本荒野开发分支，仅作保留
MHR：旧版本崛起开发分支，仅作保留

## 项目结构

```text
ArmorVariantManager/
  reframework/
    autorun/
      ArmorVariantManager.lua          启动、游戏识别与生命周期装配
      ArmorVariantManager_Core/
        App.lua                        共享应用事务
        Config/                        存储、会话、归一化和全局设置
        Presets/                       分组、选择、合成、捕获与编辑
        Conditions/、Rules/、Runtime/  条件、规则与角色状态
        Games/Wilds/、Games/Rise/      各游戏 SDK、装备、材质和能力适配
        UI/Workspace.lua              当前编辑配置与选择状态
        UI/ImGui/、UI/Reff/            REF 绘制、REFF 序列化与 RPC 适配
        Documentation.lua             游戏内中英文帮助与历史记录
    plugins/
      ArmorVariantManager_Portrait.dll  荒野预览与姿态插件
      source/
        ArmorVariantManagerPortrait/  C++ 实现与原生离线测试
        ArmorVariantManagerRiseCutout/ 崛起材质派生、透明贴图合成、PAK 读取及原生回归
        Shared/                       Lua/sol2 构建输入、SDK 头和许可
    reff/plugins/monkeysama.avm/       REFF 清单与已构建页面
  natives/STM/ArmorVariantManager/Portrait/  相机、资源与 RT 资产
  natives/STM/ArmorVariantManager/Rise/Dissolve/  崛起三种风格的裁切、光边和墨线贴图
web/                                  Vue 页面、构建脚本与网页测试夹具
tests/                                Lua 回归、共享测试工具与发布测试
build_release.py                      发布目录、ZIP 与库存检查
.github/workflows/release.yml          tag 发布与同版本日志提取
```

共享业务不直接依赖游戏 SDK；游戏适配层处理托管对象和专属能力。界面通过 `App` 操作配置，角色活动状态不能混入界面选择状态。旧 JSON 与公开业务 `require` 转接仍有兼容用途，不按文件名批量删除。

## 溶解过渡

材质参数约定、出现方式和《荒野》的配置字段见 [docs/DISSOLVE.md](docs/DISSOLVE.md)。

`Runtime/Dissolve.lua` 是与游戏无关的溶解核心，只通过组件方法读写材质：

| 接口 | 作用 |
|---|---|
| `Dissolve.settings(duration, forward, appear)` | 构造一次过渡；`appear` 为 `Dissolve.MORPH`（原地互换）或 `Dissolve.REVERSE`（倒放） |
| `core:use(settings)` | 选定之后 `set_*` 使用的过渡；`nil` 为瞬间开关，并收回正在播放的动画 |
| `core:set_material(mesh, j, want, cur)`、`core:set_mesh(mesh, want, cur, allow_enable)` | 代替 `setMaterialsEnable`、`set_Enabled`；`cur` 为调用前的引擎值 |
| `core:material_target(mesh, j)`、`core:mesh_target(mesh)` | 动画期间返回目标显隐，没有动画时返回 `nil` |
| `core:update()` | 每帧推进一次 |
| `core:finish_all()`、`core:abandon()` | 脚本重置时播完并还原变量；切场景时只丢弃引用 |

动画期间引擎里的消失方仍是开启状态。凡是根据显隐决定是否写入的地方，读取都要经过 `material_target` / `mesh_target`，否则会把正在消失的材质当成已显示而跳过写入。

《荒野》的接入在 `Games/Wilds/Dissolve.lua`：`call` / `ui_call` 包装显隐读写，传给材质应用、预设捕获和 `MaterialView`；`Appearance.resolve` 在规则变化时调用 `rules_changed`，由引起变化的规则选过渡。

《崛起》的 `DissolveTransition` 可改用同一核心，对应关系为：`Dissolve.settings(duration, true, Dissolve.REVERSE)`；`SceneObject.call` 中的 `getMaterialsEnable` / `setMaterialsEnable` 分别改走 `material_target` / `set_material`；`tick` 改为 `update`。迁移时要确认的行为差异：

- `Dissolve_Flag`：核心只改 y 分量，`DissolveTransition` 在动画期间写入 `(1, 0, 0, 0)`。
- 《荒野》在 REF 和 REFF 中用「启用通用溶解」切换效果。桥接和配置保留 `dissolve_mode` 的 `universal` 和 `original` 字符串。关闭时仅专用模板通过 `Dissolve_Rate` 播放过渡。通用溶解的三种纹样由 `DrawDissolve.lua`、`AVM_WildsDraw.dll` 和 `Draw/AVM_WildsDrawWorker.exe` 处理。在原绘制上临时替换兼容管线并附加绑定姿态和进度输入，绘制结束即还原。安装包包含原生工作程序和无损压缩的私有 DXC 运行库，首次使用时在版本独立的 DrawCache 中校验并还原。构建和验证见 [直绘构建说明](tools/wilds_material/README.md)。
- 《崛起》的琥珀裂晶、银紫流光和墨染洇花支持原版 `PL_Default` 和已核对版本的 `Moon_MatCap`。原生模块读取当前装备网格的绑定姿态，为每个兼容槽生成独立的模型范围。着色器用原始顶点位置和这个范围生成三种纹样。Deferred 程序将彩边写入底色，Forward 程序将彩边合成到可见颜色。深度和阴影程序同步裁切，同时保留原材质的镂空、法线、自发光与 MatCap。其余槽沿用按像素裁切的网格或 UV 纹样，也兼容标量 `Dissolve`、贴花透明度及旧版双参数材质。
- 部件：核心也溶解整个部件；《崛起》目前不对部件调用。

## 开发环境

- **Lua 5.4**：运行离线回归与语法检查。
- **Python 3.10+**：运行测试入口和发布脚本，无需额外 Python 包。
- **Node.js 22.12+、npm**：网页开发及发布打包需要；依赖由 `web/package-lock.json` 锁定。
- **Windows x64、MSVC C++20、Windows SDK、CMake 3.25+**：仅修改预览原生代码时需要，GPU 测试使用 D3D12 WARP。
- **REFF 源码**：网页构建需要其 `web/sdk` 与共享 UI；运行可选预览时需要原生预览 ABI v1、网页布局协议 2。REFF 的 DLL 与宿主 EXE 必须成套更新。

原生依赖固定为 Lua 5.4.3、sol2 3.3.0，由 `Shared/LuaDependencies.cmake` 和 CPM 获取。已有下载缓存可继续复用。

## 日常检查

在仓库根目录执行。若 `lua` 不在 PATH，通过 `--lua` 或环境变量 `LUA` 指定可执行文件。

```powershell
python tests/run.py --lua lua

# 只运行本次改动影响的用例；仍编译全部运行 Lua
python tests/run.py --lua lua tests/entrypoint.lua tests/preset_editor.lua

# 发布输入、精确库存、注释处理和失败恢复
$env:LUA = "lua"
python -m unittest discover -s tests -p test_release.py
```

`tests/entrypoint.lua` 加载真实入口，覆盖两款游戏、缺少 REFF、脚本重置、保存失败及主要应用操作。其他用例直接断言配置、条件、多人角色状态与预览生命周期；不携带旧版本源码作对照。语法检查在一个 Lua 进程中完成，每个回归仍使用独立进程。离线测试不替代真实 SDK、多人时序和游戏画面；有相同候选的有效结果时复用，不反复全量运行。

### 网页

以下用相邻的 `../RE-FF` 源码目录作示例，也可设置环境变量 `REFF_ROOT`。

```powershell
npm --prefix web ci
npm --prefix web test
node web/scripts/reff.mjs typecheck --reff-root ../RE-FF
node web/scripts/reff.mjs dev --reff-root ../RE-FF
node web/scripts/reff.mjs build --reff-root ../RE-FF
```

开发服务为 `http://127.0.0.1:5178`；统一夹具在 `/tests/fixture.html`，`?preview&controls` 可检查预览状态、设置失败、语言和字号等场景。夹具不提供游戏人物或 GPU 验收。

生产构建直接更新 `reframework/reff/plugins/monkeysama.avm/ui/dist/` 并复制 REFF 许可。修改布局或交互后检查实际页面和关键操作；消费新 SDK 时确认可选能力失败不会阻断基础界面。

### 原生预览

以下以 Visual Studio 多配置生成器为例，在 x64 开发环境执行：

```powershell
cmake -S ArmorVariantManager/reframework/plugins/source/ArmorVariantManagerPortrait -B release/build/portrait -DBUILD_TESTING=ON
cmake --build release/build/portrait --config Release
ctest --test-dir release/build/portrait -C Release --output-on-failure
Copy-Item release/build/portrait/Release/ArmorVariantManager_Portrait.dll ArmorVariantManager/reframework/plugins/
```

原生测试检查桥接加载顺序、双游戏隔离、姿态、公开独立预览及 REFF 借用命令的像素/裁剪/资源租约。只有通过相关检查的 DLL 才更新到运行源码目录；同时维护 `source/THIRD_PARTY_LICENSES.txt`。

## 调色

字段格式、合并顺序与其他插件同时使用时的行为见 [docs/PALETTE.md](docs/PALETTE.md)。

- `Presets/Palette.lua`：`palette` 字段的读取、设置（`set`）、覆盖保存沿用（`carry`）与按合成顺序合并（`resolve`），不依赖游戏。
- `Runtime/Palette.lua`：写入器，只用组件方法读写 float / float4 参数。`apply(角色键, 网格, 部位覆盖)` 每帧比对后写入并记录原值；`begin` / `finish` 包住一个角色本帧的应用，丢弃不再出现的网格；`inspect` 给界面列参数；`reset` 在切场景时调用。
- 《荒野》在 `Games/Wilds/Palette.lua` 按部位查网格，`Games/Wilds/Application.lua` 包装处理器，在材质开关写入后应用，并提供 `material_params`。
- 全身预览在原生姿态同步确认网格和材质布局有效后，从对应猎人网格复制调色参数的实际值。取消覆盖后同步一次还原值，然后停止读取该参数。
- `monkeysama.avm.snapshot` 返回 `palette`，请求的 `materialEditing` 为 true 时返回材质编辑态数据。`monkeysama.avm.action` 处理 `material-param`、`material-params` 和 `material-undo`（`UI/Reff/Palette.lua`）。

材质映射（参数含义）：

- `Runtime/MaterialProfiles.lua`：映射的清洗（`clean`）、合并（`load`，同 id 替换）与按参数名识别（`describe`），不依赖游戏。格式与 RE Mesh Editor 的 `modules/mdf/param_profiles` 相同；`match.master` 按母材质路径匹配，没有母材质路径时不命中。
- `Games/Wilds/MaterialProfiles.lua`：内置映射，由 `tools/wilds/gen_material_profiles.py` 从 `tools/wilds/material_profiles/*.json` 生成，不要手改。从 RE Mesh Editor 的 `tools/gen_wilds_common.py` 更新 `wilds_common.json` 时，检查 `kind` 和 `note.zh/en` 的字段位置，重新生成后运行 `tests/material_profiles.lua`。
- 只有已加载的映射含 `match.master` 时，荒野适配层才读取提供参数的网格所用的松散 MDF。通过 `Mdf2.master_path` 只解析材质头，将母材质路径传给 `describe`。无路径时保留按名称匹配和同名借用。
- `Games/Wilds/Application.lua` 的 `material_profiles` 读内置映射与 `data/ArmorVariantManager/material_profiles/*.json`，第一次用到时读一次。`App.material_params` 给每个参数加 `meaning`，第三个返回值 `{ profiles, borrowed, errors }` 由 REFF 作为 `material_params` 结果的 `profile` 字段传给页面。

《崛起》接入时：后端提供 `palette`（含 `reset`）与 `material_params(part, material, weapon)`，在材质应用之后对每个角色、槽位调用写入器；外观上下文需要同时保存 `groups` 与 `targets`。

《荒野》MDF 导出、保存和备份还原由 `Runtime/MaterialFiles.lua` 和 `Runtime/Mdf2.lua` 处理。现行写入版本为 v45。原生文件接口只替换已存在的松散 MDF，在现有数据备份目录保留首次原件并比对调用方刚解析的文件内容。保存沿用游戏的加载流程。还原通过网格的 float / float4 接口同时恢复变化的运行值，文件落盘失败会回滚本次运行值变更。

MDF 还原将被暂停的覆盖值按装备与源 MDF 路径保存在 `ArmorVariantManager/mdf2_state/restored.json`。下次启动时，只有源文件仍等于备份，且当前预设覆盖值仍相同的参数或分量继续暂停。主动应用预设会清理当前装备的还原状态。编辑参数通过实际合成出的新值恢复变化的分量，保留其他暂停状态。

REFF 共用 `monkeysama.avm.action`。材质编辑模式用 `material-export`、`material-mdf-plan`、`material-mdf-save`，还原用 `material-mdf-restore`。导出请求的 `presetVersion` 接受 4 或 5，旧调用省略时仍输出 5，REFF 默认选择 4。快照的 `mdfBackups` 列出当前装备与备份不同的文件。还原会在写入任何运行值和磁盘文件之前比较两份 MDF 的布局。

`material-mdf-save` 可带 `clearWritten`。补丁按 float32 字节比对确定实际写入的分量。MDF 写回成功后，再清除当前预设的对应项并保存配置。配置保存失败时回滚本次 MDF 改动。已清除分量会从相应撤销记录中移除，同一记录里的其他分量仍可撤销。

## 生成发布包

### 崛起材质模块

`AVM_RiseCutout.dll` 和 `DissolveMaterials.avmdelta` 同放在 `reframework/autorun/ArmorVariantManager_Core/Games/Rise/bin/`。DLL 由 `plugins/source/ArmorVariantManagerRiseCutout/` 的同名 CMake target 构建。数据包将原版与 Moon 的两条差量指令流合并为一个 Zstd 帧，各自保留源文件和目标主材质的校验。一次后台材质准备任务按需解压一次并共用结果，已有有效主材质缓存可直接复用。`tools/rise_material/build.py` 接受 `--template PL_Default` 或 `--template Moon_MatCap` 以及本机提取的原模板。游戏运行时核对源文件和重建结果的 SHA-256，按装备实际引用的模板独立处理。当前直接着色路径与 Steam 16.0.2.0 的资源就绪流程配套。

原生入口 `request_direct(mesh, mdf, generation)` 从有效的松散资源或编号 PAK 补丁读取装备。它保留材质顺序、贴图表和作者参数，为布局匹配的槽追加 `AVM_Bounds` 和 `AVM_Effect`。成功时第四个 Lua 返回值记录实际扩展的槽，键为从 0 开始的槽号，值为该槽是否有有效的垂直高度。预热按风格跳过可直接绘制的槽，银紫对水平网格继续使用备用路径。派生材质保存到 `natives/STM/ArmorVariantManager/Rise/DirectCache/`，名称取自内容摘要。Lua 通过 `ready_material(path)` 等待主材质与贴图就绪，再在隐藏组件上检查该装备的绑定。后台贴图路径和已生成的 UV 资源继续服务自定义模板。共享 UV 备用帧由 request_shared(style) 在同一后台工作线程生成并原子发布到 SharedCache/g1_<style>/；Lua 按每帧时间预算预热资源，确认引擎就绪后使用。发布包仅保留原裁切遮罩与顺序图。原生共享帧回归 test_shared.py 接受优化前通用 ZIP 作为 --reference，对照全部帧和 mip，并检查跨进程复用与损坏修复。原有三套原生回归为 `test_direct.py`、`test_surface.py` 和 `test_cutouts.py`。`test_direct.py --help` 给出运行实物夹具测试所需的参数。

重建直接着色差量使用 Python 3.14、Windows 版 REasy 0.7.8 的 DXC 和 PySide6 环境。差量指令使用 Zstd 无损压缩，运行时还原相同的主材质。输入为本机提取的 `pl_default.mmtr.220427553`。顶点阶段传递模型绑定姿态的位置。三个 HLSL 文件在像素阶段读取材质范围，计算覆盖率和光边颜色。Forward 穿戴通道根据同一像素原底色与受光结果估算边缘亮度。Deferred 写入 RT1 的漫反射颜色，保留 RT0 的自发光和材质标识。构建脚本会编译相关渲染通道、检查主材质接口，并验证差量可还原完整着色器。原材质和目标材质的 SHA-256 在原生模块 DirectMaterial.cpp 中按模板记录。先分别生成两款模板的构建差量，再用 pack.py 按原版、Moon 顺序合并。只有合并包进入发布清单。

```powershell
python tools/rise_material/build.py <原版主材质> <输出.avmdelta> --reasy-source <REasy源码目录> --runtime-dir <含dxcompiler.dll的运行库目录> --python-libs <PySide6所在目录>
python tools/rise_material/pack.py <PL_Default构建差量> <Moon_MatCap构建差量> <输出DissolveMaterials.avmdelta>
```

`dev` 与 `main` 都保存完整源码，不再将去注释产物反向覆盖到 `main`。发布脚本不会替你构建 DLL 或网页；原生或网页变化时，先提交对应的已构建产物。

发布前，将 `CHANGELOG.md` 的“未发布”内容归入实际版本，例如 `## V5.0.0`。推送 `v5.0.0` tag 后，原有 Release 工作流会检出该 tag，生成通用包，并只截取对应版本标题下的正文作为发布日志；缺少或空的版本段会中止。Release 标题保持 `ArmorVariantManager v5.0.0`，附件保持 `ArmorVariantManager-v5.0.0.zip`。手动运行工作流时同样填写已存在的 tag。

本地检查同一打包路径，不会创建 tag 或发布 Release：

```powershell
npm --prefix web ci
python build_release.py --tag v5.0.0 --output-dir release/candidate --release-notes release/release-notes.md
```

上例生成：

```text
release/candidate/ArmorVariantManager_v5.0.0/
release/candidate/差分管理器_v5.0.0.zip
release/release-notes.md
```

tag 的版本会写入产物中的 Lua 入口和 REFF 清单，源码不改。省略 `--tag` 时沿用 Lua 入口版本，也可用 `--version` 指定本地候选版本；`--release-notes` 提取该版本日志到包外。

通用包供两款游戏使用，清单声明 `MHWILDS` 和 `MHRISE`。包内包含 Lua、独立预览 DLL、预览资产、崛起溶解模块、着色器差量、溶解纹理和 REFF 插件页面。《崛起》专用包同样带溶解模块和差量。派生的游戏材质仅在各自安装目录生成。必要许可合并到页面的 `avm-notices` 元数据，源码许可文件继续保留。Lua、JavaScript、CSS 和 HTML 注释在打包副本中移除，字符串与游戏内帮助内容不变。

同名产物已存在时默认拒绝覆盖，确认目标后才能用 `--overwrite`。旧自动化显式使用的 `--game wilds`、`--game rise`、`--game all` 仍保留原输出含义，日常构建不需要这些参数。

交付前检查实际 ZIP 库存和内容，在同一解压树运行入口回归，而不只检查开发源码：

```powershell
lua tests/entrypoint.lua path/to/unpacked/reframework/autorun
```

游戏内帮助由 `Documentation.lua` 独立维护，不从 README 自动生成。

材质合并包的原生解码测试随 `BUILD_TESTING` 构建，可用 CTest 执行。
`tools/rise_material/test_bundle_native.py --help` 给出对照旧通用 ZIP 与原版主材质的参数，检查两条原生指令流、实际还原结果与损坏输入。

## 部署与回退

部署、推送和远端发布需要当前任务授权。先确认目标游戏和安装目录，退出游戏及其 REFF 宿主，再备份 AVM 程序与用户数据；替换已加载的 DLL 前必须退出游戏。

只同步发布清单中的 AVM 自有程序项，移出已退休的旧 UI、旧输入桥及 `.bak.lua`。不要清理整个 `autorun`、共享 D2D 或 REFF 核心；用户 JSON 不随程序覆盖。保留安装清单与可独立执行的恢复办法，恢复时同样先退出游戏。

实机检查针对改动记录游戏、版本、场景及结果，例如预设切换/回滚、换装与切场、REFF 开关和预览缩放。失败时先恢复可用程序，再根据日志修复，不在用户会话中自动按键或重置脚本。
