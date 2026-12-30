# RE4 作者接口 · 贴图差分

启动 RE4 版 AVM 并启用「新版特性」后，作者可以用 v3 配色或 Lua 改现有材质的普通 2D 贴图。玩家仍用现有配色和状态组切换。此功能不添加编辑页面，也不需要 HotReload。

## 在配色里声明

把下列字段合并进角色 JSON 的现有配色。预设库文件使用同样的结构，位置在 `config.palettes`。照常用状态组选项的 `palettes` 引用方案，选项的 `body.materials` 要包含希望改动的材质名。

```json
{
  "palettes": {
    "黑色": {
      "body": {
        "AS_Jacket": { "BaseColor": { "x": 0.6792, "y": 0.6792, "z": 0.6792 } }
      },
      "textures": {
        "body": {
          "AS_Jacket": { "BaseDielectricMap": "Art/Dimcirui/ShinanoAstraea/UV1_Black.tex" },
          "AS_Jacket_T": { "BaseDielectricMap": "Art/Dimcirui/ShinanoAstraea/UV1_Black.tex" }
        }
      }
    }
  }
}
```

- 层级依次为部件（`body`、`head`、`hair`、`armor`）、MDF 材质名、贴图槽名。路径相对 `natives/STM/`，写到 `.tex`，实际文件按游戏版本提供。只替换已有槽且原图路径必须可恢复。不要用来覆盖受击记录、溶解噪声等其他系统正在驱动的槽。
- 沿用调色方案的优先级、选项材质范围和护甲镜像。同一槽后层优先，省略会沿用下层，显式 `false` 可指定使用原图。所有覆盖撤销后恢复首次替换前的路径。
- 贴图离散切换，血量权重达到 0.5 时生效。颜色按原渐变逻辑更新。冷加载会先请求同批资源，预留 0.35 秒再写入，不能保证慢盘或大图已经上传完毕。

## 换色溶解

「溶解」页的「切换配色时」选了预设后，使用 DissolveFX 模板的材质会让新颜色沿溶解边扫过。前沿只能扫过 `BaseDielectricMap` 一个贴图槽，其他槽在前沿走完时更换。叠加层也要换图时，建议把底图与叠加层合成一张。

光边颜色依次取：`palette_glow` 中的指定值、方案里最鲜艳的颜色、溶解预设的颜色。`palette_glow` 与 `palettes` 同级，数值为 0 ~ 1 的 RGB：

```json
{ "palette_glow": { "黑色": [0.55, 0.7, 1.0] } }
```

## 随模组提供溶解预设

溶解预设存在玩家自己的 `GlobalSettings.json` 里，角色配置中的 `dissolves`、`dissolve` 只引用名字。要让玩家看到相同的溶解，把用到的预设写进角色 JSON 的 `dissolve_presets`，与 `palettes` 同级：

```json
{
  "dissolve_presets": {
    "order": ["Astraea 扫描"],
    "items": { "Astraea 扫描": { "shape": "hex", "scan": {}, "edge": {}, "fx": { "on": true } } },
    "recolor": "Astraea 扫描"
  }
}
```

- `items` 中每一项的内容从自己的 `GlobalSettings.json` 的 `dissolve_presets.items` 原样复制。
- 读到配置时，玩家没有的预设会加入「溶解」页，之后由玩家自己修改。每个名字只加入一次，已有同名预设时用玩家的，所以名字建议带上模组名。更新预设内容时要换一个名字。
- `recolor` 是切换配色时使用的预设，需要启用新外观。只在玩家还没有选择时采用。默认预设和过渡时长仍由玩家决定。

## 从 Lua 调用

在 AVM 初始化后的回调中读取全局表。只在需要改变差分时调用。以下是互相独立的操作，按需要选用。

```lua
local api = _G.AVM_RE4_Textures
if not api then return end
local path = "Art/Dimcirui/ShinanoAstraea/UV1_Black.tex"

-- 改一个槽，保留此角色的其他 Lua 覆盖
local ok, err = api.set("Leon", "body", "AS_Jacket", "BaseDielectricMap", path)
if not ok then log.error(err) end

-- 一次替换此角色的全部 Lua 覆盖
api.replace("Leon", { body = {
    AS_Jacket = { BaseDielectricMap = path },
    AS_Jacket_T = { BaseDielectricMap = path }
} })

-- nil 撤销一个 Lua 覆盖，false 强制使用原图
api.set("Leon", "body", "AS_Jacket", "BaseDielectricMap", nil)

-- 撤销此角色的所有 Lua 覆盖，回到当前 JSON 的效果
api.clear("Leon")
```

角色键是实际使用的配置文件名去掉扩展名（有别名时使用最终文件名）。共用配置的实例一起响应，各自保留原图。Lua 在 JSON 镜像计算后按指定部件覆盖，不自动镜像。调用方共用每个角色的一张覆盖表，多个脚本共存时优先用 `set`，只撤销自己修改的槽。

返回 `true` 表示请求已接受。参数无效返回 `false, reason`。目标尚未出现时保留请求，找不到的材质或槽会跳过，资源创建与写入异常记入 REFramework 日志。换模型后重新匹配，脚本重置时清除请求。Lua 覆盖不写回 JSON。
