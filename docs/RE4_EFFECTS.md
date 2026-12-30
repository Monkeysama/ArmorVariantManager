# RE4 作者接口 · 特效与防弹衣

RE4 版 AVM 为模组脚本提供两组接口：播放模组自带的 `.efx`，以及防弹衣耐久与命中的通知。护盾、破碎、音效等效果由模组自己的脚本实现。

在 AVM 初始化后的回调（例如 `re.on_frame`）中读取全局表。取不到时说明 AVM 版本过旧或没有安装。

## 播放特效：`AVM_RE4_Effects`

```lua
local api = _G.AVM_RE4_Effects
if not api then return end

-- 挂在主控角色的骨骼上，2 秒后清理
local id, err = api.play("_Chainsaw/VFX/Author/Mod/aura.efx", { joint = "Spine_2", life = 2 })
if not id then log.error(err) end

-- 放在世界坐标，不跟随角色
api.play("_Chainsaw/VFX/Author/Mod/spark.efx", { parent = false, position = { x = 0, y = 1, z = 0 } })

api.stop(id)
```

| `play` 的选项 | 含义 |
|---|---|
| `parent` | 挂到哪个 `via.GameObject` 下。省略时为主控角色的身体，`false` 为不挂 |
| `joint` | 跟随父对象的这根骨骼 |
| `offset` / `position` | 相对父对象或骨骼的偏移 / 世界坐标，写作 `{ x, y, z }` 三个字段 |
| `direction` | 世界方向 `{ x, y, z }`，特效的 +Z 朝向它 |
| `life` / `speed` | 几秒后清理，0.1 ~ 30，默认 3 / 播放速度，默认 1 |

- 路径相对 `natives/STM/`，写到 `.efx`，不带版本后缀，只用英文、数字、空格和 `_ - . /`。
- `play` 返回编号，失败时返回 `nil` 和原因。特效在下一次动作更新后开始播放，同时最多 24 个。
- `preload(path)` 提前加载并返回文件是否存在，`is_playing(id)` 查询是否仍在播放。

从网格表面发射：efx 中使用 `MeshEmitter`，网格路径留空，便会从 `parent` 的网格表面发射，并跟随当前姿势。`partsNo` 为网格组的序号，`clusterNo` 为组内子网格的序号，都从 0 开始。`MeshEmitter` 只用于 GPU 粒子（`TypeGpuBillboard`、`TypeGpuMesh`）。重新导出网格后，子网格的序号可能改变，需要核对。

## 防弹衣：`AVM_RE4_Armor`

```lua
local armor = _G.AVM_RE4_Armor
armor.subscribe("MyMod", function(e)
    if e.type == "hit" then ... elseif e.type == "break" then ... end
end)
```

- `durability()`：当前耐久 0 ~ 100，没有防弹衣或已损坏时为 0，没有角色时为 `nil`。
- `subscribe(名称, 函数)` / `unsubscribe(名称)`：同名的会被替换。没有人订阅时 AVM 不安装钩子。

| 通知的字段 | 含义 |
|---|---|
| `type` | `hit`：耐久减少。`break`：因承受伤害而损坏。`restore`：修好或换新 |
| `armor` / `before` | 现在与之前的耐久 |
| `position` | 命中点的世界坐标，取不到时为 `nil` |
| `direction` | 从胸口朝向攻击者的水平方向，取不到时为 `nil` |

擦过、格挡等没有减少耐久的攻击不会通知。卖掉防弹衣或放回仓库也不会。持续伤害会逐帧通知，需要时自行限制频率。

## 由模组控制的材质

材质名以 `_Shield` 结尾时，AVM 不列出、不写入预设，也不改动它的开关，由模组的脚本控制。
