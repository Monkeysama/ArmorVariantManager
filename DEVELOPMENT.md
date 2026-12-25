# 开发与发布

本项目是同时支持《怪物猎人：荒野》《怪物猎人：崛起》和《生化危机 4 重制版》的 REFramework MOD。REF 原生菜单独立可用；REFF 是可选网页界面，荒野全身预览使用其原生预览接口。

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
        Games/RE4/                     RE4 独立适配：Main.start、v3 模型（ModelV3 / OpsV3 / Presets）、条件、REF 面板（ImGuiV3）与 REFF 接口（见目录内 AGENTS.md）；显隐经 Utils.visibility_* 统一编号材质与网格可见性组（Viscon.lua）
        Games/RE9/                     RE9 适配：角色目标，其余复用 Games/RE4；差异经 Games/RE4/GameProfile.lua 选定
        UI/Workspace.lua              当前编辑配置与选择状态
        UI/ImGui/、UI/Reff/            REF 绘制、REFF 序列化与 RPC 适配
        Documentation.lua             游戏内中英文帮助与历史记录
    plugins/
      ArmorVariantManager_Portrait.dll  荒野预览与姿态插件
      source/
        ArmorVariantManagerPortrait/  C++ 实现与原生离线测试
        Shared/                       Lua/sol2 构建输入、SDK 头和许可
    reff/plugins/monkeysama.avm/       REFF 清单与已构建页面
  natives/STM/ArmorVariantManager/Portrait/  相机、资源与 RT 资产
web/                                  Vue 页面、构建脚本与网页测试夹具
tests/                                Lua 回归、共享测试工具与发布测试
tools/re4/                            RE4 调试脚本与探针存档，不进发布包
tools/re9/                            RE9 默认贴图失效规则的生成脚本（gen_material_effects.py，由 RE4 规则与 RE9 null 贴图清单生成 Games/RE9/MaterialEffects.lua；改了 RE4 规则后重新运行，--check 检查是否过期）
build_release.py                      发布目录、ZIP 与库存检查
.github/workflows/release.yml          tag 发布与同版本日志提取
```

共享业务不直接依赖游戏 SDK；游戏适配层处理托管对象和专属能力。`Game.detect` 标记为 `standalone` 的游戏（RE4、RE9、Onimusha）由入口直接调用 `Games/<游戏>/Main.lua` 的 `start({game, version, author})`，不装配共享 `App` 与预览；RE4 的 REFF 接口在 `Games/RE4/Reff.lua`，只复用共享的 `UI/Reff/Bridge.lua` 注册；它的配置模型与 MH 的 groups 不同，迁入共享界面前先证明旧配置行为不变。界面通过 `App` 操作配置，角色活动状态不能混入界面选择状态。旧 JSON 与公开业务 `require` 转接仍有兼容用途，不按文件名批量删除。

## 开发环境

- **Lua 5.4**：运行离线回归与语法检查。
- **Python 3.10+**：运行测试入口和发布脚本，无需额外 Python 包。
- **Node.js 22.12+、npm**：网页开发及发布打包需要；依赖由 `web/package-lock.json` 锁定。
- **Windows x64、MSVC C++20、Windows SDK、CMake 3.25+**：编译原生插件时需要，GPU 测试使用 D3D12 WARP。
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

开发服务为 `http://127.0.0.1:5178`；统一夹具在 `/tests/fixture.html`，`?preview&controls` 可检查预览状态、设置失败、语言和字号等场景；`?re4` 切到 RE4 页面（内存中的 v3 配置；`&re4-v2` 先给旧配置以检查迁移入口，`&re4-empty` 无角色，`&re4-null` 空 Lua 表）。网页入口 `Root.vue` 按快照的 `game` 渲染 MH 的 `App.vue` 或 `src/re4/` 下的 RE4 页面。夹具不提供游戏人物或 GPU 验收。

生产构建直接更新 `reframework/reff/plugins/monkeysama.avm/ui/dist/` 并复制 REFF 许可。修改布局或交互后检查实际页面和关键操作；消费新 SDK 时确认可选能力失败不会阻断基础界面。

### 鬼武者原生加速

独立的 `ArmorVariantManager_Native.dll` 使用 Windows x64、MSVC C++20、CMake 3.25+、共享 REFramework SDK 和 Lua 5.4.3。离线构建可传 `-DAVM_LUA_SOURCE=<Lua 5.4.3 源码目录>`。测试用模拟 SDK 加载实际 DLL，覆盖游戏隔离、脚本重载、部件变化和过场候选筛选。

