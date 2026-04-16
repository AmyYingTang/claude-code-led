# ● cc-led

macOS 菜单栏的 Claude Code 状态指示灯。一个彩色小圆点，一眼就知道 CC 在干嘛。

零依赖、原生 Swift、~15MB 内存、开机自启。

## 状态颜色

| 颜色 | 状态 | 触发 |
|------|------|------|
| 🔵 蓝色呼吸 | 待机 | 默认状态 |
| 🟢 绿色 | 任务完成 | Stop hook → 8秒后回蓝 |
| 🟡 琥珀闪烁 | 等待输入 | Notification hook → 直到你操作 |
| 🔴 红色 | 出错 | PostToolUse error → 12秒后回蓝 |
| 🩵 青色 | 工作中 | 手动/自定义 |

## 安装

```bash
git clone <repo> ~/cc-led
cd ~/cc-led
chmod +x install.sh
./install.sh
```

安装脚本会：
1. 编译 Swift 二进制到 `~/.cc-led/`
2. 注册 LaunchAgent（开机自启、崩溃自动重启）
3. 在 `~/.claude/settings.json` 中添加 hooks（不会覆盖已有的 voice pack 等配置）

安装完重启 Claude Code 即可。

## 工作原理

```
CC hooks (Stop/Notification/PostToolUse)
    │
    ▼
cc-led-ctl complete      ← shell 脚本，一行命令
    │
    ▼
Unix domain socket       ← ~/.cc-led/sock (DGRAM)
    │
    ▼
cc-led (菜单栏 app)      ← 更新圆点颜色
```

用 Unix domain socket 而不是文件轮询，延迟在毫秒级。

## 手动测试

```bash
~/.cc-led/cc-led-ctl complete       # 绿
~/.cc-led/cc-led-ctl notification   # 琥珀闪烁
~/.cc-led/cc-led-ctl error          # 红
~/.cc-led/cc-led-ctl idle           # 回到蓝色呼吸
```

也支持单字母缩写：`g` `n` `r` `i` `w`

## 和 voice pack 共存

install.sh 会把 cc-led 的 hooks **追加**到已有配置，不会覆盖 voice pack 的 hooks。同一个事件可以同时触发语音 + 视觉提示。

## 点击菜单栏圆点

点击可以看到当前状态，也可以手动切换状态（方便测试），以及退出应用。

## 卸载

```bash
cd ~/cc-led
./uninstall.sh
```

会清除二进制、LaunchAgent、socket 文件，以及 Claude Code settings 中的 cc-led hooks。

## 自定义

改颜色：编辑 `Sources/main.swift` 中 `LEDState.color`，然后重新 `./install.sh`。

改自动复位时间：编辑 `LEDState.autoResetDelay`。

想要更大的圆点：改 `makeIcon` 中的 `dotSize`。

## 要求

- macOS 12+
- Xcode Command Line Tools（`xcode-select --install`）
- Claude Code（带 hooks 支持）
