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
        UI/ImGui/、UI/Reff/            REF 自绘面板（Canvas.lua）、REFF 序列化与 RPC 适配
        Documentation.lua             游戏内中英文帮助与历史记录
    plugins/
      ArmorVariantManager_Portrait.dll  荒野预览与姿态插件
      source/
        ArmorVariantManagerPortrait/  C++ 实现与原生离线测试
        ArmorVariantManagerRiseDraw/   崛起 DX12 命令、网格布局与离线测试
        ArmorVariantManagerWildsDraw/  荒野直绘及两作共用的管线、绑定和工作程序
        Shared/                       PAK 读取、缓存文件、原生依赖、SDK 头和许可
    reff/plugins/monkeysama.avm/       REFF 清单与已构建页面
  natives/STM/ArmorVariantManager/Portrait/  相机、资源与 RT 资产
  reframework/autorun/ArmorVariantManager_Core/Games/Rise/bin/Draw/  崛起着色器工作程序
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

- 《荒野》在 REF 和 REFF 中用「启用通用溶解」切换效果。桥接和配置保留 `dissolve_mode` 的 `universal` 和 `original` 字符串。关闭时仅专用模板通过 `Dissolve_Rate` 播放过渡。通用溶解的三种纹样由 `DrawDissolve.lua`、`AVM_WildsDraw.dll` 和 `Draw/AVM_WildsDrawWorker.exe` 处理。在原绘制上临时替换兼容管线并附加绑定姿态和进度输入，绘制结束即还原。安装包包含原生工作程序和无损压缩的私有 DXC 运行库，首次使用时在版本独立的 DrawCache 中校验并还原。构建和验证见 [直绘构建说明](tools/wilds_material/README.md)。
- 《崛起》的 `SceneObject.call` 把材质显隐读写交给 `DissolveTransition`。三种纹样由 `Games/Rise/DrawDissolve.lua` 接入 DX12。普通溶解保留标量、贴花和旧向量三条路径，后者沿用 `Dissolve_Flag = (1, 0, 0, 0)`。切场和重新发现部件的首轮通过 `call_immediate` 只应用目标显隐。整个部件开关保持即时生效。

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

保持上述服务运行后，可用 `npm --prefix web run test:shape-groups-browser` 检查两作在 1280 和 390 像素宽度下的成员选择、取消编辑和三种分组，以及《荒野》全身预览、调色与成员选择之间的切换。设置 `AVM_TEST_OUTPUT` 为测试目录的绝对路径时会输出截图。

两作防具分组由 `Presets/ShapeGroups.lua` 按 SKS 原始通道名解算。`sks_members` 是分组的成员表，缺省时从工作态 `sks_work` 与全部预设的 `sks_values` 推断。`sks_values` 的 0 是有效权重，旧 `sks` 的 0 表示关闭组合。`preset_hotkeys` 将同组预设名映射到 1 至 12。两个入口共用编辑和持久化逻辑，运行时按本地猎人当前防具取值。配置变化时更新成员和复制候选缓存。

旧 `sks` 键组按主列表手动选择、普通组手动选择、主列表条件目标、普通组条件目标、全局组实际选择依次合并。每层按 `group_order` 排列，缺失的组按名称补在末尾。后者只覆盖明确指定的同名选项。单键 `sks_values` 优先于旧组合，依次取全局组、普通组、主列表中的首个有效值。两作的实际推送顺序由 `tests/shape_keys.lua` 覆盖。

`Runtime/ShapeKeyLink.lua` 连接公开接口，`Runtime/ShapeChannels.lua` 校验来源并续租。单键没有释放原因事件，未重扫且租约仍有效时失去控制才视为提前收回。归还后仅在同一 SKS 实例确认已恢复捏脸或表情来源且仍需重算时标记刷新。`Runtime/LegacyShapeKeys.lua` 只在已验证的旧版读取组合快照，限《崛起》1.12.0 和《荒野》1.15.0，不调用 SKS 编辑命令。

`Games/Wilds/ShapeTarget.lua` 核对本地猎人、编辑角色、预览及模型扫描状态。没有正式猎人时复用工作区可见角色，排除玩家名册和宽限期缓存。预览必须命中同一 SKS 实例的 Sculpt.K.targets 网格，并选中猎人。菜单扫描可以没有正式玩家条目，性能模式与全场搜索只在未命中时用于提示。荒野单键跟随当前编辑角色，不能靠旧组合接口的角色参数隔离。防具条件过渡使用当前猎人的规则时长，独立于 DX12 绘制队列。运行 `tests/wilds_shape_keys.lua` 与 `tests/entrypoint.lua` 可检查角色切换、租约、条件变身和双端交互。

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

