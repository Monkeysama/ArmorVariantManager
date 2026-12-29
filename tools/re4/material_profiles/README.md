# 材质映射（调色盘）格式草案

一种母材质一份 JSON。调色盘按映射显示参数：分组、通用含义、拆开的分量和注释。
用户调的值另存在角色配置里，与映射无关，所以改动或删除映射不会丢失已调的值。

## 识别

- 运行时读材质的参数名列表，按 `match` 匹配：`all` 必须全有，`any` 至少有一个，`none` 一个都不能有。
- 多份都匹配时，取 `priority` 最高的那份。
- 通常按参数特征识别。若多种母材质的参数个数和贴图槽都相同，可用 `effects.path_required` 让 AVM 按需从 MDF 读取母材质文件名。
- 原版母材质的映射（`auto_*.json`）按离线材质库认出的母材质（`match.master`）匹配，不看参数名。
- 都不匹配时（例如在原版母材质上加了参数，签名就对不上了），按参数名回退：从参数重合最多的映射开始，逐个借用同名参数的含义，分组和类别沿用原映射；哪份映射都没写的参数放在「其他」里的「未识别的参数」，原样列出。连这也列不出东西时，才只列名字以 `Color` 结尾的 float4。
- **附加映射**（`"addon": true`）不参与上面的取舍，只要匹配就把自己的分组接在主映射后面。用于几种母材质共用的一组参数，例如 `re4_dissolve.json`，它同时用于 lilToon 和半透明的溶解版。
- 材质被某份映射认出来以后，界面上只显示映射里写了的项。没写的参数和分量都不显示，`ignore` 只是用来防止兜底映射把它们列出来。

## 顶层字段

| 字段 | 含义 |
|---|---|
| `format` | 格式版本，目前是 1 |
| `id` / `label` | 映射标识与显示名（`zh` / `en`） |
| `source` | 含义的出处（着色器源码、文档），只供维护者参考 |
| `priority` / `match` | 识别规则，见上 |
| `addon` | 附加映射，见上 |
| `enums` | 可复用的枚举，比如混合模式 |
| `sections` | 类别列表 `[{ id, label }]`，顺序就是显示顺序。界面把同一类别的组放在一起，比如主色、第二层、第三层都属于「颜色层」 |
| `groups` | 分组列表，顺序就是显示顺序 |
| `textures` | 贴图槽说明。完整标签和通道说明供 RE Mesh Editor 使用，带 `effects` 的映射另将槽名用于运行时识别 |
| `effects` | 自定义母材质的 MMTR 路径、参数个数、空贴图规则和可选的 `path_required` |
| `no_lend` | 禁止未知材质按参数名借用这份映射的定义 |
| `shader_thresholds` | 让着色器自行判断布尔阈值，避免把其他模板的同名连续权重设成离散值 |
| `ignore` | 不显示、也不允许调的参数（AVM 自己在用的溶解进度、未使用的槽位） |

## 分组

`id`、`label`、`section`（属于哪个类别）、`tier`、`note`（分组说明，显示在组名旁的「i」里）、`needs_texture`（该贴图是空贴图时整组隐藏）、`params`。

界面版面：先分「基本」「进阶」两块（按组的 `tier`），每块里按类别排组，每个组都可以单独折叠（默认收起）。基本组里 `tier` 为 `more` 的单项，放在组内末尾的「进阶」小标题下。

## 参数项

一个参数可以拆成多项；每一项只描述它自己用到的分量。

| 字段 | 含义 |
|---|---|
| `param` | 材质参数名 |
| `kind` | `color`（取色器）、`float`（滑条）、`enum`（下拉）、`bool`（开关，写 0 / 1）、`vec`（四个分量分别编辑） |
| `channels` | 仅 `color`：`rgb`，或 `rgba`（a 分量也是颜色透明度时才用） |
| `component` | `float` / `enum` / `bool` 用哪个分量：`x` `y` `z` `w` |
| `min` / `max` / `step` | 滑条范围（软范围），缺省 0~1。旁边的数值框可以填超出它的值 |
| `hard_min` / `hard_max` | 数值框的硬范围，可选。只在着色器本身会截断时才写（例如 `LIL_Light.y` 上限 0.95）；没写就不限制 |
| `enum` / `options` | 引用 `enums` 里的名字，或者直接写选项 |
| `labels` | 仅 `vec`：四个分量各自的名字 |
| `tier` | 单项覆盖分组的 `tier` |
| `label` / `note` | 通用含义和注释。注释不直接显示，名字旁放一个「i」图标，鼠标移上去或点一下才弹出 |

