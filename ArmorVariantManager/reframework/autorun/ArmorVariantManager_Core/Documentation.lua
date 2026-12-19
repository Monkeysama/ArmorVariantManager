-- 游戏内说明文档。内容由项目维护者直接编辑，不再自动同步 README。
return {
    {
        title = "如何配置",
        entries = {
            {
                title = "1. 当前防具/武器部件",
                paragraphs = {
                    "可以查看当前装备的材质列表，左侧的勾选框可操控当前装备的材质对应网格的显示/隐藏。"
                }
            },
            {
                title = "2. 预设",
                paragraphs = {
                    "在材质列表中勾选好想要显示的效果，在创建新预设处输入名称，点击保存为新预设即可创建一个预设。",
                    "本地猎人的防具可在新增分组或编辑成员时，跨网格显隐和形态键两页勾选。确认前只改清单。确认移出会清除此组工作值和所有预设里的对应记录。纯形态键组直接进入自由调节。",
                    "例如给上衣组勾选外套和 Corset。显示外套、设为 0.8，保存为收腰。隐藏外套、设为 0，保存为宽松。0 仍会接管，归还才让出控制。切换预设前请先保存要保留的调节。可绑定 Ctrl+F1 至 Ctrl+F12。",
                    "ShapeKeySystem（SKS）负责驱动。同名键的各部位共用权重。普通组独占形态键，全局组优先。新外观只需分享差管防具 JSON，旧组合仍需原 SKS 配置。缺少 SKS 时仍能使用显隐。荒野中请让 SKS 选中本地猎人。"
                }
            },
            {
                title = "3. 默认分组",
                paragraphs = {
                    "所有的材质在最开始时都会进入默认分组，默认分组不可删除。",
                    "适用于整套装备只有少量材质变化，或者所有材质都是统一切换的场景：比如整套防具只有一个简单的显示/隐藏披风需求。"
                }
            },
            {
                title = "4. 分组",
                paragraphs = {
                    "点击新增分组，此时会进入材质选择状态，在防具列表里勾选想进行分组的材质，输入名称点击确认即可创建一个新的分组。",
                    "分组会将选中的材质从默认分组里抽离出来，这部分材质控制权交给对应的分组。",
                    "在默认分组中，能够看到材质被哪个分组占用。",
                    "适用于同一套装备有多个独立部位需要分别管理，且它们之间互不影响：比如腰部装饰有长裙/短裙/无三种，腿部有长靴/短靴两种，分别建组，互相独立切换。"
                }
            },
            {
                title = "5. 全局分组",
                paragraphs = {
                    "点击新增分组时，在下方勾选全局分组，即可进入新增全局分组模式，操作与分组一样。",
                    "全局分组不会将选中的材质从默认分组里抽离出来，其他分组仍然能选择和控制全局分组里的材质。",
                    "全局分组具有最高的隐藏优先级，即被全局分组隐藏的，在任何状态下始终保持隐藏。",
                    "被全局分组隐藏的材质在其他分组下仍可被勾选，但仅记录状态，不会进行显示/隐藏替换。",
                    "适用于跨越多个分组的统一控制：比如分组里的例子上加上红黄蓝三种配色，那使用普通分组则需要分 3×3+2×3 种预设，这时则可以将换色这个功能放进全局分组内。"
                }
            },
            {
                title = "6. 变身管理",
                paragraphs = {
                    "基础预设管理基础上的功能，可以根据游戏内的不同条件动态操控预设变化。",
                    "变身管理具有回退功能，以血量触发为例，当血量低于 80 时从 A 变为 B，那当血量高于 80 时自动回退到 A。",
                    "多状态并行时，优先级数字越小则表示优先级越高。",
                }
            },
            {
                title = "7. 预设文件",
                paragraphs = {
                    "保存的预设会在 reframework\\data\\ArmorVariantManager 文件夹内。",
                    "防具与武器均以当前界面显示的装备 ID 为准，两款游戏的 ID 格式不同。荒野防具以身体（Body）部位 ID 命名，例如 ch03_060_0002.json。",
                    "武器直接记录当前武器 ID，荒野示例为 it0300_0020。"
                }
            },
            {
                title = "8. 陷地修正（陷地修复）",
                game = "Wilds",
                paragraphs = {
                    "用于荒野高跟鞋穿脱等外观切换时的高度修正。REFF 界面位于设置 → 陷地修复，REF 原生界面位于预设管理内；默认关闭，高度范围为 -10～50 cm。",
                    "高度调整属于当前防具分组的预设草稿，调整后实时预览，新增或覆盖当前分组预设时保存勾选状态与高度。只有勾选的预设参与高度控制，未勾选保留当前高度；以最后应用的勾选预设为准。归零需使用勾选且为 0 cm 的预设；REF 原生界面的归零按钮会勾选并设为 0 cm。默认加载和变身规则跳过未勾选预设，变身条件结束仍回退手动基线。",
                    "适用于本机显示的玩家、菜单与存档等预览及过场玩家模型，按各自防具读取预设，人物与所属武器一起抬升。加载切场及骑乘鹭鹰龙时暂停。",
                    "仅修正本机显示的骨架高度，不改变物理坐标、碰撞或其他玩家客户端。兼容旧 JSON，未配置的旧预设默认关闭。"
                }
            }
        },
        en = {
            title = "How to Configure",
            entries = {
                {
                    title = "1. Current Armor/Weapon Parts",
                    paragraphs = {
                        "View the material list of the currently equipped item. Use the checkboxes on the left to show or hide the mesh corresponding to each material."
                    }
                },
                {
                    title = "2. Presets",
                    paragraphs = {
                        "Select the materials you want to show in the material list, enter a name in Create New Preset, and click Save to create a preset.",
                        "When creating or editing a local hunter armor group, select members on the visibility and shape key tabs. Only confirmation changes the group. Removing a member clears its working value and all saved values in this group. Shape-only groups open directly in the editor.",
                        "For example, group a coat and Corset. Show the coat and set Corset to 0.8, then save as Tight. Hide the coat and set Corset to 0, then save as Loose. Zero keeps control. Release to give it back. Save edits before changing presets. Optional shortcuts run from Ctrl+F1 to Ctrl+F12.",
                        "ShapeKeySystem (SKS) drives the keys. Parts with the same key share a weight. Normal groups own their keys and global groups take priority. Share the AVM armor JSON for new looks. Legacy group options still need the original SKS configuration. Visibility works without SKS. In Wilds, select your hunter in SKS."
                    }
                },
                {
                    title = "3. Default Group",
                    paragraphs = {
                        "All materials are initially placed in the default group, which cannot be deleted.",
                        "Use it when only a small number of materials need to change, or when all materials should switch together. For example, hiding or showing a cloak on an entire armor set."
                    }
                },
                {
                    title = "4. Groups",
                    paragraphs = {
                        "Click Add Group to enter material selection mode. Select the materials to manage separately, enter a name, and click Confirm to create a group.",
                        "A group removes the selected materials from the default group and gives control of them to the new group.",
                        "The default group shows which group currently owns each material.",
                        "Use groups when several independent parts of the same equipment need separate presets, such as long/short/no skirt and long/short boots."
                    }
                },
                {
                    title = "5. Global Groups",
                    paragraphs = {
                        "When creating a group, enable Global Group below the name field to create a global group. The remaining steps are the same as for a normal group.",
                        "A global group does not remove its materials from the default group. Other groups can still select and control those materials.",
                        "Global groups have the highest hide priority. A material hidden by a global group remains hidden in every state.",
                        "A material hidden by a global group can still be checked in other groups; those checks are recorded but do not make the material visible.",
                        "Use global groups for shared controls across multiple groups, such as a common color option that would otherwise require many combinations of presets."
                    }
                },
                {
                    title = "6. Transform Manager",
                    paragraphs = {
                        "This feature builds on preset management and can switch presets dynamically according to in-game conditions.",
                        "The Transform Manager supports fallback behavior. For example, if health below 80 switches from A to B, health above 80 automatically falls back to A.",
                        "In parallel mode, a smaller priority number means a higher priority."
                    }
                },
                {
                    title = "7. Preset Files",
                    paragraphs = {
                        "Presets are saved in the reframework\\data\\ArmorVariantManager folder.",
                        "Use the equipment ID shown in the current UI for armor and weapons; ID formats differ between the two games. Wilds armor files use the Body part ID, for example ch03_060_0002.json.",
                        "Weapon files use the current Weapon ID; a Wilds example is it0300_0020."
                    }
                },
                {
                    title = "8. Ground Clipping Fix",
                    game = "Wilds",
                    paragraphs = {
                        "Adjusts visual height in Wilds when switching appearances such as wearing or removing high heels. In REFF, open Settings > Ground Clipping Fix; in the native REF UI, open Preset Management. Disabled by default; range: -10 to 50 cm.",
                        "Height adjustments are part of the current armor group's preset draft. Changes preview immediately; create or overwrite a group preset to save. Only checked presets control height, and the last checked preset applied wins. Unchecked presets keep the current height. Use a checked 0 cm preset to reset; the Reset button in the native REF UI checks the option and sets 0 cm. Default loading and transformation rules skip unchecked presets; ending a condition still restores the manual baseline.",
                        "Applies to players rendered on this computer, menu and save previews, and player cutscene actors, using each model's armor presets. The character and attached weapons rise together. Paused during loading, scene transitions and Seikret riding.",
                        "Only changes the skeleton's local visual appearance, without changing physics, collision or other players' clients. Existing JSON files remain compatible; old presets without height settings default to disabled."
                    }
                }
            }
        }
    },
    {
        title = "如何使用",
        entries = {
            {
                title = "使用",
                paragraphs = {
                    "选择分组，再选择预设即可应用；点击设为默认，可指定下次加载该装备时使用的预设。",
                    "默认启用“自动将选中预设设为默认”，可在设置中关闭。材质显隐修改属于草稿，仍需点击保存为新预设或覆盖预设，才会保存到预设文件。"
                }
            },
            {
                title = "预设丢失",
                paragraphs = {
                    "使用盒子等工具更改套装会导致当前预设失效。当前套装无预设时会出现自动查找预设按钮，点击即可重新匹配预设。",
                }
            },
            {
                title = "预设被覆盖掉",
                paragraphs = {
                    "盒子等 MOD 管理工具在启用/禁用 MOD 时会把所有 MOD 重新安装一遍。如自行创建了预设，可以手动备份 reframework\\data\\ArmorVariantManager 文件夹。",
                    "差分管理器会创建备份文件，如果检测到备份文件冲突，会提示还原备份，点击即可还原你自己的预设。"
                }
            },
            {
                title = "掉帧/卡顿",
                paragraphs = {
                    "荒野可在设置 → 性能中增大扫描间隔和刷新间隔，或减小分帧扫描步频，以降低扫描开销；代价是换装后识别与加载预设会更慢。",
                    "崛起若只需管理自己，可在设置 → 联机（多人）关闭“为其他玩家应用差分”，减少其他玩家处理。逐项调整，并在相同场景比较卡顿与响应速度。"
                }
            }
        },
        en = {
            title = "How to Use",
            entries = {
                {
                    title = "Using Presets",
                    paragraphs = {
                        "Select a group, then select a preset to apply it. Click Set as Default to choose the preset used the next time this equipment loads.",
                        "The Automatically set selected preset as default option is enabled by default and can be disabled in Settings. Material visibility edits are drafts; click Save as New Preset or Overwrite Preset to save them to the preset file."
                    }
                },
                {
                    title = "Preset Missing",
                    paragraphs = {
                        "Changing an outfit with tools such as an equipment box can invalidate the current preset. When the current equipment has no preset, click Auto Find Preset to match a preset again."
                    }
                },
                {
                    title = "Preset Overwritten",
                    paragraphs = {
                        "MOD management tools may reinstall all MODs when enabling or disabling a MOD. If you created custom presets, manually back up the reframework\\data\\ArmorVariantManager folder.",
                        "Armor Variant Manager creates backup files. If a backup conflict is detected, click Restore Backup to restore your presets."
                    }
                },
                {
                    title = "Frame Drops/Stuttering",
                    paragraphs = {
                        "In Wilds, open Settings > Performance and increase Scan Interval and Refresh Interval, or reduce Scanner Batch Size to lower scanning overhead. Equipment changes will take longer to detect and load.",
                        "In Rise, if you only need to manage your own character, disable Apply variants to other players in Settings > Multiplayer to reduce other-player processing. Adjust one option at a time and compare stuttering and responsiveness in the same scene."
                    }
                }
            }
        }
    },
    {
        title = "更新日志",
        heading = "更新日志（《荒野》与《崛起》通用版）",
        entries = {
            {
                title = "V5.1.0",
                paragraphs = {
                    "《荒野》防具预设可绑定 ShapeKeySystem（SKS）键组选项。REF 和 REFF 均可在分组列表中设置绑定，切换预设时应用对应形态。",
                    "《荒野》防具和武器预设可保存材质参数。REFF 材质编辑模式提供实时调色、逐步撤销和覆盖来源定位。全身预览同步显示调色结果。",
                    "《荒野》可导出 RE Mesh Editor 材质预设 JSON（v4 或 v5），也可将所选材质的参数写入松散 MDF。支持备份还原，并可在保存后移除本次已写入的预设覆盖。",
                    "《荒野》为使用溶解模板的防具提供显隐过渡。界面切换可设统一时长，条件规则可分别设置进入和退出时长。",
                    "《崛起》防具新增琥珀裂晶、银紫流光和墨染洇花三种溶解风格，首次使用默认银紫流光。预设切换、材质显隐及条件变换均可播放。",
                    "《崛起》溶解备用彩边改为在后台按需生成并缓存，材质差量合并压缩，减小安装包体积。",
                    "《荒野》修复首次在普通场景打开全身预览时出现的模型模块加载失败。",
                    "《荒野》全身预览同步 JCNS 更新后的服装姿态，并随当前场景调整色调与曝光。减轻服装轮廓的背景白边。",
                    "REFF 只在「部件材质」显示分组和预设，当前装备没有预设时才显示「自动查找预设」。修复部分按钮悬停时文字难以辨认的问题。"
                }
            },
            {
                title = "V5.0.3",
                paragraphs = {
                    "REFF 材质面板改用「全选 / 反选」，一次更新当前筛选范围内的可编辑材质。",
                    "被全局组隐藏的材质仍可在所属普通组或默认组勾选并保存到预设，游戏中继续保持隐藏。",
                    "新增普通组时，已归属其他普通组的材质不可选。新增全局组可复用这些材质，支持单选、全选和反选。",
                    "《荒野》修复全局配色和普通组显隐相互覆盖的问题。切换上衣等普通组时保留其他材质的颜色，换色时保留普通组的显隐。",
                    "《崛起》修复全局分组的显隐预览、预设编辑和切换。"
                }
            },
            {
                title = "V5.0.2",
                paragraphs = {
                    "加快 REFF 面板的预设切换和材质显隐，避免后台刷新拖慢操作。",
                    "修复勾选时控件闪烁和页脚挤动内容的问题，较慢的操作仍会显示等待提示。",
                    "修复经典白、经典黑和玻璃态的大面板缩放上限。REFF 未提供游戏画面高度时，差分管理器会从 REFramework 获取高度。",
                    "修正字号缩放后的材质勾选框、文字和网格控制对齐，并将部件分类文字居中。"
                }
            },
            {
                title = "V5.0.1",
                paragraphs = {
                    "修复 REFF 大面板缩放过大的问题。REFF 提供游戏画面高度时，经典白、经典黑和玻璃态主题会据此限制面板缩放。"
                }
            },
            {
                title = "V5.0.0",
                paragraphs = {
                    "1. 《荒野》和《崛起》共用一个安装包，原有装备配置和预设可继续使用。",
                    "2. 两款游戏均可通过 REFF 打开差分管理器，也可继续使用 REFramework 原生菜单。",
                    "3. REFF 面板新增经典白、经典黑和玻璃态，首次打开默认使用经典白。各主题独立记住缩放设置，下次打开会沿用上次选择的主题。",
                    "4. 《崛起》新增本地猎人的防具陷地修复，可随预设切换高度；《荒野》的 REFF 面板支持全身预览，可调整镜头和光照。"
                }
            },
            {
                groupTitle = "更新日志（原《荒野》版本历史）",
                title = "V4.3.4",
                paragraphs = {
                    "1. 调整陷地修复的多分组控制逻辑：只有勾选的预设参与高度控制，未勾选的预设不再覆盖当前高度。",
                    "2. 支持在勾选的 +10 cm 与 0 cm 预设之间切换；归零按钮会勾选并设为 0 cm。",
                    "3. 默认加载与变身规则同步采用上述逻辑，保留规则优先级与条件结束后的回退行为，兼容旧 JSON。"
                }
            },
            {
                title = "V4.3.3",
                paragraphs = {
                    "1. 新增陷地修正功能，满足一些高跟鞋穿脱时的高度修正需求。",
                    "2. 修正高度随分组预设保存与切换，可配合差分和变身规则切换鞋履外观。"
                }
            },
            {
                title = "V4.3.2",
                paragraphs = {
                    "1. 修复场景中个别对象失效时，新界面像重载一样反复消失、旧界面入口同时消失的问题。",
                    "2. 扫描异常只重试受影响的扫描快照，保留当前界面和操作状态；场景切换、加载及游戏菜单期间继续安全暂停。",
                    "3. 旧界面暂停时保留入口并显示提示，准备就绪后自动恢复。"
                }
            },
            {
                title = "V4.3.1",
                paragraphs = {
                    "1. 修复联机玩家枚举接口调用错误，恢复联机玩家的差分预设识别与应用。",
                    "2. 修复变更造型界面中猎人预览模型无法应用差分预设的问题，支持两种猎人体型。",
                    "3. 变更造型时面板优先操作可见的预览角色，预览角色不参与战斗变身条件判断。"
                }
            },
            {
                title = "V4.3.0",
                paragraphs = {
                    "1. 性能优化：增加场景切换保护，重做扫描缓存失效处理等。",
                    "2. 修复一些BUG。",
                    "3. 修复UI弹窗在高帧率时点击会无效的问题。"
                }
            },
            {
                title = "V4.2.2",
                paragraphs = {
                    "兼容一些同样基于refd2d的MOD。"
                }
            },
            {
                title = "V4.2.1",
                paragraphs = {
                    "1. 修复还原备份功能失效的问题：mod 管理器重装后主配置被删除或替换时，不再漏掉还原提示。",
                    "2. 修复玩家处理提示前，自动保存会把备份覆盖成被还原的内容、导致自己的预设无法找回的问题。",
                    "3. 还原失败时不再误报成功，提示与备份保护会保留。"
                }
            },
            {
                title = "V4.2.0",
                paragraphs = {
                    "1. 兼容与 reframework-d2d 同时安装：修复按 Home 键无法打开面板的问题，面板整体缩放恢复正常。",
                    "2. 修复切换场景时大量刷屏的 get_GameObject 报错：场景切换后自动失效过期缓存，并增加已销毁对象的存活保护。",
                    "3. 修复切换套装时，当前套装还没有预设文件所导致的 JSON 加载报错。"
                }
            },
            {
                title = "V4.1.2",
                paragraphs = {
                    "修复在新UI下分组与预设列表超过高度时不能滚动的问题。"
                }
            },
            {
                title = "V4.1.1",
                paragraphs = {
                    "修复新的全局分组无法生效的问题。"
                }
            },
            {
                title = "V4.1.0",
                paragraphs = {
                    "修复新UI的一些问题。为说明文档新增了英文翻译。"
                }
            },
            {
                title = "V4.0.0",
                paragraphs = {
                    "1. 新增独立 UI 面板，默认使用 Home 键打开。",
                    "2. 新增支持自定义名字的装备。",
                    "3. 新增自动保存预设功能，默认启用。",
                    "4. 修复亿点 bug。"
                }
            },
            {
                title = "V3.3.0",
                paragraphs = {
                    "新增备份与恢复功能，修复全局分组在变身管理中使用的 BUG。"
                }
            },
            {
                title = "V3.2.0",
                paragraphs = {
                    "1. 新增全局分组功能，创建分组时可以将当前分组勾选为全局分组。",
                    "2. 优化 UI 界面的操作性：材质列表支持全选/反选，按输入筛选，可以覆盖保存当前预设，分组和预设支持排序。",
                    "3. 修复一些 bug。"
                }
            },
            {
                title = "V3.1.0",
                paragraphs = {
                    "更新支持武器差分，修复一些 bug。"
                }
            },
            {
                title = "V3.0.0",
                paragraphs = {
                    "引入全新的变身管理系统，支持基于条件（生命值、受击、武器拔刀/收刀，太刀气刃等级，大剑蓄力状态等武器）的动态外观切换。"
                }
            },
            {
                title = "V2.1.1",
                paragraphs = {
                    "修复了多人模式下的一些 bug。"
                }
            },
            {
                title = "V2.0.0",
                paragraphs = {
                    "1. 新增分组功能，可以将选中的选项抽离出一个分组，可以为新的分组单独配置预设。",
                    "2. 去掉了加载按钮，现在选中即加载。",
                    "3. 开放性能配置选项，可按照说明结合实际 CPU 性能调整，该选项直接关联着切换装备后加载预设的速度。"
                }
            },
            {
                title = "V1.2.1",
                paragraphs = {
                    "修复潜在的 bug，优化性能。"
                }
            },
            {
                title = "V1.2.0",
                paragraphs = {
                    "增加自动查找预设按钮，可以从 json 列表里查找匹配的预设，用于盒子等工具修改套装后恢复预设功能。"
                }
            },
            {
                title = "V1.1.0",
                paragraphs = {
                    "修复主菜单/存档界面不生效的问题。"
                }
            },
            {
                title = "V1.0.0",
                paragraphs = {
                    "发布。"
                }
            }
        },
        en = {
            title = "Changelog",
            heading = "Changelog (Wilds and Rise)",
            entries = {
                {
                    title = "V5.1.0",
                    paragraphs = {
                        "In Wilds, armor presets can bind ShapeKeySystem (SKS) group options. Set bindings from the group list in REF or REFF. Switching presets applies the corresponding shape.",
                        "In Wilds, armor and weapon presets can store material parameters. REFF material editing applies color changes live, supports step-by-step undo and links to the preset supplying each override. Full-body preview reflects the current colors.",
                        "In Wilds, export RE Mesh Editor material preset JSON (v4 or v5) or save selected material parameters to a loose MDF. Restore from backup or clear the preset overrides written by a successful save.",
                        "In Wilds, armor that uses a dissolve template can transition between visible and hidden states. Set one duration for manual switching and separate entry and exit durations for each condition rule.",
                        "In Rise, armor can use the new Amber Crystal, Silver Moon and Ink Bloom dissolve styles. Silver Moon is the initial default. The effect plays when switching presets, toggling materials or applying condition rules.",
                        "Rise now generates and caches fallback dissolve color textures in the background. Material deltas share one compressed bundle to reduce the download size.",
                        "Fixed a model module loading error when opening the full-body preview for the first time in a regular Wilds scene.",
                        "The Wilds full-body preview now syncs clothing poses after JCNS updates, follows the scene's color grading and exposure, and reduces bright background fringes around clothing.",
                        "REFF shows groups and presets only in the part and material workspace. Auto Find Presets appears only when the current equipment has no presets. Fixed button text that was hard to read on hover."
                    }
                },
                {
                    title = "V5.0.3",
                    paragraphs = {
                        "The REFF material panel now uses Select All and Invert Selection to update editable materials in the current filtered list together.",
                        "You can check and save materials covered by a global hide in their normal group or in Main Presets. They remain hidden in the game while the global hide is active.",
                        "Materials assigned to a normal group are unavailable when creating another normal group. New global groups can reuse them through individual selection, Select All or Invert Selection.",
                        "In Wilds, switching a normal group such as a top preserves the colors of other materials. Switching a global color preset preserves the visibility set by normal groups.",
                        "In Rise, fixed visibility previews, preset editing and preset switching for global groups."
                    }
                },
                {
                    title = "V5.0.2",
                    paragraphs = {
                        "Improved REFF panel responsiveness by sending preset and material visibility actions during background refreshes.",
                        "Fixed control flicker and footer layout shifts during checkbox changes. Longer operations still show a status message.",
                        "Fixed the large-panel scaling cap in Classic White, Classic Black and Glass. The panel can obtain the game window height from REFramework when REFF does not provide it.",
                        "Aligned material checkboxes, labels and mesh controls at larger text sizes, and centered the equipment filter labels."
                    }
                },
                {
                    title = "V5.0.1",
                    paragraphs = {
                        "Fixed excessive scaling in large REFF panels. Classic White, Classic Black and Glass now cap scaling when REFF reports the game window height."
                    }
                },
                {
                    title = "V5.0.0",
                    paragraphs = {
                        "1. Wilds and Rise now share one installation package. Existing equipment configurations and presets carry over.",
                        "2. In both games, open Armor Variant Manager through REFF or continue using the native REFramework menu.",
                        "3. The REFF panel adds Classic White, Classic Black and Glass. Classic White is the default on first use. Each theme remembers its own panel scaling setting, and the panel reopens with the last theme selected.",
                        "4. In Rise, armor presets can now adjust the local hunter’s height to correct ground clipping. In Wilds, the REFF panel offers a full-body preview with camera and lighting controls."
                    }
                },
                {
                    groupTitle = "Changelog (Original Wilds Version History)",
                    title = "V4.3.4",
                    paragraphs = {
                        "1. Only checked Ground Clipping Fix presets now control height across groups; unchecked presets no longer override the current height.",
                        "2. Switch between checked +10 cm and 0 cm presets to raise or reset height. Reset now checks the option and sets 0 cm.",
                        "3. Default loading and transformation rules use the same behavior, preserving rule priority and rollback when conditions end, with existing JSON compatibility."
                    }
                },
                {
                    title = "V4.3.3",
                    paragraphs = {
                        "1. Added Ground Clipping Fix to adjust character height when wearing or removing high heels.",
                        "2. Height settings are saved and restored with group presets, supporting footwear changes through variants and transformation rules."
                    }
                },
                {
                    title = "V4.3.2",
                    paragraphs = {
                        "1. Fixed individual scene objects becoming invalid and making the new panel repeatedly disappear as if reloading, while also hiding the legacy UI entry.",
                        "2. Scanner errors now retry only the affected snapshot while preserving the current UI and interaction state. Scene transitions, loading and game menus still pause safely.",
                        "3. The legacy UI entry remains visible with a pause message and resumes automatically when ready."
                    }
                },
                {
                    title = "V4.3.1",
                    paragraphs = {
                        "1. Fixed an incorrect multiplayer player-enumeration API call, restoring variant preset detection and application for multiplayer hunters.",
                        "2. Fixed variant presets not applying to the hunter preview in Change Appearance, for both hunter body types.",
                        "3. The panel now targets the visible appearance preview first. Preview characters do not evaluate combat transformation conditions."
                    }
                },
                {
                    title = "V4.3.0",
                    paragraphs = {
                        "1. Performance improvements: added scene transition protection, reworked scan cache invalidation, and more.",
                        "2. Fixed several bugs.",
                        "3. Fixed clicks in the UI panel sometimes not registering at high frame rates."
                    }
                },
                {
                    title = "V4.2.2",
                    paragraphs = {
                        "Added compatibility with other mods that also use refd2d."
                    }
                },
                {
                    title = "V4.2.1",
                    paragraphs = {
                        "1. Fixed the restore-backup prompt not appearing when a mod manager removes or replaces the main config after reinstalling.",
                        "2. Fixed automatic saving overwriting the backup before the prompt was handled, which made the player's own presets unrecoverable.",
                        "3. Restoring no longer reports success when writing the config back fails; the prompt and the backup protection are kept."
                    }
                },
                {
                    title = "V4.2.0",
                    paragraphs = {
                        "1. Compatibility with reframework-d2d: fixed the Home key not opening the panel, and window scaling by dragging the panel edges/corners works again.",
                        "2. Fixed the flood of get_GameObject errors when switching scenes by invalidating stale caches and guarding destroyed objects.",
                        "3. Fixed JSON loading errors when the current armor set has no preset file yet."
                    }
                },
                {
                    title = "V4.1.2",
                    paragraphs = {
                        "Fixed a bug where the group and preset lists would not scroll when the UI height was insufficient."
                    }
                },
                {
                    title = "V4.1.1",
                    paragraphs = {
                        "Fixed a bug where new global groups wouldn't work."
                    }
                },
                {
                    title = "V4.1.0",
                    paragraphs = {
                        "Fixed several new UI issues and added English documentation."
                    }
                },
                {
                    title = "V4.0.0",
                    paragraphs = {
                        "1. Added an independent UI panel, opened with the Home key by default.",
                        "2. Added support for equipment with custom names.",
                        "3. Added automatic preset saving, enabled by default.",
                        "4. Fixed many bugs."
                    }
                },
                {
                    title = "V3.3.0",
                    paragraphs = {
                        "Added backup and restore support, and fixed a bug affecting global groups in the Transform Manager."
                    }
                },
                {
                    title = "V3.2.0",
                    paragraphs = {
                        "1. Added global groups, which can be enabled while creating a group.",
                        "2. Improved the UI: material lists support select all, invert selection, filtering, preset overwrite, and group/preset sorting.",
                        "3. Fixed several bugs."
                    }
                },
                {
                    title = "V3.1.0",
                    paragraphs = {
                        "Added weapon variant support and fixed several bugs."
                    }
                },
                {
                    title = "V3.0.0",
                    paragraphs = {
                        "Introduced the Transform Manager, which supports dynamic appearance changes based on conditions such as health, damage, weapon draw state, longsword spirit level, and greatsword charge state."
                    }
                },
                {
                    title = "V2.1.1",
                    paragraphs = {
                        "Fixed several bugs in multiplayer mode."
                    }
                },
                {
                    title = "V2.0.0",
                    paragraphs = {
                        "1. Added groups, allowing selected materials to be managed separately with their own presets.",
                        "2. Removed the Load button; selecting a preset now loads it immediately.",
                        "3. Added performance settings. Adjust them according to the instructions and your CPU; they directly affect how quickly presets load after equipment changes."
                    }
                },
                {
                    title = "V1.2.1",
                    paragraphs = {
                        "Fixed potential bugs and improved performance."
                    }
                },
                {
                    title = "V1.2.0",
                    paragraphs = {
                        "Added Auto Find Preset, which searches JSON files for a matching preset after tools such as equipment boxes modify an outfit."
                    }
                },
                {
                    title = "V1.1.0",
                    paragraphs = {
                        "Fixed an issue where the mod did not work in the main menu or save screen."
                    }
                },
                {
                    title = "V1.0.0",
                    paragraphs = {
                        "Initial release."
                    }
                }
            }
        }
    }
}
