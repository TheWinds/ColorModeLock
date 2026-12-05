import Cocoa

private final class ModeMenuPayload: NSObject {
    let display: CMLDisplayInfo
    let mode: CMLColorModeInfo

    init(display: CMLDisplayInfo, mode: CMLColorModeInfo) {
        self.display = display
        self.mode = mode
    }
}

final class StatusBarController: NSObject, NSMenuDelegate {
    private let manager = ColorModeLockManager.shared
    private let statusItem: NSStatusItem
    private let menu = NSMenu()

    override init() {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        menu.delegate = self
        statusItem.menu = menu

        manager.onStateChanged = { [weak self] in
            DispatchQueue.main.async {
                self?.updateStatusButton()
            }
        }

        updateStatusButton()
    }

    func updateStatusButton() {
        guard let button = statusItem.button else { return }

        let symbolName = manager.hasAnyLock ? "lock.display" : "display"
        let fallbackName = "display"
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ColorModeLock")
            ?? NSImage(systemSymbolName: fallbackName, accessibilityDescription: "ColorModeLock")
        image?.isTemplate = true
        button.image = image

        if manager.hasAnyLock {
            let summaries = manager.rules.values
                .sorted { $0.displayName < $1.displayName }
                .map { "\($0.displayName): \($0.descriptor.shortLabel)" }
                .joined(separator: "\n")
            button.toolTip = "ColorModeLock · 已开启锁定保护\n\(summaries)"
        } else {
            button.toolTip = "ColorModeLock · 点击选择并锁定显示器色彩模式"
        }
    }

    // MARK: - NSMenuDelegate

    func menuWillOpen(_ menu: NSMenu) {
        manager.refreshDisplays()
        rebuildMenu()
        updateStatusButton()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let activeDisplays = manager.displays
        let configurableDisplays = activeDisplays.filter { d in
            let modes = d.currentResolutionModes
            if modes.count > 1 { return true }
            if let cur = d.currentMode, cur.colorMode.lowercased() != "auto" { return true }
            return false
        }

        if configurableDisplays.isEmpty {
            let emptyItem = NSMenuItem(title: "未检测到支持色彩模式切换的外接显示器", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            for (index, display) in configurableDisplays.enumerated() {
                if index > 0 {
                    menu.addItem(NSMenuItem.separator())
                }
                addDisplaySection(display)
            }
        }

        // Offline locked displays (if any)
        let onlineIds = Set(activeDisplays.map { $0.uniqueId })
        let offlineRules = manager.rules.values
            .filter { !onlineIds.contains($0.displayUniqueId) }
            .sorted { $0.displayName < $1.displayName }

        if !offlineRules.isEmpty {
            menu.addItem(NSMenuItem.separator())
            let header = NSMenuItem(title: "离线已锁定显示器", action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)

            for rule in offlineRules {
                let item = NSMenuItem(
                    title: "解除锁定：\(rule.displayName)（\(rule.descriptor.shortLabel)）",
                    action: #selector(removeOfflineLock(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = rule.displayUniqueId
                menu.addItem(item)
            }
        }

        // Status / Restore log
        menu.addItem(NSMenuItem.separator())
        if let lastMsg = manager.lastEventMessage {
            let statusText = manager.restoreCount > 0
                ? "\(lastMsg)（累计自动恢复 \(manager.restoreCount) 次）"
                : lastMsg
            let statusLine = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
            statusLine.isEnabled = false
            menu.addItem(statusLine)
        }

        if manager.hasAnyLock {
            let reapplyItem = NSMenuItem(title: "立即检查并恢复锁定模式", action: #selector(reapplyNow), keyEquivalent: "r")
            reapplyItem.target = self
            menu.addItem(reapplyItem)
        }

        let loginItem = NSMenuItem(title: "开机自动启动", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = LaunchAtLoginManager.isEnabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出 ColorModeLock", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func addDisplaySection(_ display: CMLDisplayInfo) {
        let resText: String
        if let cur = display.currentMode {
            let hzStr = cur.refreshRate.truncatingRemainder(dividingBy: 1) < 0.05
                ? String(format: "%.0fHz", cur.refreshRate)
                : String(format: "%.2fHz", cur.refreshRate)
            resText = "\(cur.width)×\(cur.height) @ \(hzStr)"
        } else {
            resText = ""
        }

        // Display title header
        let headerItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        let headerAttr = NSMutableAttributedString(
            string: display.name,
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.labelColor,
            ]
        )
        if !resText.isEmpty {
            headerAttr.append(NSAttributedString(
                string: "  \(resText)",
                attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
            ))
        }
        headerItem.attributedTitle = headerAttr
        menu.addItem(headerItem)

        // Lock toggle item
        let lockedRule = manager.rule(for: display.uniqueId)
        let lockItem = NSMenuItem(title: "", action: #selector(toggleLock(_:)), keyEquivalent: "")
        lockItem.target = self
        lockItem.representedObject = display
        if let rule = lockedRule {
            lockItem.state = .on
            let attr = NSMutableAttributedString(
                string: "已锁定保护：",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .medium),
                    .foregroundColor: NSColor.systemGreen,
                ]
            )
            attr.append(NSAttributedString(
                string: rule.descriptor.shortLabel,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12.5, weight: .regular),
                    .foregroundColor: NSColor.labelColor,
                ]
            ))
            lockItem.attributedTitle = attr
        } else {
            lockItem.state = .off
            lockItem.title = "锁定当前色彩模式（唤醒/重连自动保持）"
        }
        menu.addItem(lockItem)

        // Sorted color modes at current resolution & refresh rate
        let sortedModes = display.currentResolutionModes.sorted { a, b in
            ColorModeDescriptor(modeInfo: a).sortTuple < ColorModeDescriptor(modeInfo: b).sortTuple
        }

        for mode in sortedModes {
            let desc = ColorModeDescriptor(modeInfo: mode)
            let item = NSMenuItem(title: "", action: #selector(selectMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = ModeMenuPayload(display: display, mode: mode)
            item.state = mode.isCurrent ? .on : .off
            item.attributedTitle = attributedTitle(for: desc, isPreferred: mode.isPreferred)
            menu.addItem(item)
        }

        if display.extraColorModeCountAtOtherRefreshRates > 0 {
            let extra = NSMenuItem(
                title: "  另有 \(display.extraColorModeCountAtOtherRefreshRates) 种色彩模式在其他刷新率下可用",
                action: nil,
                keyEquivalent: ""
            )
            extra.isEnabled = false
            extra.attributedTitle = NSAttributedString(
                string: "  另有 \(display.extraColorModeCountAtOtherRefreshRates) 种色彩模式在其他刷新率下可用",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.tertiaryLabelColor,
                ]
            )
            menu.addItem(extra)
        }
    }