由别的脚本每帧写入、改了没意义的参数（例如 `LIL_LightDir`）放进 `ignore`，不在界面上出现。

材质里没有的参数项会自动跳过，所以一份映射可以同时覆盖普通版和溶解版。

### 共享参数字典

内置映射打包时（`gen_palette_profiles.py`），在两份以上映射里完全相同的项只写一次，放进 `PaletteProfiles.lua` 的 `params` 字典，映射里改成引用；和字典不同的项仍然写在自己的映射里，例外就是这样保留的。这里的 JSON 源文件始终是完整的。

外部映射也可以引用字典：参数项不写 `kind`，就从字典里取这个参数的含义。

| 写法 | 含义 |
|---|---|
| `"BaseColor"` 或 `{ "param": "BaseColor" }` | 字典里这个参数的全部项 |
| `{ "param": "LIL_EmissionColor", "component": "w" }` | 只取这个分量的项 |
| `{ "param": "Metallic", "tier": "basic" }` | 其他字段覆盖字典里的值 |

字典里没有的参数，引用会被跳过。

## 终末地 V2 和 V3

V2 覆盖七种母材质，V3 覆盖八种。V3 眼睛和眉毛共用眼睛模板。V3 衣料、描边和外纱的签名完全相同，只有读到对应的 MMTR 文件名才显示专用参数。路径缺失或有歧义时，`re4_endfield3_shared.json` 只提供三者通用的控制项。

V3 裁剪衣料有独立的 `EF3_AlphaClip`。遮罩红通道乘 `EF3_ClothTint.w`，结果小于裁剪阈值时丢弃像素。把阈值调到 0 可查看完整几何。

- 分组的 `slots` 引用 `textures` 里的槽名。单选材质时，组说明显示当前绑定的贴图文件名。多选时仅显示共用说明。
- `effects.rules` 按分量标记受空贴图影响的参数。例如眼睛 MatCap 绑定 `NullBlack` 时，RGB 为黑色，Alpha 仍为 1。此时可调叠色，只需置灰反射强度。
- V3 前向皮肤直接采样底图。只改肤色时，先将「调色轮廓光」的强度设为 0，再开启「肤色调整」并设置叠加色。调色盘不写光向脚本驱动的参数。

修改映射后，在项目根目录运行以下命令。给两条命令分别加上 `--check` 可检查生成结果是否同步。

```sh
python tools/re4/gen_palette_profiles.py
python tools/re4/gen_material_effects.py
```

## 维护

- 着色器源码头部的 `M[n]` 注释是权威来源。`re4_liltoon.json` 就是照 `lil_toon_re4_detail.hlsl` 第 26–83 行写的。
- 新版 RE4 lilToon v2 用 `re4_dissolve_v2.json` 区分贴图、UV 和世界坐标三种模式。方向模式复用 `Dissolve_Limb` 和 `Dissolve_Misc.xy`。衣物破损参数在 `liltoon_v2_cloth_damage.json` 中，只有材质具备对应参数时才显示。
- `re4_dissolve.json`、`re4_transparent.json` 照「RE4 溶解流光半透明材质」会话的说明写（依据 RE4 3.5 片段源码）。半透明模板里原版 `Glass_ReflectiveTransparent_Emissive` 的参数，只收了含义确认过的 BaseColor、Alpha、EmissiveIntensity 三项。
- `liltoon_v2_transparent_depth.json` 是附加映射，只写 `RE4_lilToon2_TransparentDepth` 独有的参数，照该模板与原版 `Character_Enemy_RoughTransparent` 的前向着色器写；共有的 lilToon 参数由 `liltoon_v2.json` 提供。
- 滑条范围只是常用区间，有一部分是按手感定的（例如边缘光菲涅尔 0.01~50、闪粉密度 1~1000、自发光强度 0~10）；需要更大的值直接在数值框里填。
- 只写确认过的含义；不确定的参数先不放进映射，界面上就不显示，不写猜测。
- 新的自定义材质：在调色盘里对它点"导出参数清单"，得到一份列出全部参数名和类型的草稿，再照着源码填含义。
