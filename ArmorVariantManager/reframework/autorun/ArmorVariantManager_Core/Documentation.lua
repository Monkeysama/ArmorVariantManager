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
                    "在 REF「预设管理」中选择分组，点击「调整部件」打开浮窗，调整后在底栏输入名称并保存。关闭浮窗会保留调整，不创建预设。也可在主面板填好名称，点击「新增预设」快速保存。防具预设可同时保存材质显隐和形态键数值。切换预设前，请先保存想保留的调节。",
                    "例如在「上衣」组中选入外套和 Corset 形态键。显示外套，把 Corset 调到 0.8，保存为「收腰」。隐藏外套，把 Corset 调到 0，保存为「宽松」。",
                    "防具预设默认不绑定快捷键。可为每个预设选择 Ctrl+F1 至 Ctrl+F12 中的一组按键，同一套防具内不能重复。游戏在后台、切场、查看武器或选择分组成员时，快捷键暂停响应。"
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
                    "点击「新增分组」并输入名称。防具可在「网格显隐」和「形态键」两页分别勾选成员，切换页面会保留选择。确认前可以检查或移除已选项，取消不会改变外观。",
                    "用「编辑成员」调整已有分组。确认移出成员后，此组的当前调节和所有预设都会移除该成员的记录。只选形态键的分组会直接打开「自由调节」。",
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
                    "在 REF「变身管理」中选择条件和状态或节点。点击「添加条件」或已有的目标行，在浮窗中选择分组和预设。单选模式下点选条件即切换生效条件，并行模式下点选仅切换编辑内容。",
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
                        "In REF, choose a group in Presets and click Edit Parts. Adjust the appearance, enter a name at the bottom and click Save. Closing the window keeps edits without creating a preset. To save directly, enter a name in Presets and click New Preset. Armor presets can store both material visibility and shape key weights. Save any adjustments you want to keep before switching presets.",
                        "For example, add a coat and the Corset key to a group. Show the coat and set Corset to 0.8, then save as Tight. Hide the coat and set Corset to 0, then save as Loose.",
                        "Armor presets start with no shortcut. Choose Ctrl+F1 through Ctrl+F12, using each shortcut only once per armor configuration. Shortcuts pause while the game is in the background, scenes change, the weapon tab is active or you select group members."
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
                        "Click Add Group and enter a name. For armor, select members on the Mesh visibility and Shape keys tabs. Your choices carry over between tabs. Review or remove items before confirming, or cancel to leave the appearance unchanged.",
                        "Use Edit members to change a group. Confirming removal clears that member from the current adjustments and every preset in the group. Shape-only groups open directly in Adjust.",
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
                        "In REF, open Rules and choose a condition and a state or node. Add or edit a target to pick a group and preset. Selecting a condition in single mode activates it. In parallel mode, selection only changes what you edit.",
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
                    "默认启用「自动将选中预设设为默认」，可在 REF 的「预设选项」或 REFF 设置中关闭。材质显隐修改属于草稿，需要新增预设或点击「覆盖预设」才能保存。"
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
            },
            {
                title = "形态键与旧 SKS 键组",
                paragraphs = {
                    "形态键由 ShapeKeySystem（SKS）驱动。没有安装 SKS 时仍可使用材质显隐。分享新外观只需发送防具 JSON，接收方需安装对应模型和 SKS。",
                    "在「自由调节」里按名称或部位查找形态键。同名键共用一个数值，展开可查看涉及的部位。在「更多」里可以复制相容的数值或调整过渡。",
                    "普通组独占形态键，全局组可以重复选择。单键按全局组、普通组、默认分组的顺序生效，同级取列表中第一个有数值的分组。",
                    "单键设为 0 仍会接管。点击「归还」后，下层分组、旧组合或 SKS 可继续控制该键。若 SKS 已收回控制，可点击「重新接管」。",
                    "旧 SKS 键组仍需原配置和同名选项。切换差管预设即可应用组合，旧组合中的 0 表示关闭该组合。单键和旧组合同时控制同一形态键时，单键优先。"
                }
            },
            {
                title = "《荒野》防具溶解与材质参数",
                game = "Wilds",
                paragraphs = {
                    "请在 SKS 选中本地猎人并显示装备。选档、变更造型等界面需等 SKS 扫到当前预览的装备。若一直等待匹配，可尝试关闭 SKS 性能模式并开启「始终搜索整个场景」。本体与已扫描副本共用同名形态键。",
                    "在「防具溶解过渡」中勾选「启用通用溶解」，再选择风格和时长。此项默认关闭。关闭时，只有使用溶解模板的材质会播放过渡。",
                    "在 REFF 中打开「材质编辑模式」，点击参数旁的「i」查看含义、常用范围和分量用途。可按说明搜索，或将自定义映射 JSON 放入 reframework/data/ArmorVariantManager/material_profiles/。"
                }
            },
            {
                title = "《崛起》防具溶解",
                game = "Rise",
                paragraphs = {
                    "在「设置」中打开「启用溶解过渡」，选择溶解风格和时长。琥珀裂晶、银紫流光和墨染洇花通过 DX12 绘制，无需安装热加载。",
                    "首次播放时可能需要等待。换装或切场后的首次应用会直接显示预设结果。"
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
                        "Automatically set selected preset as default starts enabled. Turn it off in Preset Options in REF or Settings in REFF. Material visibility edits are drafts until you save a new preset or click Overwrite Preset."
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
                },
                {
                    title = "Shape keys and legacy SKS groups",
                    paragraphs = {
                        "ShapeKeySystem (SKS) drives shape keys. Material visibility works without SKS. To share a new look, send the armor JSON. The recipient needs the matching model and SKS.",
                        "Use Adjust to find keys by name or part. Parts with the same key share one weight. Expand the key to see the parts it affects. Open More to copy compatible values or change transitions.",
                        "A key can belong to one normal group and multiple global groups. Global groups take priority over normal groups, followed by the default group. Within each level, the first group in the list with a value wins.",
                        "A weight of 0 keeps control. Click Release to let a lower-priority group, a legacy option or SKS control the key. If SKS took control back, click Retake to resume.",
                        "Legacy SKS groups still require the original profile and matching option names. Switch AVM presets to apply a combination. A legacy option of 0 turns the combination off. Individual weights override legacy options for the same key."
                    }
                },
                {
                    title = "Wilds armor dissolve and material parameters",
                    game = "Wilds",
                    paragraphs = {
                        "Select your local hunter in SKS and show your equipment. On screens such as save selection and Change Appearance, wait for SKS to scan the preview. If matching stalls, try turning off Performance Mode and enabling full scene search. The hunter and scanned copies share matching keys.",
                        "Under Armor Dissolve, select Enable Universal Dissolve and choose a style and duration. This option starts off. When it is off, only materials with a dissolve template play a transition.",
                        "In REFF, turn on Material editing mode and click the info icon next to a parameter to see typical ranges and component meanings. Search by description or put custom JSON mappings in reframework/data/ArmorVariantManager/material_profiles/."
                    }
                },
                {
                    title = "Rise armor dissolve",
                    game = "Rise",
                    paragraphs = {
                        "In Settings, select Enable Dissolve Transition and choose a style and duration. Amber Crystal, Silver Moon and Ink Bloom use DX12 and need no hot reload plugin.",
                        "The first transition may take a moment to prepare. After equipment or scene changes, the initial preset takes effect immediately."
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
                title = "V5.1.4",
                paragraphs = {
                    "《崛起》减少与怪物碰撞时可能出现的卡顿。ShapeKeySystem（SKS）重新扫描后，AVM 按名称核对预设绑定的形态键，避免在战斗中反复构建完整的编辑列表。",
                    "《荒野》修复同一猎人模型可能被重复识别、反复应用外观的问题，减少标题画面、选择保存数据及游戏中的卡顿。同名的不同角色仍可分别应用外观。",
                }
            },
            {
                title = "V5.1.3",
                paragraphs = {
                    "修复《荒野》在选择保存数据、变更造型等界面中，ShapeKeySystem（SKS）已能控制猎人预览，但 AVM 仍显示形态键「待匹配」的问题。",
                    "切换存档预览或更换装备后，AVM 会等待 SKS 扫到当前模型的装备网格，再应用对应的形态键预设。猎人本体与已扫描的副本共用同名形态键。",
                    "若预览一直未匹配，请在 SKS 选择本地猎人并确认游戏中已显示装备，再尝试关闭「性能模式」并开启「始终搜索整个场景」。",
                }
            },
            {
                title = "V5.1.2",
                paragraphs = {
                    "重设计 REF 原生面板，分为预设管理、部件外观、变身管理和设置。分组与预设列表可分别用滚轮翻页，右上角可快速切换中英文。",
                    "新增预设时可在浮窗调整部件、形态键和防具高度。分组涉及的部位会自动展开，保存时检查同名预设。新增分组、编辑成员和排序也可在浮窗完成。",
                    "变身管理一次只展开当前条件和节点。并行模式下浏览其他条件不会改变启用状态或优先级，目标分组和预设可在同一浮窗选择。",
                    "REF 材质列表改为单列勾选，显示分组归属和实际列出的材质数量。《荒野》材质调色统一在 REFF 编辑，覆盖预设时保留已有调色。",
                    "《荒野》根据场景、玩家名册和预览状态调整扫描频率，分帧处理场景搜索，降低日常游玩时的开销。保留补充扫描，用于发现名册外角色和同名预览模型。",
                    "《崛起》形态键列表与已选成员可显示 SKS 提供的网格原名和中文译名，支持按两种名称搜索，原有预设绑定保持不变。",
                }
            },
            {
                title = "V5.1.1",
                paragraphs = {
                    "《崛起》防具预设新增 ShapeKeySystem（SKS）形态键联动，兼容 SKS 1.12.0。",
                    "《荒野》和《崛起》的防具分组可同时管理网格显隐和形态键，也可只选其中一种。REF 和 REFF 均支持编辑成员、自由调节、复制形态键数值和设置过渡时间与曲线。",
                    "新预设的形态键数值随防具 JSON 保存。旧 SKS 键组沿用原有的预设覆盖顺序，仍需原 SKS 配置和同名选项。同时设置时，单键数值优先。",
                    "防具预设可绑定 Ctrl+F1 至 Ctrl+F12 快捷键，默认不绑定。切换场景或编辑分组成员时暂停响应。",
                    "《荒野》新增「启用通用溶解」选项，默认关闭。兼容的原版和 MOD 防具可在切换显隐、应用预设和触发条件变换时使用琥珀裂晶、银紫流光、墨染洇花或普通溶解。",
                    "《崛起》三种溶解纹样改用 DX12 直接绘制，沿用原有风格和时长，不再生成溶解材质、贴图和阶段网格。修复切换场景时初次应用预设也会播放溶解的问题。",
                    "《荒野》和《崛起》共用随包压缩的着色器编译器，首次使用时在本地解压，后续复用缓存。",
                    "《荒野》材质编辑模式新增参数名称和用途说明。点击「i」可查看常用范围和各分量的含义，搜索也可匹配说明。支持自定义材质参数映射。",
                    "《荒野》换装、切换场景或在 SKS 中编辑其他角色时暂停形态键控制。修复部分场景下预览角色的预设和溶解效果失效的问题。",
                    "《崛起》修复归还形态键或切换场景后网格仍保留旧权重的问题。",
                    "修复 REFF 使用快捷键切换预设后可能误覆盖原预设的问题。仅使用旧 SKS 键组的分组不再提示重新扫描形态键。"
                }
            },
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
                    title = "V5.1.4",
                    paragraphs = {
                        "Reduced stuttering in Rise when making contact with monsters. After ShapeKeySystem (SKS) rescans, AVM checks the shape keys bound to the preset by name without repeatedly rebuilding the full editor list during combat.",
                        "Fixed an issue in Wilds where AVM could apply the same appearance to a hunter model multiple times per frame. This reduces stuttering on the title screen, during save selection and in gameplay. Different characters with the same model name still receive their own appearance settings.",
                    }
                },
                {
                    title = "V5.1.3",
                    paragraphs = {
                        "Fixed an issue in Wilds where AVM showed shape keys as pending on screens such as save selection and Change Appearance even when ShapeKeySystem (SKS) could already control the hunter preview.",
                        "After you switch save previews or equipment, AVM waits for SKS to scan the current equipment meshes before applying the matching shape key preset. The hunter and scanned copies share keys with the same name.",
                        "If the preview remains unmatched, select your local hunter in SKS and make sure equipment is visible in the game. Try turning off Performance Mode and enabling full scene search in SKS.",
                    }
                },
                {
                    title = "V5.1.2",
                    paragraphs = {
                        "The native REF panel now has Presets, Parts, Rules and Settings tabs. Scroll through groups and presets independently and switch languages in the upper right.",
                        "Create a preset in a separate window while adjusting parts, shape keys and armor height. Relevant parts expand automatically. Duplicate names are flagged before saving. Group creation, membership and sorting also open in separate windows.",
                        "Rules shows one condition and node at a time. In parallel mode, browsing conditions leaves their enabled states and priorities unchanged. Pick a target group and preset together in one window.",
                        "REF lists materials in one column with checkboxes, group ownership and a count of the rows shown. In Wilds, edit colors in REFF. Overwriting a preset preserves its existing colors.",
                        "Wilds adjusts scan frequency as scenes, player rosters and previews change. Scene searches run across multiple frames to reduce overhead during play. Supplemental scans still find characters outside the roster and preview models with identical names.",
                        "Rise can display and search both original mesh names and Chinese translations provided by SKS in shape key lists and selected members. Existing preset bindings stay intact.",
                    }
                },
                {
                    title = "V5.1.1",
                    paragraphs = {
                        "Rise armor presets can now control shape keys through ShapeKeySystem (SKS), including SKS 1.12.0.",
                        "In Wilds and Rise, armor groups can combine mesh visibility and shape keys or manage them separately. Both REF and REFF let you edit members, adjust and copy weights, and set transition times and curves.",
                        "New presets store shape key weights in the armor JSON. Legacy SKS groups keep their original preset override order and still require the original SKS profile and matching option names. Individual weights take priority over group options.",
                        "Armor presets can use Ctrl+F1 through Ctrl+F12. Shortcuts are unassigned by default and pause during scene changes and group member selection.",
                        "Wilds adds Enable Universal Dissolve, off by default. Compatible stock and modded armor can use Amber Crystal, Silver Moon, Ink Bloom or a plain dissolve when toggling visibility, switching presets or applying condition rules.",
                        "Rise now draws all three dissolve patterns directly through DX12. Existing styles and durations carry over. AVM no longer generates dissolve materials, textures or intermediate meshes. Fixed a dissolve playing when a scene first loads its presets.",
                        "Wilds and Rise share a compressed shader compiler. AVM unpacks it locally on first use and reuses the cached files.",
                        "Wilds material editing now shows parameter names and descriptions. Click the info icon for typical ranges and component meanings. Search includes descriptions, and you can supply custom parameter mappings.",
                        "Wilds pauses shape key control while changing equipment, switching scenes or editing another character in SKS. Fixed invalid character objects interfering with presets and dissolves on preview models.",
                        "Fixed stale mesh weights in Rise after releasing a shape key or changing scenes.",
                        "Fixed REFF sometimes overwriting the previous preset when saving after a shortcut switch. Groups that only use legacy SKS options no longer prompt you to rescan for shape keys."
                    }
                },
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
