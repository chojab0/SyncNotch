import Foundation
import AppKit
import SwiftUI
import Combine
import Carbon

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {

    let settings = SettingsStore()
    let engine = PlayerEngine()
    let system = SystemControls()
    let locks = LockScreenManager()
    let lockCard = LockScreenNowPlayingController()
    let login = LaunchAtLoginManager()
    let keyboardClean = KeyboardCleanController()
    let spectrum = SpectrumEngine()
    let wallpaper = WallpaperSyncController()
    let liveWallpaper = LiveLyricsWallpaperController()
    let notch = NotchController()
    let edgeGlow = EdgeGlowController()
    let updates = UpdateManager.shared
    let deviceMonitor = DeviceConnectionMonitor.shared
    let powerMonitor = PowerSourceMonitor.shared
    /// v2.5.0 — 권한 없는 내장 타이머/스톱워치 + 시계(Clock.app) 타이머·스톱워치 감시.
    let timer = BuiltInTimerStore()
    let clockApp = ClockAppMonitor()
    /// v2.5.5 — 키보드 입력 소스(한/영) 전환 감시 (권한 0 · Carbon TIS).
    let inputSourceMonitor = InputSourceMonitor()
    /// v2.6.5 — macOS 집중 모드(Focus) 켜짐/꺼짐 감시 (분산 알림 + DoNotDisturb DB 파일).
    let focusMonitor = FocusModeMonitor.shared
    /// v2.6.0 — 실험실 Face ID (Beta) — 기본 꺼짐 · 보안 우선 온디바이스 얼굴 잠금 해제.
    let faceID = FaceIDManager.shared

    private var statusBar: StatusBarController?
    private var settingsWindow: SettingsWindowController?
    private var cancellables = Set<AnyCancellable>()
    /// v2.7.1 — 스펙트럼에 마지막으로 알린 곡 키. 곡이 바뀌면 무음으로 잠가 둔 실시간 캡처를 다시 무장한다.
    private var lastSpectrumTrackKey: String = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        buildMainMenu()

        // 1) 노치 패널 (음량·밝기 HUD · 기기 연결 · 충전 알림은 모두 노치 알약 안에 그린다)
        timer.configure(settings: settings)
        clockApp.configure(settings: settings)
        notch.edgeGlow = edgeGlow
        notch.configure(settings: settings, engine: engine, system: system, locks: locks,
                        login: login, keyboardClean: keyboardClean, spectrum: spectrum,
                        timer: timer, clockApp: clockApp, faceID: faceID)
        // v2.4.3 — Force Click 압력 단계 공유 감시자 (노치 세게 클릭 동작 · 진행 막대 정밀 스크럽)
        ForceTouchMonitor.shared.start()
        // v2.5.4 — 강한 트랙패드 햅틱(MultitouchSupport Force Touch 액추에이터) 설정 반영
        StrongHapticEngine.shared.configure(enabled: settings.strongHapticsEnabled, strength: settings.hapticStrength)
        // v2.5.5 — 키보드 입력 소스(한/영)가 실제로 바뀔 때만 노치에 잠깐 표시한다(첫 상태는 무시).
        inputSourceMonitor.onChange = { [weak self] label in
            self?.notch.showInputSource(label: label)
        }
        inputSourceMonitor.setEnabled(settings.showInputSourceIndicator)
        // v2.6.5 — 집중 모드(Focus) 켜짐/꺼짐 순간 노치 왼쪽에 집중 모드 아이콘·색, 오른쪽에 켜짐/꺼짐 표시
        focusMonitor.onChange = { [weak self] notice in
            self?.notch.showFocusMode(notice)
        }
        focusMonitor.setEnabled(settings.focusModeNoticeEnabled)
        liveWallpaper.configure(settings: settings, engine: engine, spectrum: spectrum)
        edgeGlow.configure(settings: settings, engine: engine, notch: notch, spectrum: spectrum, locks: locks)
        engine.setLyricsOffset(settings.lyricsOffsetSeconds)

        // 1-1) v2.3: 가사 소스(설정) → PlayerEngine · Apple Music 로그인 세션 변화 → 가사 다시 불러오기
        engine.lyricsSourceProvider = { [weak self] in self?.settings.lyricsSource ?? .lrclib }
        AppleMusicLyricsService.shared.onSessionChange = { [weak self] in
            guard let self = self, self.settings.lyricsSource == .appleMusic else { return }
            self.engine.reloadLyrics()
        }
        settings.$lyricsSource.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.engine.reloadLyrics() }
        }.store(in: &cancellables)

        // 2) 잠금 화면 감시 + 잠금화면 리퀴드 글래스 재생 카드 (v2.4.0)
        locks.modeProvider = { [weak self] in self?.settings.lockScreenMode ?? .notchUI }
        locks.visibleProvider = { [weak self] in self?.settings.showNotch ?? true }
        // v2.4.3 — 오답 흔들림 + 키 입력 시 비밀번호 전환 설정
        locks.shakeEnabledProvider = { [weak self] in self?.settings.lockScreenAuthFailureShakeEnabled ?? true }
        locks.autoSwitchProvider = { [weak self] in self?.settings.lockScreenAutoSwitchToPasswordOnType ?? true }
        lockCard.configure(settings: settings, engine: engine, locks: locks, spectrum: spectrum, system: system)
        locks.start()
        // v2.6.0 — 실험실 Face ID (Beta) — 잠금 상태 감시 · 기본 꺼짐이라 설정 전에는 아무것도 하지 않는다.
        faceID.configure(settings: settings, locks: locks)

        // 3) 시스템 볼륨/밝기 + Apple Music + 스펙트럼
        system.hudAllowedProvider = { [weak self] in
            guard let self = self else { return false }
            return self.settings.hudEnabled && self.notch.hudAllowed
        }
        system.start()
        engine.start()
        spectrum.setPlaying(false)
        if settings.realAudioEnabled {
            spectrum.setRealAudio(enabled: true)
        }

        // 3-1) 에어팟·블루투스 오디오 연결 / 전원 연결(충전) 감지 → 노치 알약 애니메이션
        deviceMonitor.onConnect = { [weak self] notice in
            self?.notch.showDeviceConnect(notice)
        }
        deviceMonitor.start()
        powerMonitor.onChargingStart = { [weak self] notice in
            self?.notch.showCharging(notice)
        }
        powerMonitor.onChargingUpdate = { [weak self] notice in
            self?.notch.updateCharging(notice)
        }
        powerMonitor.start()

        // 4) 컨트롤 & 설정 창
        let actions = SettingsActions(
            previewLock: { [weak self] biometric in self?.locks.startPreview(biometric: biometric) },
            previewBiometric: { [weak self] kind in self?.locks.startPreview(kind: kind) },
            previewLockCard: { [weak self] in self?.lockCard.startPreview() },
            previewAuthFailure: { [weak self] in self?.locks.previewAuthFailure() },
            startKeyboardClean: { [weak self] in self?.keyboardClean.activate() },
            refreshLyrics: { [weak self] in self?.engine.reloadLyrics() },
            quit: { NSApp.terminate(nil) },
            expandNotch: { [weak self] in self?.notch.expandPinned() }
        )
        let root = SettingsRootView(
            settings: settings, engine: engine, system: system, locks: locks,
            login: login, keyboardClean: keyboardClean, spectrum: spectrum,
            wallpaper: wallpaper, liveWallpaper: liveWallpaper, notch: notch, edgeGlow: edgeGlow,
            updates: updates, appleMusic: AppleMusicLyricsService.shared,
            timer: timer, clockApp: clockApp, faceID: faceID,
            actions: actions
        )
        settingsWindow = SettingsWindowController(rootView: AnyView(root))
        // v2.4.3 — 노치 Force Click 동작이 'SyncNotch 설정 열기'일 때 설정 창을 앞으로 부른다.
        notch.openSettingsHandler = { [weak self] in
            guard let self = self else { return }
            NSApp.activate(ignoringOtherApps: true)
            self.settingsWindow?.show()
        }

        // 5) 선택형 메뉴 막대 아이콘
        let bar = StatusBarController()
        bar.menuBuilder = { [weak self] menu in self?.buildStatusMenu(menu) }
        statusBar = bar
        bar.setVisible(settings.menuBarIcon)

        // 6) Combine 연결
        bind()

        // v2.5.5 — 로그인 시 자동 실행으로 켜졌으면 아무 창도 올리지 않는다(노치·엔진·리스너만 조용히 시작).
        // Finder·Spotlight·Dock으로 직접 켰을 때만 설정 창을 띄운다.
        if launchedAtLogin {
            AppLogger.shared.log("SyncNotch \(Constants.appVersion) 시작 (로그인 자동 실행 — 창 없이)")
        } else {
            settingsWindow?.show()
            AppLogger.shared.log("SyncNotch \(Constants.appVersion) 시작")
        }

        // v2.3: 앱이 켜질 때 새 버전을 조용히 한 번 확인 (설정 토글, 기본 켬)
        updates.autoCheckOnLaunchIfEnabled()
    }

    private func bind() {
        // v2.5.5 — 한/영 입력 소스 표시 토글 → 감시 시작·중지
        settings.$showInputSourceIndicator.dropFirst().receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in self?.inputSourceMonitor.setEnabled(on) }
        }.store(in: &cancellables)

        // v2.6.5 — 집중 모드 알림 토글 → 감시 시작·중지
        settings.$focusModeNoticeEnabled.dropFirst().receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in self?.focusMonitor.setEnabled(on) }
        }.store(in: &cancellables)

        // 음량·밝기 HUD → 별도 팝업 창이 아니라 노치 알약 자체가 넓어지며 보여 준다.
        // v2.6.1 — receive(on:)·Task 홉을 없애 발행 즉시 같은 런루프에서 노치로 전달한다(HUD 반응 지연 제거).
        system.$hudToast.sink { [weak self] toast in
            MainActor.assumeIsolated {
                guard let self = self, let toast = toast else { return }
                if self.settings.hudEnabled && self.notch.hudAllowed {
                    self.notch.showHUD(toast)
                }
            }
        }.store(in: &cancellables)

        // 재생 상태 → 스펙트럼 애니메이션
        engine.$snapshot.receive(on: RunLoop.main).sink { [weak self] snap in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.spectrum.setPlaying(snap.state == .playing)
                // v2.7.1 — 곡이 바뀌면(무음으로 캡처를 내려 둔 경우 포함) 실시간 스펙트럼을 다시 무장한다.
                let key = snap.isActive ? snap.trackKey : ""
                if key != self.lastSpectrumTrackKey {
                    self.lastSpectrumTrackKey = key
                    if !key.isEmpty { self.spectrum.noteTrackChanged() }
                }
            }
        }.store(in: &cancellables)

        // v2.6.4 — 스펙트럼을 소비하는 화면(노치 · 라이브 가사 바탕화면 · 엣지 라이트)이 하나도 보이지 않으면
        // 시뮬레이션 타이머와 시스템 오디오 캡처(SCStream·FFT)를 완전히 쉰다.
        Publishers.CombineLatest4(settings.$showNotch, settings.$spectrumEnabled,
                                  settings.$liveLyricsWallpaper, settings.$edgeGlowEnabled)
            .receive(on: RunLoop.main)
            .sink { [weak self] combo in
                Task { @MainActor [weak self] in
                    let visible = (combo.0 && combo.1) || combo.2 || combo.3
                    self?.spectrum.setOutputVisible(visible)
                }
            }
            .store(in: &cancellables)

        // 메뉴 막대 아이콘 토글
        settings.$menuBarIcon.receive(on: RunLoop.main).sink { [weak self] visible in
            Task { @MainActor [weak self] in
                self?.statusBar?.setVisible(visible)
            }
        }.store(in: &cancellables)

        // 배경화면 연동 (기본 OFF)
        Publishers.CombineLatest4(settings.$wallpaperSync, engine.$artwork, engine.$albumPalette, engine.$snapshot)
            .receive(on: RunLoop.main)
            .sink { [weak self] combo in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    let wallpaperOn = combo.0
                    let artwork = combo.1
                    let palette = combo.2
                    let snapshot = combo.3
                    let key = snapshot.isActive ? snapshot.trackKey : ""
                    self.wallpaper.sync(enabled: wallpaperOn, trackKey: key, artwork: artwork, palette: palette)
                }
            }
            .store(in: &cancellables)

        // 가사 싱크 미세 조정(설정 → 음악 & 가사 · 고급) → 재생 타임라인 오프셋
        settings.$lyricsOffsetSeconds.receive(on: RunLoop.main).sink { [weak self] seconds in
            Task { @MainActor [weak self] in
                self?.engine.setLyricsOffset(seconds)
            }
        }.store(in: &cancellables)

        // 라이브 가사 바탕화면 (기본 OFF · 잠금/화면 잠자기 중에는 숨김)
        Publishers.CombineLatest3(settings.$liveLyricsWallpaper, locks.$isLocked, locks.$displayAsleep)
            .receive(on: RunLoop.main)
            .sink { [weak self] combo in
                Task { @MainActor [weak self] in
                    self?.liveWallpaper.setEnabled(combo.0, suspended: combo.1 || combo.2)
                }
            }
            .store(in: &cancellables)

        // v2.4.3 — 잠금화면 오답 흔들림 · 키 입력 시 비밀번호 전환 설정이 바뀌면 잠금 중 감시를 다시 구성
        settings.$lockScreenAuthFailureShakeEnabled.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.locks.authSettingsChanged() }
        }.store(in: &cancellables)
        settings.$lockScreenAutoSwitchToPasswordOnType.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            Task { @MainActor [weak self] in self?.locks.authSettingsChanged() }
        }.store(in: &cancellables)

        // v2.5.0 — 시계 앱 연동 토글 → 감시 시작/중지
        settings.$clockAppSyncEnabled.dropFirst().receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in self?.clockApp.setEnabled(on) }
        }.store(in: &cancellables)

        // v2.5.4 — 강한 햅틱 토글·세기 → StrongHapticEngine(안전 상한 1.0)
        settings.$strongHapticsEnabled.receive(on: RunLoop.main).sink { [weak self] on in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                StrongHapticEngine.shared.configure(enabled: on, strength: self.settings.hapticStrength)
            }
        }.store(in: &cancellables)
        settings.$hapticStrength.receive(on: RunLoop.main).sink { [weak self] strength in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                StrongHapticEngine.shared.configure(enabled: self.settings.strongHapticsEnabled, strength: strength)
            }
        }.store(in: &cancellables)
    }

    // MARK: - 앱 수명

    /// v2.5.5 — 로그인 자동 실행으로 켜졌는지 판별한다.
    /// 1) LaunchAgent plist가 넘기는 `--launched-at-login` 인자.
    /// 2) 시스템 로그인 항목(SMAppService 등)으로 켜지면 AppleEvent `kAEOpenApplication`의
    ///    `keyAEPropData`가 `keyAELaunchedAsLogInItem`로 온다.
    private var launchedAtLogin: Bool {
        if CommandLine.arguments.contains(LaunchAgentSupport.launchedAtLoginArgument) { return true }
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsWindow?.show()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // v2.7.1 — SCStream 오디오 출력을 먼저 떼고(removeStreamOutput → stopCapture) 종료한다.
        // 그렇지 않으면 replayd의 AudioTap과 coreaudiod `PreventUserIdleSystemSleep`이 남을 수 있다.
        spectrum.shutdown()
        wallpaper.shutdown()
        liveWallpaper.shutdown()
        edgeGlow.shutdown()
        keyboardClean.deactivate()
        deviceMonitor.stop()
        powerMonitor.stop()
        engine.stop()
        system.stop()
        locks.stop()
        faceID.shutdown()
        clockApp.stop()
        timer.shutdown()
        ForceTouchMonitor.shared.stop()
        lockCard.shutdown()
        notch.shutdown()
        StrongHapticEngine.shared.shutdown()
        inputSourceMonitor.stop()
        statusBar?.setVisible(false)
    }

    // MARK: - 메인 메뉴

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // 앱 메뉴
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu(title: "SyncNotch")
        appMenu.addItem(withTitle: "SyncNotch 정보", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let prefs = NSMenuItem(title: "설정…", action: #selector(openSettingsWindow(_:)), keyEquivalent: ",")
        prefs.target = self
        appMenu.addItem(prefs)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "SyncNotch 가리기", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "SyncNotch 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu

        // 편집 메뉴
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "편집")
        editMenu.addItem(withTitle: "실행 취소", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "다시 실행", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "잘라내기", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "복사", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "붙여넣기", action: Selector(("paste:")), keyEquivalent: "v")
        editMenu.addItem(withTitle: "모두 선택", action: Selector(("selectAll:")), keyEquivalent: "a")
        editItem.submenu = editMenu

        // 윈도우 메뉴
        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "윈도우")
        windowMenu.addItem(withTitle: "최소화", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "닫기", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    // MARK: - 선택형 메뉴 막대 메뉴

    private func buildStatusMenu(_ menu: NSMenu) {
        let settingsItem = NSMenuItem(title: "SyncNotch 설정 열기…", action: #selector(openSettingsWindow(_:)), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())

        addToggle(to: menu, title: "노치 표시", isOn: settings.showNotch, action: #selector(toggleShowNotch(_:)))
        addToggle(to: menu, title: "가사 한 줄 표시", isOn: settings.showLyricBar, action: #selector(toggleShowLyricBar(_:)))
        addToggle(to: menu, title: "음량·밝기 HUD", isOn: settings.hudEnabled, action: #selector(toggleHUD(_:)))

        // 잠금 화면
        let lockItem = NSMenuItem(title: "잠금 화면", action: nil, keyEquivalent: "")
        let lockMenu = NSMenu(title: "잠금 화면")
        addToggle(to: lockMenu, title: "잠금화면 노치 UI", isOn: settings.lockScreenMode == .notchUI, action: #selector(selectLockNotchUI(_:)))
        addToggle(to: lockMenu, title: "숨김 (Glance 양보)", isOn: settings.lockScreenMode == .hideForGlance, action: #selector(selectLockHide(_:)))
        lockMenu.addItem(.separator())
        let previewTouch = NSMenuItem(title: "미리보기: Touch ID", action: #selector(previewTouchID(_:)), keyEquivalent: "")
        previewTouch.target = self
        lockMenu.addItem(previewTouch)
        let previewPass = NSMenuItem(title: "미리보기: 비밀번호", action: #selector(previewPassword(_:)), keyEquivalent: "")
        previewPass.target = self
        lockMenu.addItem(previewPass)
        let previewCard = NSMenuItem(title: "미리보기: 잠금화면 재생 카드", action: #selector(previewLockCard(_:)), keyEquivalent: "")
        previewCard.target = self
        lockMenu.addItem(previewCard)
        lockItem.submenu = lockMenu
        menu.addItem(lockItem)

        menu.addItem(.separator())

        let cleanTitle = keyboardClean.isActive ? "키보드 청소 모드 해제" : "키보드 청소 모드 시작…"
        let cleanItem = NSMenuItem(title: cleanTitle, action: #selector(toggleKeyboardClean(_:)), keyEquivalent: "")
        cleanItem.target = self
        menu.addItem(cleanItem)

        addToggle(to: menu, title: "로그인 시 자동 실행", isOn: login.isEnabled, action: #selector(toggleLoginAtLogin(_:)))

        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "SyncNotch 종료", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
    }

    private func addToggle(to menu: NSMenu, title: String, isOn: Bool, action: Selector) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = isOn ? .on : .off
        menu.addItem(item)
    }

    // MARK: - Actions

    @objc private func openSettingsWindow(_ sender: Any?) {
        settingsWindow?.show()
    }

    @objc private func toggleShowNotch(_ sender: Any?) {
        settings.showNotch.toggle()
    }

    @objc private func toggleShowLyricBar(_ sender: Any?) {
        settings.showLyricBar.toggle()
    }

    @objc private func toggleHUD(_ sender: Any?) {
        settings.hudEnabled.toggle()
    }

    @objc private func selectLockNotchUI(_ sender: Any?) {
        settings.lockScreenMode = .notchUI
    }

    @objc private func selectLockHide(_ sender: Any?) {
        settings.lockScreenMode = .hideForGlance
    }

    @objc private func previewTouchID(_ sender: Any?) {
        locks.startPreview(biometric: true)
    }

    @objc private func previewPassword(_ sender: Any?) {
        locks.startPreview(biometric: false)
    }

    @objc private func previewLockCard(_ sender: Any?) {
        lockCard.startPreview()
    }

    @objc private func toggleKeyboardClean(_ sender: Any?) {
        if keyboardClean.isActive {
            keyboardClean.deactivate()
        } else {
            keyboardClean.activate()
        }
    }

    @objc private func toggleLoginAtLogin(_ sender: Any?) {
        login.setEnabled(!login.isEnabled)
    }
}