### 崛起 DX12 绘制

`AVM_RiseDraw.dll` 仅在 MHRISE 的 D3D12 渲染器上初始化。检查两个直接命令列表的接口表，观察实际创建或从管线库加载的 PSO。练习、村庄和预览场景的布局不能靠游戏名推断。只处理已识别的三角形 `ExecuteIndirect` 提交，允许无计数缓冲的深度和阴影绘制。原管线、贴图与蒙皮保留，追加绑定姿态及过渡常量后立即恢复被改动的状态。

- `RiseMesh.cpp` 从松散文件或 PAK 读取 `.mesh.2109148288`，解析各级 LOD 的索引范围、顶点位置和槽名。根常量高 8 位对应网格材质编号，材质表顺序可能不同。仅在可执行文件版本为 16.0.2.0 时启用实测布局，无法确认版本时记录诊断并保留最终显隐。类型为 `via.render.Mesh` 且大小为 `0x410` 时，读取 `0x124` 的低 16 位作为实例号，与根常量的完整低 24 位相等才进入检查。相邻高 16 位在切场后可能不同。继续校验索引格式与长度、位置和法线流、计算蒙皮双缓冲及每槽绘制数，匹配后锁定索引地址。
- Lua 将组件当前资源代次映射到短期整数标识。资源替换会释放旧绘制并使显隐快路径失效。同场共用网格的组件须有独立实例号，未知布局、编号冲突、多义槽位或无法验证的管线直接落到最终显隐。新层在 PrepareRendering 或后续轮询先抑制绘制再开启提交，等同组各槽就绪后共享包围盒和起点。纹样使用线性基础进度，普通溶解按原参数处理。以最晚确认的实际就绪绘制为起点，长等待、离屏和未完整观察的管线不提前推进。仅前向绘制的槽若要省去额外观察帧，本帧重新提交的完整管线集合须与同代上次一致。重叠的不透明层先显后隐，方向反转沿用逻辑进度。
- 暂无屏幕绘制时，只有本次已核对布局或复用过同代已确认模型的槽能跟随同组时钟。完全停止提交后重新出现的绘制先核对各遍管线，再接续当前进度。始终无法确认的实例直接应用最终显隐。
- 动画结束立即解绑。短期模型缓存最多持有 8 项、32 MiB 绑定姿态和 6 分钟空闲时间。仅实际绘制并通过验证的资源可续期。只在组件、实例号、资源代次一致时尝试复用。后台核对松散文件的卷、文件编号、长度、写入和更改时间，缺少可靠文件标记时重读并核对内容哈希。旧实例的绘制地址和槽位不复用，GPU 资源由队列围栏延迟回收。
- 仅在已启用纹样且本地装备组件稳定后，后台启动一次独立工作程序，校验私有 DXC 运行库。工作程序空闲退出后，新组件的实际首次请求可与读模型并行启动工作程序。准备失败时实际请求会重试。程序只按目标槽的真实绘制派生管线，单批最多四条线程分别持有 DXC 对象，共享去重后的着色器结果。仅使用 `reframework/data/ArmorVariantManager/Rise/DrawCache/`，不修改游戏资源或迁移旧缓存。通用包共用 `Games/Wilds/bin/Draw/` 的压缩 DXC 和许可，崛起专用包将二者放在 `Games/Rise/bin/Draw/`。两种包都校验 DLL、工作程序及运行库的 SHA-256。构建、离线验证和可选本地模型检查见[直绘构建说明](tools/wilds_material/README.md)。
- 调试时可通过过渡对象的 stats() 核对最近一轮绑定、校验、映射、就绪、首次进度和实际替换的 Present 序号与单调时钟微秒值。assetReads、assetBytes、assetUs 统计实际读取的资源及返回字节和时间。打包资源在模型复用时仍需重读并核对哈希，不能仅用 modelLoads 判断是否发生读取。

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

通用包供两款游戏使用，清单声明 `MHWILDS` 和 `MHRISE`。包内包含 Lua、独立预览 DLL、预览资产、两款游戏的 DX12 插件、工作程序、共享编译器运行库和 REFF 插件页面。《崛起》专用包不含荒野原生插件或游戏资源。必要许可合并到页面的 `avm-notices` 元数据，源码许可文件继续保留。Lua、JavaScript、CSS 和 HTML 注释在打包副本中移除，字符串与游戏内帮助内容不变。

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
