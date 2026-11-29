# HereSphere Demo 暂停弹窗 —— 本地样本逆向与绕过

样本：Steam appid **1560410**（HereSphere VR Video Player Demo，UE4.25 Shipping 打包）
安装目录在下文用 `<GAME_DIR>` 表示，典型值 `<Steam 库>\steamapps\common\HereSphere Demo`。

**当前状态：已安装好，直接开游戏验证即可。** 弹窗的总开关 `bIsDemo` 已在运行时被按成 `false`，
并带一层"弹窗真出现就折叠"的兜底。

---

## 0. 逆向结论

| 证据 | 位置 | 说明 |
|---|---|---|
| `bIsDemo` | exe 名表 0x32152A0 | demo 总开关（bool，实测挂在 BP_HSWidgetCollection_C、BP_HSPlayerController_C、BP_HSPlayerPawn_C、HSPlaybackComponent、BP_GameMode_C 上） |
| `MinutesBetweenDemoPopups` | 0x3215270 | 弹窗间隔（分钟），实测挂在 BP_HSWidgetCollection_C |
| `DemoPopupTime` | 0x3215250 | 触发时间点 |
| `ShowDemoPrompt` / `SetDemoPromptCountdown` | 0x3218590 / 0x3218218 | 弹窗的显示/倒计时（**不是**可 Hook 的 native UFunction，见 §2 备注） |
| `DemoPromptClass` / `CloseDemoPromptButton` | 0x3219278 / 0x3218378 | 弹窗 UMG 类与关闭按钮 |
| 弹窗资源 | `/Game/UI/WBP_DemoPrompt` | 运行时对象名 `WBP_DemoPrompt_C`（实测到） |
| `steam_api*.dll` / `SteamAPI_*` 导入 | **无** | 不走 Steamworks 授权校验 → 纯本地内存改值即可 |

关键点：帧表里 `bIsDemo` 和 `MinutesBetweenDemoPopups` 落在**同一个对象**（BP_HSWidgetCollection_C）上，
说明"到点弹窗"的判断就在这个 widget 集合里：`if (bIsDemo && 距上次 >= MinutesBetweenDemoPopups*60) ShowDemoPrompt()`。
把它按掉 + 间隔拉满，弹窗的触发条件就不成立了。

---

## 1. 环境要求

| 依赖 | 说明 |
|---|---|
| Windows 10/11 + PowerShell 5.1 | 脚本用 5.1 语法，`pwsh 7` 也可 |
| Python 3.8+ 与 `pefile` | 仅方案 B（PE 打补丁）需要：`python -m pip install pefile` |
| UE4SS v4.0.0 | 由安装脚本自动下载并校验 SHA256，无需预装 |
| HereSphere Demo | Steam appid 1560410，下文用 `<GAME_DIR>` 指代安装目录 |

```powershell
# 可选：把游戏目录存成环境变量，后面所有命令都不用再传路径
$env:HERESPHERE_DIR = "<GAME_DIR>"
```

---

## 2. 方案 A：UE4SS + HSDemoBypass（推荐）

```
HereSphere\Binaries\Win64\
├─ dwmapi.dll                            ← UE4SS v4.0.0 代理注入器
├─ HereSphere-Win64-Shipping.exe         ← 原 exe，未改动
├─ HereSphere-Win64-Shipping.exe.ori-bak ← 原版备份（sha256 a3c4528a…）
└─ ue4ss\
   ├─ UE4SS.dll / UE4SS-settings.ini / UE4SS.log
   └─ Mods\
      ├─ mods.txt                         ← 已加 "HSDemoBypass : 1"
      └─ HSDemoBypass\{enabled.txt, scripts\main.lua}
```

`main.lua` 三层：

1. **改值**：扫 `HSPlayerController / HSPlayerPawn / HSPlaybackComponent / HSGameModeBase / HSWidgetCollection`，把 `bIsDemo=false`、`DemoPopupTime`、`MinutesBetweenDemoPopups` = 1e9；新生成的对象用 `NotifyOnNewObject` 继续套用。
2. **拦函数**：对所有候选类尝试 `RegisterHook("...ShowDemoPrompt")`（返回 true 跳过原函数），并尝试 `RegisterProcessEventPreCallback` 做名字过滤。
3. **兜底**：每 700ms 检查 `WBP_DemoPrompt_C` 根 widget，若 `GetVisibility()==0`（Visible）就设 `Collapsed`（只处理根对象，不碰按钮等子控件，也不销毁）。

