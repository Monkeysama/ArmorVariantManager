# Armor Variant Manager

[简体中文](README.md) · **English**

| Supported games | Latest release | ZIP file under Assets |
| --- | --- | --- |
| Monster Hunter Wilds / Monster Hunter Rise | [Download for Monster Hunter](https://github.com/Monkeysama/ArmorVariantManager/releases/latest) | `ArmorVariantManager-vX.Y.Z.zip` |
| Resident Evil 4 (Remake) / Resident Evil Requiem (RE9) | [Download for Resident Evil](https://github.com/Dimcirui/ArmorVariantManager-RE/releases/latest) | `ArmorVariantManager-RE-vX.Y.Z.zip` |

Armor Variant Manager (AVM) lets you combine multiple looks in one mod and switch between meshes, materials, and presets in game. All variants share a single equipment slot.

## Installation

1. Install [REFramework](https://github.com/praydog/REFramework/releases) for your game.
2. Follow the download link above for your game. Under **Assets**, choose the ZIP file that matches the table. `X.Y.Z` stands for the version number. Skip the **Source code** archives that GitHub generates.
3. Close the game and extract the ZIP into the game's root folder. Before updating, back up your settings in `reframework/data`.

The rest of this guide covers **Monster Hunter**. For Resident Evil, see the [installation guide (Chinese)](https://github.com/Dimcirui/ArmorVariantManager-RE#readme) or the [RE4 user manual (English)](https://github.com/Monkeysama/ArmorVariantManager/blob/resident-evil/docs/RE4_USER_MANUAL_EN.md).

## For players

### Using the REFramework menu

Open REFramework (REF) and expand **Armor Variant Manager** under **Script Generated UI**. Click **EN** or **中** in the upper-right corner to switch languages.

- **Choose a preset.** Select armor or weapons at the top, then pick a group and a preset under **Presets**. Each list shows up to eight entries. Hover over a list and scroll, or click the arrows beside the page number. Changing pages keeps your current look.
- **Create a preset.** Pick a group and click **Edit Parts**, or leave the name blank and click **New Preset**. The editor initially expands the parts in that group. Adjust your look, enter a name at the bottom, and save. Closing the editor keeps your changes without creating a preset.
- **Save a look you've already adjusted.** Enter a name in the main panel and click **New Preset**. To update the selected preset, click **Overwrite Preset**.
- **Manage groups.** When you add a group, edit its members, or change the order, the editor opens beside the REF window if space allows. Otherwise it appears below the preset lists. Each list scrolls independently. Click **×** to cancel.
- **Show or hide parts.** Under **Parts**, expand a part, search for a material by name, and click its row to toggle visibility. A dash means the group named on the right controls that material. Select that group to edit it. If shape keys are available, you can switch to the shape key editor.
- **Adjust values.** Drag a slider or click the number on its right to type a value. The panel adjusts the number of columns to fit the REF window.
- **Dissolve transitions in Rise.** Under **Settings**, turn on **Enable Dissolve Transition**, then choose a style and duration. The three patterns use DirectX 12 and work with compatible base game equipment and custom materials. No hot reloading is required.
- **Dissolve transitions in Wilds.** Under **Settings → Armor Dissolve**, turn on **Enable Universal Dissolve** to choose Amber Crystal, Silver Moon, Ink Bloom, or Plain Dissolve. This option is off by default. When off, only materials with a built-in dissolve effect animate. See the [dissolve guide for both games (Chinese)](docs/DISSOLVE.md).
- **Set defaults and shortcuts.** Return to **Presets** to save visibility changes. Selecting a preset applies it immediately and, by default, makes it the group's default. Expand **Preset Options** to change this behavior, reorder or delete presets, or assign armor shortcuts.
- **Adjust shape keys.** Install [ShapeKeySystem](https://github.com/Dimcirui/ShapeKeySystem/releases) (SKS) to control shape keys on your local hunter. Visibility presets work without SKS.
- **Switch looks automatically.** Configure conditions under **Rules**. To adjust armor height, open **Presets**.
- **Import a preset in Rise.** Use **Manual Find Preset** in the armor menu to load a JSON file or backup from another set. If reading or saving fails, AVM keeps your current configuration.

### Armor visibility and shape keys in Wilds and Rise

In Rise, SKS versions that support original mesh names show both the original names and available Chinese translations in the shape key list and selected members. You can search by either name. Presets and controls keep using the original identifiers. If SKS is older or the mesh cannot be read, some entries may appear as numbers.

1. Open **Add Group** or **Edit members**. Select entries under **Mesh visibility** and **Shape keys**. You can remove entries from **Selected members**. Changes take effect only when you confirm. **Removing a member clears its current value and its settings in every preset in that group.**
2. Groups with only materials open the visibility controls. Groups with only shape keys open **Free adjustment**. Mixed groups let you switch between the two. AVM keeps unmatched entries when you change equipment or SKS is unavailable. Search by original name, Chinese name, or note. You can filter by part or hide automatic expressions. Keys with the same name share a weight. Expand a key to see the affected parts.
3. Save or overwrite a preset. For example, add a jacket and the `Corset` shape key to a “Top” group. Show the jacket and set `Corset` to 0.8, then save as “Fitted”. Hide the jacket and set the key to 0, then save as “Loose”. Switching presets discards unsaved changes in that group. Under **More**, you can copy values for keys available in the target group, release all keys, or configure transitions.
4. Set a preset as the default, use it in a rule, or bind **Ctrl+F1** through **Ctrl+F12**. Shortcuts start unassigned and are saved in the armor JSON. Each shortcut can be used only once per set. Shortcuts work while the game has focus and pause during scene changes, on the weapons tab, and while editing members.

**Who controls a key?** A regular group has exclusive control among regular groups. Adding a key copies its current value and suspends the entry in the default group. Removing the key or deleting the group restores that entry. Global groups may overlap. AVM checks global groups first, then regular groups, then the default group. At each level, the first valid value from top to bottom wins.

**A weight of 0 still controls the key.** Use **Release** to give up control. AVM leaves channels held by other plugins alone. If SKS takes back a channel early, click **Retake** in AVM.

In Wilds, open **Change Appearance → Hunter** and show your equipment. In SKS, select your local hunter, turn off Performance Mode and enable full scene search. Once SKS scans the preview, AVM can adjust its armor shape keys. SKS applies matching keys to the hunter and scanned copies together. You can turn Performance Mode back on after leaving the editor.

If SKS is editing another character or the model is rebuilding after an equipment change, wait until your hunter is ready. AVM disables conflicting entries if different original names refer to the same SKS channel.

To share a look, send the armor JSON file. The recipient needs the matching model and SKS. Individual key control depends on the installed SKS version. Offline tests covered SKS 1.15.0 and 1.28.0 in Wilds, and 1.12.0, 1.26.0, and 1.28.0 in Rise. Older presets that reference SKS groups still require the original configuration and matching option names. Individual key values take precedence.

### Optional REFF interface

For a separate web interface, install [REFF](https://github.com/Monkeysama/REFF). Close the REFramework menu, press the REFF shortcut (**Home** by default), and choose **Armor Variant Manager** from the plugin list.

The first launch uses the classic white theme. You can change the theme in Settings. REFF remembers your choice separately for each game.

### Troubleshooting

- **My presets disappeared after I changed equipment.** A mod tool may have changed the equipment ID, leaving the new set without a matching file. Try **Auto Find Preset**. In Rise, you can also import the original file manually.
- **My mod manager overwrote my presets.** Reinstalling a mod can replace the main configuration. Restore the backup when AVM prompts you about a conflict. Back up your data folder before future updates.
- **The game stutters or loses frames.** In Wilds, increase the scan interval or equipment cache duration, or reduce the scan batch size. These changes can delay detection of equipment changes. In Rise, turn off **Apply variants to other players** if you only manage your own hunter.

## For mod authors

### 1. Armor and weapon parts

Open **Parts** to inspect the materials on the equipped armor or weapon. The checkbox beside each material shows or hides its associated mesh.

### 2. Presets

Under **Presets**, enter a new name and click **New Preset** to save the current look. To update an existing preset, select it first, adjust the look, then click **Overwrite Preset**.

Selecting a preset applies it immediately. **Automatically set selected preset as default** is on by default. Turn it off to use **Set as Default** to choose which preset loads next time.

### 3. The default group

The **Default Group** starts with every material and cannot be deleted. When you move a material into a regular group, the default group still lists it and shows which group controls it. Edit the material in its assigned group.

The default group works well for a single change, such as showing or hiding a cape, or for switching all materials together.

### 4. Regular groups

Click **Add Group**, select members, enter a name, and click **Confirm Create Group**. Cancel to leave without creating a group. Armor groups can contain materials, shape keys, or both. Weapon groups in Wilds require at least one material.

Each regular group takes control of its selected materials from the default group. Use separate groups for parts that change independently. For example, create a skirt group with “Long”, “Short”, and “None” presets and a boots group with “Tall” and “Short” presets. You can then change the boots without changing the skirt.

### 5. Global groups

Select **Global Group** when adding a group. Choose the members and save as usual.

- Global groups share materials with other groups. Adding a material to a global group leaves its existing group membership intact.
- **Hiding a material in any global group takes priority.** Other groups can still record changes to that material, but it stays hidden until all global groups allow it to appear.
- To add red, yellow, and blue variants to the skirt and boots example, use one global group to hide the unused colors across both parts. This saves you from creating a preset for every combination of style and color.

### 6. Conditional transformations

Use **Rules** to switch presets automatically in response to game events.

1. Select a condition, then choose the state or node to edit.
2. Click **Add Condition** or an existing target row. Choose a group and preset in the popup, then confirm. In REFF, open the transformation controls at the bottom of the page.
3. In **Condition Selection** mode, selecting a condition activates it. In **Parallel Conditions** mode, selecting a condition opens it for editing. Enable each condition separately and set its priority. The numbers in the list show the priority of enabled conditions. Smaller numbers take precedence. Rise also has a master switch for transformations.

AVM restores the previous preset when the condition ends. For example, if dropping below 80 HP switches preset A to B, recovering above 80 HP restores A.

In Wilds, hit reactions support normal, looping, and chained sequences. Each node in a chain can have its own duration and target preset. **Health and hit tests change your character's actual HP.**

### 7. Preset files

AVM saves presets in `reframework\data\ArmorVariantManager`. File names use the equipment ID shown in the panel. ID formats differ between games.

- **Armor.** Wilds uses the Body slot to identify a set. An example file is `ch03_060_0002.json`.
- **Weapons.** AVM uses the equipped weapon's ID, such as `it0300_0020` in Wilds.

### 8. Ground Clipping Fix

Adjust the visible height of armor in either game under **Presets** in REF. In REFF, use the control at the bottom right of the parts and materials panel. Hover over the info button or focus it with the keyboard for details. The adjustment is off by default and ranges from −10 to +50 cm.

- **Preview and save.** Changes appear immediately. Create or overwrite a preset in the current group to save both the checkbox state and the height.
- **Combine presets.** Only checked presets change the height. An unchecked preset keeps the current height. If several groups apply in sequence, the last checked preset determines the height.
- **Return to zero.** Use a checked preset set to 0 cm, or click **Reset** to check the box and set the value to 0 cm. Default presets and transformation rules also skip unchecked values. When a rule ends, the height returns to the manual setting.
- **Rise** adjusts the Cog bone on the local hunter you control.
- **Wilds** applies each model's armor presets to players rendered on your computer, including other players, menu previews, save selection, character creation, and cutscenes. The character and their weapons move together. Adjustments pause during loading and while riding a Seikret.

This setting affects only how the skeleton appears on your computer. Physics, collision, and other players' views stay unchanged. Older JSON presets without this setting load with it disabled.

## Development

See the [development guide (Chinese)](DEVELOPMENT.md).

## Changelog

See the [changelog](CHANGELOG.md).

## Authors

MK, Moon, AZUSA, Ensicht, and [Dimcirui](https://github.com/Dimcirui)

## Acknowledgments

Parts of AVM's logic draw on [MDF-XL](https://github.com/SilverEzredes/MDF-XL).