```powershell
cmake -S ArmorVariantManager/reframework/plugins/source/ArmorVariantManagerNative -B release/build/native -A x64 -DBUILD_TESTING=ON
cmake --build release/build/native --config Release
ctest --test-dir release/build/native -C Release --output-on-failure
Copy-Item release/build/native/Release/ArmorVariantManager_Native.dll ArmorVariantManager/reframework/plugins/
```

通用包和生化版包含此 DLL。仅鬼武者注册 `avm_native`。缺少 DLL 或宿主 Lua 不兼容时继续使用 Lua 搜索。首次安装 DLL 后需重启游戏。

鬼武者读取 `reframework/data/ArmorVariantManagerOnimusha/Diagnostics.json`。用 `{"enabled":true}` 开启性能采样，用 `{"enabled":true,"native":false}` 对照纯 Lua 路径，修改设置后重载脚本。日志中的 `native=v1` 表示接口已注册。每 600 帧输出玩家复用帧数、演员和 Motion 扫描成功次数、过场复用帧数和原生失败次数。失败后该入口暂停 120 帧再试，期间继续走 Lua。

过场优先使用经原生回查的场景 GUID，缺失时可用已验证的名称或同帧组件索引。按索引重取时核对数组长度、对象名、重复实例和 Motion 资源，结果不一致时整批退回 Lua。日志中的 `guidRoots`、`indexedRoots` 分别记录经 GUID 和索引成功解析的根对象数。

战斗中，DLL 每帧核对玩家部件、所属对象和资源路径。稳定时每 30 帧由 DLL 检查两层子节点，发现候选或接口不可用时交由 Lua 确认。菜单创建和换装钩子触发即时探测，另每 120 帧只查询角色管理器，缺少创建钩子时每 30 帧补查。脚本首次绑定、菜单创建或换装、直接定位异常和已绑定副本失效时可按名称恢复 Player_UI。创建和换装后最多补查两次，正常关闭状态不按名称搜索。补查与子节点检查错开 15 帧。日志中的 `treeChecks` 和 `menuChecks` 记录稳定复核时两项检查各自的次数。新部件、对象变化或复核失败会触发重绑。依赖材质或贴图识别身体的模型仍定期重查资源。

鬼武者原生部件复核成功时，DLL 可在同一次调用里填入当前各槽的材质数。只有本帧明确返回的表可用于玩家布局，组号仍由 Viscon 维护。实例、所属对象或路径改变时重新绑定。旧 DLL、材质数读取失败、菜单和过场使用 Lua 查询，面板不使用主循环里的数量。日志中的 `layoutHits` 统计原生返回完整材质数的次数。

性能日志每 600 帧报告 P95、P99 和最慢帧。`detail ms` 按调用统计 treeNative、treeLua、menuProbe（管理器查询）和 menuSearch（按名称恢复）的次数、平均值和最大值，耗时已计入 targets。

鬼武者的 `steady ms` 单列面板关闭、复用单个玩家目标的帧，排除首次绑定、过场副本和面板开启帧。每 600 帧窗口内，`over1`、`over2`、`over4` 分别统计主回调超过 1、2、4 毫秒的次数，阈值累计。其后是该窗口最慢复用帧的序号和耗时分项。`tree`、`probe`、`drift` 分别表示该帧的子节点复核、菜单查询和分散显隐检查耗时，`driftFound` 表示分散检查检测到了开关变化。这些分项已计入总耗时。未复用目标的慢帧仍看原来的 `slowest ms`。

鬼武者首次读取或刷新预设库时，DLL 的可选接口 `preset_files()` 只列出同一 REFramework 数据目录下 `ArmorVariantManagerOnimusha/presets` 的直属 JSON 文件。预设内容仍由 Lua 读取，已有索引一致时跳过重写。旧版 DLL、禁用原生或枚举异常时，Lua 用当前游戏的目录筛选 `fs.glob`，失败再读索引并探测编号文件。

诊断中的 `panelOpenSnapshot` 和 `panelOpenDraw` 分别记录独立面板每次打开时的快照和第一次绘制，后续刷新记为 `panelSnapshot` 和 `panelDraw`。`presetScan` 包含列目录、读取预设和维护索引，`presetNative` 表示原生列目录成功，`presetGlob` 表示调用了 Lua 的全目录遍历。分项存在包含关系，不能相加计算总耗时。