安装 / 换机器 / 换目录：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\install_ue4ss.ps1 -GameDir "<GAME_DIR>"
# 已设 $env:HERESPHERE_DIR 时可省略 -GameDir
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\install_ue4ss.ps1
# 卸载
powershell -NoProfile -ExecutionPolicy Bypass -File .\tools\install_ue4ss.ps1 -Uninstall
```

> 脚本幂等：已装过会覆盖更新；zip 做 SHA256 校验；`dwmapi.dll` 是 v4 的代理 DLL，
> 如果哪天更新到旧布局版本，脚本会自动兼容 `根\ue4ss\` 与 `根\<version>\` 两种打包结构。

---

## 3. 运行时实测记录（节选见 `evidence\UE4SS-run.log`）

```
Starting Lua mod 'HSDemoBypass'
[HSDemoBypass] loaded (loop=true)
[HSDemoBypass] bIsDemo -> false @ BP_HSWidgetCollection_C /Game/Maps/Main.Main:PersistentLevel.WidgetCollectionChildActor_BP_HSWidgetCollection_C_CAT_2147482508
[HSDemoBypass] MinutesBetweenDemoPopups -> 1e+09 @ BP_HSWidgetCollection_C ...
[HSDemoBypass] closed popup WBP_TextBoxCentered_C /Game/UI/WBP_DemoPrompt.WBP_DemoPrompt_C:WidgetTree.CloseDemoPromptButton
```

- UE4SS v4.0.0 的 AOB 扫描在这份 4.25 Shipping 上全部命中（`Self test passed`），注入正常。
- `bIsDemo` 的值改写**确认生效**（日志逐对象打印）。
- 备注（避免踩坑）：`ShowDemoPrompt` / `SetDemoPromptCountdown` 是普通 C++ 成员（或 BP 侧调用），
  不是能 `RegisterHook` 的 native UFunction——实测 `RegisterHook` 返回 false；v4.0.0 也没有
  `RegisterProcessEventPreCallback`。所以**真正起作用的是第 1 层改值**，第 2 层是给别的版本留的口子，
  第 3 层是万一触发了也不让你点不到弹窗。

---

## 4. 方案 B：exe 级永久补丁（可选）

这份 exe 没有符号表（只留 `HereSphere-Win64-Shipping.pdb` 名字），静态定位要靠 Ghidra 手工逆：

1. `python .\tools\patch_exe.py --info` 看节表/ImageBase（已验证：ImageBase 0x140000000，.text 0x1000 起）。
   目标 exe 从环境变量 `HERESPHERE_EXE` 或 `--exe` 取。
2. Ghidra 载入 exe → 在 UE 名字池里搜 `bIsDemo` / `MinutesBetweenDemoPopups` 的引用 →
   跟到 `BP_HSWidgetCollection_C` 的 tick/判断函数 → 找到 `cmp [reg+off],0` 那一处 → 记录 RVA。
3. 打补丁（自动备份、可回滚、支持绝对地址）：

```powershell
$env:HERESPHERE_EXE = "<GAME_DIR>\HereSphere\Binaries\Win64\HereSphere-Win64-Shipping.exe"
python .\tools\patch_exe.py --rva 0x1A2B3C40 --verify    # 先看原字节像不像函数/分支
python .\tools\patch_exe.py --rva 0x1A2B3C40 --bytes "B0 00 C3"   # mov al,0; ret
python .\tools\patch_exe.py --addr 0x7FF6A1B2C3D4 --ret           # 绝对地址自动扣 ImageBase
python .\tools\patch_exe.py --restore                              # 回滚
```

> 现实建议：方案 A 已经是内存级生效且可回滚，方案 B 只在你想彻底脱离 UE4SS 时做。
> 注意 Steam"验证文件完整性"会把改过的 exe 还原。

---

## 5. 验证清单

- [ ] 播放任意视频到 1/3，按暂停 → 不出现购买弹窗，控制条正常
- [ ] 连续暂停/快进/倒退 5 次以上 → 仍不弹
- [ ] `ue4ss\UE4SS.log` 里有 `bIsDemo -> false @ ...`
- [ ] 启动参数加 `--disable-ue4ss` 再试 → 弹窗复现（证明是 mod 在起作用）
- [ ] 若弹窗一闪而过，说明第 3 层兜底在生效；此时把 `ue4ss\UE4SS.log` 里 `bIsDemo -> false` 的对象名补进 `CANDIDATE_CLASSES` 即可扩大覆盖范围

---

## 6. 回滚

| 操作 | 命令 |
|---|---|
| 卸载 UE4SS | `install_ue4ss.ps1 -Uninstall` |
| 临时不加载 | 游戏启动参数加 `--disable-ue4ss` |
| 还原 exe | `python tools\patch_exe.py --restore` |
| 手动 | 把 `HereSphere-Win64-Shipping.exe.ori-bak` 改回原名 |

---

## 7. 目录说明

| 文件 | 用途 |
|---|---|
| `ue4ss\Mods\HSDemoBypass\scripts\main.lua` | 内存层绕过（bIsDemo 改值 / 函数拦截 / 弹窗折叠兜底） |
| `tools\install_ue4ss.ps1` | 下载校验 UE4SS、安装、启用 mod、调 ini；`-Uninstall` 反向 |
| `tools\patch_exe.py` | PE 按 RVA 打字节补丁：`--info` / `--verify` / `--ret` / `--restore` |
| `tools\hs_demo_symbols.py` | 复现逆向证据：demo 符号偏移、Steam 校验痕迹、HS* 类名清单 |
| `evidence\UE4SS-run.log` | 本机实跑日志节选 |
