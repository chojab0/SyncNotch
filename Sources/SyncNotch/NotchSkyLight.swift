import Foundation
import AppKit

/// 실제 macOS 잠금 화면 위에 노치 창을 띄우기 위한 비공개 SkyLight(WindowServer) API 래퍼.
///
/// `jonnyoo/glance`(그리고 그 원본인 Lakr233/SkyLightWindow, MIT)가 쓰는 방식 그대로:
/// 1. `SLSMainConnectionID()` — WindowServer 메인 연결 ID
/// 2. `SLSSpaceCreate(connection, 1, 0)` — 잠금 화면용 전용 space 생성
///    (두 번째 인자 `1`은 필수. 다른 값이면 Finder가 데스크톱 아이콘을 이 space에 그린다)
/// 3. `SLSSpaceSetAbsoluteLevel(connection, space, 400)` — 알림 센터가 잠금 화면에서 그려지는 레벨
/// 4. `SLSShowSpaces(connection, [space])`
/// 5. `SLSSpaceAddWindowsAndRemoveFromSpaces(connection, space, [windowNumber], 7)`로 창을 붙임
/// 6. 잠금 해제 시 `SLSRemoveWindowsFromSpaces(connection, [windowNumber], [space])`로 분리
///
/// `dlopen`/`dlsym`으로만 접근하므로 비공개 프레임워크 링크 오류 없이 빌드된다.
/// 로딩에 실패하면 `shared`가 `nil`이 되어 잠금 화면 표시만 조용히 비활성화된다(크래시 없음).
final class NotchSkyLight {
    /// 로드 실패 시 nil.
    static let shared: NotchSkyLight? = NotchSkyLight()

    private let connection: Int32
    private let space: Int32

    private typealias F_SLSMainConnectionID = @convention(c) () -> Int32
    private typealias F_SLSSpaceCreate = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias F_SLSSpaceSetAbsoluteLevel = @convention(c) (Int32, Int32, Int32) -> Int32
    private typealias F_SLSShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias F_SLSSpaceAddWindowsAndRemoveFromSpaces = @convention(c) (Int32, Int32, CFArray, Int32) -> Int32
    private typealias F_SLSRemoveWindowsFromSpaces = @convention(c) (Int32, CFArray, CFArray) -> Int32

    private let addWindowsAndRemoveFromSpaces: F_SLSSpaceAddWindowsAndRemoveFromSpaces
    private let removeWindowsFromSpaces: F_SLSRemoveWindowsFromSpaces

    /// 알림 센터가 잠금 화면에서 그리는 레벨. 일반 `screenLock` 레벨보다 높다.
    private static let lockScreenSpaceLevel: Int32 = 400

    private init?() {
        let paths = [
            "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight",
            "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight"
        ]
        var handle: UnsafeMutableRawPointer?
        for path in paths {
            handle = dlopen(path, RTLD_NOW)
            if handle != nil { break }
        }
        guard let handle = handle else {
            AppLogger.shared.log("SkyLight 로드 실패 — 잠금 화면 노치 표시 비활성")
            return nil
        }

        guard
            let mainConnectionSym = dlsym(handle, "SLSMainConnectionID"),
            let spaceCreateSym = dlsym(handle, "SLSSpaceCreate"),
            let setLevelSym = dlsym(handle, "SLSSpaceSetAbsoluteLevel"),
            let showSpacesSym = dlsym(handle, "SLSShowSpaces"),
            let addRemoveSym = dlsym(handle, "SLSSpaceAddWindowsAndRemoveFromSpaces"),
            let removeSym = dlsym(handle, "SLSRemoveWindowsFromSpaces")
        else {
            AppLogger.shared.log("SkyLight 심볼을 찾지 못함 — 잠금 화면 노치 표시 비활성")
            return nil
        }

        let mainConnectionID = unsafeBitCast(mainConnectionSym, to: F_SLSMainConnectionID.self)
        let spaceCreate = unsafeBitCast(spaceCreateSym, to: F_SLSSpaceCreate.self)
        let setAbsoluteLevel = unsafeBitCast(setLevelSym, to: F_SLSSpaceSetAbsoluteLevel.self)
        let showSpaces = unsafeBitCast(showSpacesSym, to: F_SLSShowSpaces.self)
        addWindowsAndRemoveFromSpaces = unsafeBitCast(addRemoveSym, to: F_SLSSpaceAddWindowsAndRemoveFromSpaces.self)
        removeWindowsFromSpaces = unsafeBitCast(removeSym, to: F_SLSRemoveWindowsFromSpaces.self)

        connection = mainConnectionID()
        // `1` 플래그는 필수 — 다른 값이면 Finder가 이 space에 데스크톱 아이콘을 그린다.
        space = spaceCreate(connection, 1, 0)
        _ = setAbsoluteLevel(connection, space, Self.lockScreenSpaceLevel)
        _ = showSpaces(connection, [space] as CFArray)
        AppLogger.shared.log("SkyLight 잠금 화면 space 준비 완료 (space \(space))")
    }

    /// 잠금 화면 space에 창을 붙인다. 실제로 잠긴 동안에만 호출할 것.
    func delegate(_ window: NSWindow) {
        let number = window.windowNumber
        guard number > 0 else { return }
        _ = addWindowsAndRemoveFromSpaces(connection, space, [number] as CFArray, 7)
    }

    /// 창을 잠금 화면 space에서 분리해 평소 창 동작으로 돌려놓는다. 잠금 해제 즉시 호출.
    func undelegate(_ window: NSWindow) {
        let number = window.windowNumber
        guard number > 0 else { return }
        _ = removeWindowsFromSpaces(connection, [number] as CFArray, [space] as CFArray)
    }
}
