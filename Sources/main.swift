import Cocoa
import Foundation

private func printUsage() {
    print("""
    ColorModeLock - macOS 显示器色彩模式切换与自动锁定工具

    用法:
      直接运行 (无参数)                     启动菜单栏常驻应用
      --list                                列出所有在线显示器及其当前/可用色彩模式
      --set <colorMode> <bitDepth> [uuid]   切换色彩模式 (例: --set RGBFullRange 8)
      --lock [uuid]                         锁定显示器当前色彩模式 (默认第一个外接显示器)
      --unlock [uuid]                       解除锁定
      --apply                               立即检查并恢复所有已锁定的色彩模式
      --help                                显示帮助
    """)
}

private func runCLI(arguments: [String]) -> Int32 {
    let cmd = arguments[1]
    let manager = ColorModeLockManager.shared

    switch cmd {
    case "--help", "-h":
        printUsage()
        return 0

    case "--list":
        let displays = manager.refreshDisplays()
        if displays.isEmpty {
            print("未检测到在线显示器")
            return 0
        }
        for d in displays {
            let lock = manager.rule(for: d.uniqueId)
            let lockStr = lock.map { " [已锁定: \($0.descriptor.shortLabel)]" } ?? ""
            print("显示器: \(d.name) | ID=\(d.displayId) | UUID=\(d.uniqueId) | 外接=\(d.isExternal)\(lockStr)")
            if let cur = d.currentMode {
                let desc = ColorModeDescriptor(modeInfo: cur)
                print("  当前: \(cur.width)x\(cur.height) @ \(String(format: "%.2f", cur.refreshRate))Hz | \(desc.shortLabel) (\(cur.colorMode), \(cur.bitDepth)bit, \(cur.hdrMode))")
            }
            let sorted = d.currentResolutionModes.sorted {
                ColorModeDescriptor(modeInfo: $0).sortTuple < ColorModeDescriptor(modeInfo: $1).sortTuple
            }
            if sorted.count > 1 {
                print("  当前刷新率可用色彩模式 (\(sorted.count)):")
                for m in sorted {
                    let desc = ColorModeDescriptor(modeInfo: m)
                    let curMark = m.isCurrent ? "*" : " "
                    let prefMark = m.isPreferred ? " ★" : ""
                    print("   \(curMark) \(desc.shortLabel)\(prefMark)   [\(m.colorMode) \(m.bitDepth)bit \(m.hdrMode)]")
                }
            }
            if d.extraColorModeCountAtOtherRefreshRates > 0 {
                print("  (另有 \(d.extraColorModeCountAtOtherRefreshRates) 种色彩模式在其他刷新率下可用)")
            }
        }
        return 0

    case "--set":
        guard arguments.count >= 4, let bitDepth = Int(arguments[3]) else {
            print("用法: --set <colorMode> <bitDepth> [displayUUID]")
            return 1
        }
        let colorMode = arguments[2]
        let displays = manager.refreshDisplays()
        let target: CMLDisplayInfo?
        if arguments.count >= 5 {
            target = displays.first { $0.uniqueId == arguments[4] || $0.name == arguments[4] }
        } else {
            target = displays.first { $0.isExternal && $0.currentResolutionModes.count > 1 }
                ?? displays.first { $0.currentResolutionModes.count > 1 }
        }
        guard let display = target else {
            fputs("错误: 未找到目标显示器\n", stderr)
            return 1
        }
        var already: ObjCBool = false
        do {
            try CMLDisplayBridge.applyColorMode(
                colorMode,
                bitDepth: bitDepth,
                hdrMode: nil,
                toDisplayUniqueId: display.uniqueId,
                alreadyActive: &already
            )
            print(already.boolValue
                ? "\(display.name) 已经处于 \(bitDepth)bit \(colorMode)"
                : "已切换 \(display.name) → \(bitDepth)bit \(colorMode)")
            return 0
        } catch {
            fputs("切换失败: \(error.localizedDescription)\n", stderr)
            return 1
        }

    case "--lock":
        let displays = manager.refreshDisplays()
        let target: CMLDisplayInfo?
        if arguments.count >= 3 {
            target = displays.first { $0.uniqueId == arguments[2] || $0.name == arguments[2] }
        } else {
            target = displays.first { $0.isExternal && $0.currentResolutionModes.count > 1 }
                ?? displays.first { $0.currentResolutionModes.count > 1 }
        }
        guard let display = target else {
            fputs("错误: 未找到目标显示器\n", stderr)
            return 1
        }
        if manager.rule(for: display.uniqueId) == nil {
            manager.toggleLock(for: display)
        } else {
            // Re-lock to current mode
            manager.toggleLock(for: display)
            manager.toggleLock(for: display)
        }
        if let rule = manager.rule(for: display.uniqueId) {
            print("已锁定 \(display.name) → \(rule.descriptor.shortLabel)")
        }
        return 0

    case "--unlock":
        if arguments.count >= 3 {
            manager.removeLock(for: arguments[2])
            print("已解除锁定: \(arguments[2])")
        } else {
            for id in Array(manager.rules.keys) {
                manager.removeLock(for: id)
            }
            print("已解除所有显示器锁定")
        }
        return 0

    case "--apply":
        manager.enforceAllNow(reason: "CLI", resetFailures: true)
        print(manager.lastEventMessage ?? "检查完成，所有已锁定显示器均处于正确色彩模式")
        return 0

    default:
        printUsage()
        return 1
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Prevent duplicate menu bar instances
        if let bundleId = Bundle.main.bundleIdentifier {
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            if running.count > 1 {
                NSApplication.shared.terminate(nil)
                return
            }
        }

        statusBarController = StatusBarController()
        ColorModeLockManager.shared.startMonitoring()
    }

    func applicationWillTerminate(_ notification: Notification) {
        ColorModeLockManager.shared.stopMonitoring()
    }
}

// Entry point: support CLI flags or launch menu bar app
let args = CommandLine.arguments
if args.count > 1 && args[1].hasPrefix("-") && !args[1].hasPrefix("-psn_") {
    exit(runCLI(arguments: args))
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