鬼武者调色按需读取 MDF2 原值，按文件路径缓存字节和已查询的参数位置。遇到非常规分量数或解析异常时尝试完整解析。变量先按名称哈希定位，并核对索引范围、名称和类型，失败时只对该材质改用完整枚举。调色界面和导出仍能获取完整参数列表。性能日志的 paletteOriginal 记录原值查询耗时，paletteDirect 和 paletteFallback 分别记录首次直接定位与回退枚举，已缓存的变量不重复计数。

### 原生预览

以下以 Visual Studio 多配置生成器为例，在 x64 开发环境执行：

```powershell
cmake -S ArmorVariantManager/reframework/plugins/source/ArmorVariantManagerPortrait -B release/build/portrait -DBUILD_TESTING=ON
cmake --build release/build/portrait --config Release
ctest --test-dir release/build/portrait -C Release --output-on-failure
Copy-Item release/build/portrait/Release/ArmorVariantManager_Portrait.dll ArmorVariantManager/reframework/plugins/
```

原生测试检查桥接加载顺序、双游戏隔离、姿态、公开独立预览及 REFF 借用命令的像素/裁剪/资源租约。只有通过相关检查的 DLL 才更新到运行源码目录；同时维护 `source/THIRD_PARTY_LICENSES.txt`。

## 生成发布包

`dev` 与 `main` 都保存完整源码，不再将去注释产物反向覆盖到 `main`。发布脚本不会替你构建 DLL 或网页；原生或网页变化时，先提交对应的已构建产物。

发布前，将 `CHANGELOG.md` 的“未发布”内容归入实际版本，例如 `## V4.4.0`。推送 `v4.4.0` tag 后，原有 Release 工作流会检出该 tag，生成通用包，并只截取对应版本标题下的正文作为发布日志；缺少或空的版本段会中止。Release 标题保持 `ArmorVariantManager v4.4.0`，附件保持 `ArmorVariantManager-v4.4.0.zip`。手动运行工作流时同样填写已存在的 tag。

本地检查同一打包路径，不会创建 tag 或发布 Release：

```powershell
npm --prefix web ci
python build_release.py --tag v4.4.0 --output-dir release/candidate --release-notes release/release-notes.md
```

上例生成：

```text
release/candidate/ArmorVariantManager_v4.4.0/
release/candidate/差分管理器_v4.4.0.zip
release/release-notes.md
```

tag 的版本会写入产物中的 Lua 入口和 REFF 清单，源码不改。省略 `--tag` 时沿用 Lua 入口版本，也可用 `--version` 指定本地候选版本；`--release-notes` 提取该版本日志到包外。

生化版从 `resident-evil` 的固定源码标签构建。安装 web 依赖并设置 `REFF_ROOT` 后运行 `python build_release.py --game re --tag re-v4.4.15 --release-notes release/notes.md`。对应更新日志标题为 `## 4.4.15-re`，插件版本为 `4.4.15-re`，压缩包为 `ArmorVariantManager-RE-v4.4.15.zip`。更新版本时同步维护 `tools/re_entry.lua` 的默认版本。生化版独立构建 REFF 入口，仅带 RE4、RE9、Onimusha 适配器及所需共享模块、RE4 预览 DLL、鬼武者加速 DLL、portrait.rtex.5 和溶解资源。

