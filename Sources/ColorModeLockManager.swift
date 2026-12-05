import Cocoa
import CoreGraphics
import Foundation

final class ColorModeLockManager {
    static let shared = ColorModeLockManager()

    private let defaultsKey = "LockedColorRulesV1"
    private let maxConsecutiveFailures = 3

    private(set) var rules: [String: LockedColorRule] = [:]
    private(set) var displays: [CMLDisplayInfo] = []
    private(set) var restoreCount: Int = 0
    private(set) var lastEventMessage: String?

    var onStateChanged: (() -> Void)?

    private var failureCounts: [String: Int] = [:]
    private var burstWorkItems: [DispatchWorkItem] = []
    private var watchdogTimer: Timer?
    private var isMonitoring = false

    private let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private init() {
        loadRules()
        refreshDisplays()
    }

    // MARK: - Persistence

    private func loadRules() {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: LockedColorRule].self, from: data) else {
            rules = [:]
            return
        }
        rules = decoded
    }

    private func saveRules() {
        if let data = try? JSONEncoder().encode(rules) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    // MARK: - Queries

    var hasAnyLock: Bool {
        !rules.isEmpty
    }

    func rule(for displayUniqueId: String) -> LockedColorRule? {
        rules[displayUniqueId]
    }

    @discardableResult
    func refreshDisplays() -> [CMLDisplayInfo] {
        displays = CMLDisplayBridge.activeDisplays()
        return displays
    }

    // MARK: - User Actions

    @discardableResult
    func selectColorMode(_ mode: CMLColorModeInfo, for display: CMLDisplayInfo) -> Result<Void, Error> {
        var alreadyActive: ObjCBool = false
        do {
            try CMLDisplayBridge.applyColorMode(
                mode.colorMode,
                bitDepth: mode.bitDepth,
                hdrMode: mode.hdrMode,
                toDisplayUniqueId: display.uniqueId,
                alreadyActive: &alreadyActive
            )
            refreshDisplays()
            // If this display is currently locked, update the locked target to the newly chosen mode
            if rules[display.uniqueId] != nil {
                rules[display.uniqueId] = LockedColorRule(
                    displayUniqueId: display.uniqueId,
                    displayName: display.name,
                    colorMode: mode.colorMode,
                    bitDepth: mode.bitDepth,
                    hdrMode: mode.hdrMode
                )
                saveRules()
            }
            failureCounts[display.uniqueId] = 0
            let desc = ColorModeDescriptor(modeInfo: mode).shortLabel
            lastEventMessage = "\(timeStamp()) 已切换 \(display.name) → \(desc)"
            onStateChanged?()
            return .success(())
        } catch {
            refreshDisplays()
            lastEventMessage = "\(timeStamp()) 切换失败：\(error.localizedDescription)"
            onStateChanged?()
            return .failure(error)
        }
    }

    func toggleLock(for display: CMLDisplayInfo) {
        if rules[display.uniqueId] != nil {
            rules.removeValue(forKey: display.uniqueId)
            failureCounts.removeValue(forKey: display.uniqueId)
            saveRules()
            lastEventMessage = "\(timeStamp()) 已解除锁定 \(display.name)"
        } else if let cur = display.currentMode {
            let rule = LockedColorRule(
                displayUniqueId: display.uniqueId,
                displayName: display.name,
                colorMode: cur.colorMode,
                bitDepth: cur.bitDepth,
                hdrMode: cur.hdrMode
            )
            rules[display.uniqueId] = rule
            failureCounts[display.uniqueId] = 0
            saveRules()
            lastEventMessage = "\(timeStamp()) 已锁定 \(display.name) → \(rule.descriptor.shortLabel)"
        }
        updateWatchdogTimer()
        onStateChanged?()
    }

    func removeLock(for displayUniqueId: String) {
        if let removed = rules.removeValue(forKey: displayUniqueId) {
            failureCounts.removeValue(forKey: displayUniqueId)
            saveRules()
            lastEventMessage = "\(timeStamp()) 已解除锁定 \(removed.displayName)"
            updateWatchdogTimer()
            onStateChanged?()
        }
    }

    func enforceAllNow(reason: String, resetFailures: Bool = false) {
        if resetFailures {
            failureCounts.removeAll()
        }
        guard !rules.isEmpty else {
            refreshDisplays()
            onStateChanged?()
            return
        }

        let currentDisplays = refreshDisplays()
        var didChange = false

        for display in currentDisplays {
            guard var rule = rules[display.uniqueId] else { continue }
            if rule.displayName != display.name {
                rule.displayName = display.name
                rules[display.uniqueId] = rule
                saveRules()
            }

            if rule.matches(display.currentMode) {
                failureCounts[display.uniqueId] = 0
                continue
            }

            let failures = failureCounts[display.uniqueId] ?? 0
            if failures >= maxConsecutiveFailures {
                continue
            }

            var alreadyActive: ObjCBool = false
            do {
                try CMLDisplayBridge.applyColorMode(
                    rule.colorMode,
                    bitDepth: rule.bitDepth,
                    hdrMode: rule.hdrMode,
                    toDisplayUniqueId: display.uniqueId,
                    alreadyActive: &alreadyActive
                )
                failureCounts[display.uniqueId] = 0
                if !alreadyActive.boolValue {
                    restoreCount += 1
                    lastEventMessage = "\(timeStamp()) [\(reason)] 自动恢复 \(display.name) → \(rule.descriptor.shortLabel)"
                    didChange = true
                }
            } catch {
                failureCounts[display.uniqueId] = failures + 1
                lastEventMessage = "\(timeStamp()) [\(reason)] 恢复失败：\(error.localizedDescription)"
                didChange = true
            }
        }

        if didChange {
            refreshDisplays()
            onStateChanged?()
        }
    }

    // MARK: - Event Monitoring & Watchdog

    func startMonitoring() {
        guard !isMonitoring else { return }
        isMonitoring = true

        let wsnc = NSWorkspace.shared.notificationCenter
        wsnc.addObserver(self, selector: #selector(handleScreensDidWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleSystemDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        wsnc.addObserver(self, selector: #selector(handleSessionDidBecomeActive), name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleScreenUnlocked), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        dnc.addObserver(self, selector: #selector(handleScreensaverStopped), name: Notification.Name("com.apple.screensaver.didstop"), object: nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRegisterReconfigurationCallback(displayReconfigCallback, selfPtr)

        updateWatchdogTimer()

        // Enforce on startup in case macOS booted/logged in with wrong color mode
        scheduleEnforcementBurst(reason: "启动检查")
    }

    func stopMonitoring() {
        guard isMonitoring else { return }
        isMonitoring = false
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        CGDisplayRemoveReconfigurationCallback(displayReconfigCallback, selfPtr)
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        cancelBurst()
    }

    private func updateWatchdogTimer() {
        watchdogTimer?.invalidate()
        watchdogTimer = nil
        guard isMonitoring, hasAnyLock else { return }

        let timer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
            self?.enforceAllNow(reason: "定时巡检", resetFailures: false)
        }
        timer.tolerance = 1.0
        watchdogTimer = timer
    }

    private func cancelBurst() {
        for item in burstWorkItems {
            item.cancel()
        }
        burstWorkItems.removeAll()
    }

    func scheduleEnforcementBurst(reason: String) {
        cancelBurst()
        failureCounts.removeAll()

        // Apple Silicon DCP/WindowServer may renegotiate display links 0.5-4s after wake/plug.
        // Because applyColorMode is a strict no-op when already in the target mode, extra checks cause zero flicker.
        let delays: [TimeInterval] = [0.35, 1.2, 3.0, 6.0]
        for (idx, delay) in delays.enumerated() {
            let item = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                self.enforceAllNow(reason: reason, resetFailures: idx == 0)
                if idx == 0 {
                    self.onStateChanged?()
                }
            }
            burstWorkItems.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        }
    }

    @objc private func handleScreensDidWake(_ note: Notification) {
        scheduleEnforcementBurst(reason: "屏幕唤醒")
    }

    @objc private func handleSystemDidWake(_ note: Notification) {
        scheduleEnforcementBurst(reason: "系统唤醒")
    }

    @objc private func handleSessionDidBecomeActive(_ note: Notification) {
        scheduleEnforcementBurst(reason: "切换会话")
    }

    @objc private func handleScreenUnlocked(_ note: Notification) {
        scheduleEnforcementBurst(reason: "解锁屏幕")
    }

    @objc private func handleScreensaverStopped(_ note: Notification) {
        scheduleEnforcementBurst(reason: "退出屏保")
    }

    @objc private func handleScreenParametersChanged(_ note: Notification) {
        scheduleEnforcementBurst(reason: "显示器变更")
    }

    fileprivate func handleCGDisplayReconfig(flags: CGDisplayChangeSummaryFlags) {
        // Skip the initial beginConfiguration notification; act when reconfiguration completes
        if flags.contains(.beginConfigurationFlag) {
            return
        }
        DispatchQueue.main.async { [weak self] in
            self?.scheduleEnforcementBurst(reason: "硬件重连")
        }
    }

    private func timeStamp() -> String {
        timeFormatter.string(from: Date())
    }
}

private func displayReconfigCallback(
    _ display: CGDirectDisplayID,
    _ flags: CGDisplayChangeSummaryFlags,
    _ userInfo: UnsafeMutableRawPointer?
) {
    guard let userInfo = userInfo else { return }
    let manager = Unmanaged<ColorModeLockManager>.fromOpaque(userInfo).takeUnretainedValue()
    manager.handleCGDisplayReconfig(flags: flags)
}