    private func attributedTitle(for desc: ColorModeDescriptor, isPreferred: Bool) -> NSAttributedString {
        let result = NSMutableAttributedString()

        let bitText = String(format: "%2d 位", desc.bitDepth)
        result.append(NSAttributedString(
            string: bitText,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium),
                .foregroundColor: NSColor.labelColor,
            ]
        ))

        if isPreferred {
            result.append(NSAttributedString(
                string: " ★",
                attributes: [
                    .font: NSFont.systemFont(ofSize: 11),
                    .foregroundColor: NSColor.secondaryLabelColor,
                ]
            ))
        }

        result.append(NSAttributedString(string: "   "))

        // Dynamic range tag
        let hdrColor: NSColor = desc.isSDR ? .systemGreen : .systemOrange
        result.append(NSAttributedString(
            string: desc.dynamicRangeLabel,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: hdrColor,
            ]
        ))

        result.append(NSAttributedString(
            string: " · ",
            attributes: [.foregroundColor: NSColor.tertiaryLabelColor]
        ))

        // Encoding tag (RGB vs YCbCr)
        let encColor: NSColor = desc.isRGB ? .systemGreen : .systemOrange
        let encString = desc.chromaLabel.map { "\(desc.encodingLabel) \($0)" } ?? desc.encodingLabel
        result.append(NSAttributedString(
            string: encString,
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: encColor,
            ]
        ))

        if let range = desc.rangeLabel {
            result.append(NSAttributedString(
                string: " · ",
                attributes: [.foregroundColor: NSColor.tertiaryLabelColor]
            ))
            let rangeColor: NSColor = desc.isFullRange ? .systemGreen : .systemRed
            result.append(NSAttributedString(
                string: range,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                    .foregroundColor: rangeColor,
                ]
            ))
        }

        return result
    }

    // MARK: - Actions

    @objc private func selectMode(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? ModeMenuPayload else { return }
        manager.selectColorMode(payload.mode, for: payload.display)
    }

    @objc private func toggleLock(_ sender: NSMenuItem) {
        guard let display = sender.representedObject as? CMLDisplayInfo else { return }
        manager.toggleLock(for: display)
    }

    @objc private func removeOfflineLock(_ sender: NSMenuItem) {
        guard let uniqueId = sender.representedObject as? String else { return }
        manager.removeLock(for: uniqueId)
    }

    @objc private func reapplyNow() {
        manager.enforceAllNow(reason: "手动检查", resetFailures: true)
    }

    @objc private func toggleLaunchAtLogin() {
        let next = !LaunchAtLoginManager.isEnabled
        LaunchAtLoginManager.setEnabled(next)
    }

    @objc private func quitApp() {
        manager.stopMonitoring()
        NSApplication.shared.terminate(nil)
    }
}