将审核过的提交标记为 `re-vX.Y.Z`，推送该标签后，在[生化版发行仓库](https://github.com/Dimcirui/ArmorVariantManager-RE)运行发布工作流。上游仅保存源码标签。怪猎版的 `v*` 发布流程保持不变。

通用包同时供 RE4、RE9、Onimusha 使用，入口按 REFramework 报告的游戏选择适配。REFF 清单声明 `MHWILDS`、`MHRISE`、`RE4`、`RE9` 和 `ONIMUSHA_WOTS`（`build_release.py` 的 `UNIVERSAL_GAMES`；旧的 `--game` 单游戏参数不含 RE4、RE9、Onimusha）；RE9 与 RE4 共用 RE4 页面，快照的 `supports` 标出 RE9 没有的功能，网页据此隐藏。预览 DLL 支持荒野和 RE4。包里 RE4 内置溶解样式的噪声图是 RE4 的贴图版本（`.tex.143221013`），RE9 读不到。`tools/re4/`、`tools/re9/` 的脚本不进包。包内只有 Lua、预览与加速 DLL、预览资产和 REFF 插件页面；不包含独立许可证、说明、更新日志、源码、测试、用户数据或 REFramework/REFF 本体。必要许可合并到页面的 `avm-notices` 元数据，源码许可文件继续保留。Lua、JavaScript、CSS 和 HTML 注释在打包副本中移除，字符串与游戏内帮助内容不变。

同名产物已存在时默认拒绝覆盖，确认目标后才能用 `--overwrite`。旧自动化显式使用的 `--game wilds`、`--game rise`、`--game all` 仍保留原输出含义，日常构建不需要这些参数。

交付前检查实际 ZIP 库存和内容，在同一解压树运行入口回归，而不只检查开发源码：

```powershell
lua tests/entrypoint.lua path/to/unpacked/reframework/autorun
```

游戏内帮助由 `Documentation.lua` 独立维护，不从 README 自动生成。

## 部署与回退

部署、推送和远端发布需要当前任务授权。先确认目标游戏和安装目录，退出游戏及其 REFF 宿主，再备份 AVM 程序与用户数据；替换已加载的 DLL 前必须退出游戏。

只同步发布清单中的 AVM 自有程序项，移出已退休的旧 UI、旧输入桥及 `.bak.lua`。不要清理整个 `autorun`、共享 D2D 或 REFF 核心；用户 JSON 不随程序覆盖。保留安装清单与可独立执行的恢复办法，恢复时同样先退出游戏。

实机检查针对改动记录游戏、版本、场景及结果，例如预设切换/回滚、换装与切场、REFF 开关和预览缩放。失败时先恢复可用程序，再根据日志修复，不在用户会话中自动按键或重置脚本。


RE4、RE9 和 Onimusha 的 v3 主循环在无条件状态或关闭自动切换时复用手动选择和调色来源。对象及材质开关按实例跟踪。修改配置须经过 commit 或调用 TransformManager.invalidate()。面板快照和动态条件仍实时解算。RE4 和鬼武者的 Lua 兜底路径按部位错开材质漂移检查。鬼武者取得本帧原生材质数时，按所有部位的开关总数分摊查询，稳定布局下每个开关每 30 帧轮到一次。游戏自行隐藏、AVM 没有记录原值的网格组不会因配置为开而触发反复重写。

### Onimusha 开发适配

REFramework 标识为 `onimusha_wots`。武藏由 `PlayerManager.getControllingPlayer` 定位，玩家、装备预览和过场共用 `reframework/data/ArmorVariantManagerOnimusha/Musashi.json`。首次缺少角色文件时按 `Musashi_ch001_00_00`、`Musashi_ch001_01_00`、当前身体编号、其他已知套装的顺序复制第一份可用旧配置，保留所有旧文件，不合并同名预设。无配置时只有玩家本体能采集初始造型。

不同服装用整套造型预设管理，沿用 RE4 的逐部位材质匹配阈值与全启用基线。人形和鬼形分槽记录，游戏仍控制整件部件的显示。装备菜单查找 `Player_UI`，过场播放时查找 `Pl000_00` 并从场景 Motion 组件补查武藏副本，加载期间暂停。实例按角色用途、模型、对象和过场分段独立记录运行状态。稳定单玩家每帧检查根节点、身体路径、部件有效性与就绪状态，最多五帧重建一次部件列表。预览事件主动失效缓存。过场每批最多检查 32 个 Motion，每 8 项检查 0.5 ms 软预算，完成后隔 30 帧补查，切段和退出丢弃未完成快照。

离线入口为 `tests/onimusha.lua`、`tests/onimusha_morph.lua` 和 `tests/re4_mdf2.lua`。原生溶解在 BeginRendering 前按材质写入临时进度，EndRendering 后只恢复仍等于本次写入值的参数。实机需验证换装、鬼化与还原、切场景、显隐回滚和面板操作，REFF 宿主的游戏标识为 `ONIMUSHA_WOTS`。

在游戏的 `reframework/data/ArmorVariantManagerOnimusha/Diagnostics.json` 中写入 `{"enabled":true}` 后重载脚本可开启诊断。每 15 帧抽样记录目标、身体首个材质和鬼化、战斗、首领战条件的变化，溶解期间抽样记录 BodyRate 写入前后的读数，每 600 帧报告一次主回调平均、P95、最大耗时、独立面板开关分组均值及最慢帧分项（毫秒）。targets 为目标收集，conditions 为条件维护，resolve 为状态解算，visibility 包含显隐与过渡准备，palette 为调色，panel 为独立面板。鬼化渲染回调另计，不重复加入主回调。计时优先用可用的 sks_native.now，回退到 os.clock 时短分项会受毫秒精度限制。RE4 和 RE9 也可在各自配置目录用相同的 Diagnostics.json 开启主回调统计。默认关闭，改为 false 后重载生效。
