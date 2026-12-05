# ColorModeLock

轻量级原生 macOS 菜单栏工具，用于切换并**自动锁定**外接显示器的色彩模式（如 `8 位 · SDR · RGB · 全范围`），防止 Apple Silicon Mac 在息屏唤醒、锁屏解锁或显示器重连后自动回退到错误的色彩模式（如 `YCbCr 有限范围`）。

## 核心功能

- **即时切换色彩模式**：列出外接显示器在当前分辨率与刷新率下的所有可用色彩模式（位深、SDR / HDR10、RGB / YCbCr 色度采样、全范围 / 范围有限），点击即切换，不影响分辨率、HiDPI 缩放和刷新率。
- **自动锁定与防重置**：按显示器硬件 EDID UUID 持久化保存锁定规则。在以下场景自动检测并在偏离时恢复：
  - 屏幕唤醒 / 系统休眠唤醒
  - 锁屏解锁 / 退出屏保 / 会话切换
  - 显示器热插拔 / 输入源切换 / 硬件重连
  - 后台 5 秒低功耗定时巡检（模式一致时零硬件写入、不闪屏）
- **开机自动启动**：菜单栏一键开启 / 关闭（基于 `~/Library/LaunchAgents/com.local.colormodelock.plist`）。
- **零第三方依赖**：纯 Swift + Objective-C 原生调用系统 `QuartzCore` 框架，无需 root 权限、无需关闭 SIP。

## 系统要求

- macOS 13.0+（主要面向 Apple Silicon M 系列 Mac 外接显示器）
- 本地编译需要 Xcode Command Line Tools（如未安装可运行 `xcode-select --install`）

## 安装与使用

### 方式一：本地一键编译安装（推荐，无 Gatekeeper 拦截）

```bash
git clone https://github.com/TheWinds/ColorModeLock.git
cd ColorModeLock
./build.sh --install
open /Applications/ColorModeLock.app
```

安装后点击顶部菜单栏的显示器图标：
1. 选择需要的色彩模式（例如 `8 位 · SDR · RGB · 全范围`）
2. 点击「**锁定当前色彩模式**」
3. 按需勾选「**开机自动启动**」

### 方式二：打包分发给其他 Mac

```bash
./build.sh --zip
```

将生成的 `build/ColorModeLock-*.zip` 发送到目标 Mac，解压后拖入 `/Applications`。如果首次打开被 macOS 安全机制拦截，在终端执行一次：

```bash
xattr -dr com.apple.quarantine /Applications/ColorModeLock.app
```

## 命令行模式（可选）

```bash
/Applications/ColorModeLock.app/Contents/MacOS/ColorModeLock --list
/Applications/ColorModeLock.app/Contents/MacOS/ColorModeLock --set RGBFullRange 8
/Applications/ColorModeLock.app/Contents/MacOS/ColorModeLock --lock
/Applications/ColorModeLock.app/Contents/MacOS/ColorModeLock --apply
```

## 卸载

1. 在菜单栏取消勾选「开机自动启动」并退出 `ColorModeLock`
2. 删除 `/Applications/ColorModeLock.app`
3. （可选）清理配置：`defaults delete com.local.colormodelock`

## License

MIT
