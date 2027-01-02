import Foundation
import Security
import CryptoKit
import LocalAuthentication

/// v2.6.0 — 실험실 Face ID 금고 오류.
enum FaceIDVaultError: LocalizedError {
    case randomFailed
    case keychain(OSStatus)
    case vaultLocked
    case cryptoFailed
    case notEnrolled
    case storageFailed

    var errorDescription: String? {
        switch self {
        case .randomFailed:
            return "보안 난수 생성에 실패했어요."
        case .keychain(let status):
            return "키체인 오류 (\(status))"
        case .vaultLocked:
            return "금고가 잠겨 있어요 — Touch ID로 금고를 열어 주세요."
        case .cryptoFailed:
            return "암호화/복호화에 실패했어요."
        case .notEnrolled:
            return "등록된 얼굴이 없어요."
        case .storageFailed:
            return "암호화된 파일을 저장하지 못했어요."
        }
    }
}

/// v2.6.0 — 실험실 Face ID의 **로컬 암호화 금고** (보안 우선 — "대신에 그래도 보안은 챙겨주자").
///
/// - **256비트 AES 열쇠**(`CryptoKit.SymmetricKey`, 32바이트 난수)는 macOS 키체인에만 저장한다.
///   1순위: 데이터 보호 키체인 + `kSecAccessControlBiometryAny`(Touch ID) 접근 제어.
///   2순위(이 ad-hoc 빌드/맥에서 1순위가 거부될 때): 열쇠는 여전히 키체인(`WhenUnlockedThisDeviceOnly`)에만
///   두고, **읽기 전에 LAContext 생체 인증(`.deviceOwnerAuthenticationWithBiometrics`)을 반드시 통과**해야 한다.
///   어느 쪽이든 Touch ID 없이는 열쇠를 꺼낼 수 없고, 평문 열쇠를 디스크에 쓰지 않는다.
/// - 얼굴 특징점(Feature Print)과 macOS 로그인 비밀번호는 이 열쇠로 **AES-GCM** 암호화해
///   `~/.syncnotch/FaceID/`에 0600 권한 파일로만 저장한다 (평문은 절대 디스크에 남지 않는다).
/// - 열쇠는 한 번 Touch ID로 꺼내면 **앱 메모리에만** 머문다(세션 캐시). Face ID를 끄거나 앱을 종료하면 버린다.
final class FaceIDKeychainStore {
    static let shared = FaceIDKeychainStore()

    private let service = "com.chojab.syncnotch.faceid"
    private let keyAccount = "vault-key-v1"
    private let modeKey = "faceIDVaultProtectionMode"

    private let directory: URL = Constants.dataDirectory.appendingPathComponent("FaceID", isDirectory: true)
    private var templatesURL: URL { directory.appendingPathComponent("templates.sealed") }
    private var passwordURL: URL { directory.appendingPathComponent("password.sealed") }

    private let lock = NSLock()
    private var cachedKey: SymmetricKey?

    enum ProtectionMode: String {
        /// 키체인 항목 자체가 `kSecAccessControlBiometryAny`(Touch ID) 접근 제어로 잠김.
        case biometricAccessControl
        /// 키체인 항목은 `WhenUnlockedThisDeviceOnly` + 읽기 전 앱 수준 LAContext 생체 인증 필수.
        case localAuthenticationGate
    }

    var protectionMode: ProtectionMode {
        ProtectionMode(rawValue: UserDefaults.standard.string(forKey: modeKey) ?? "") ?? .localAuthenticationGate
    }

    var protectionModeLabel: String {
        switch protectionMode {
        case .biometricAccessControl: return "키체인 생체 접근 제어 (kSecAccessControlBiometryAny · Touch ID)"
        case .localAuthenticationGate: return "키체인 + 앱 수준 Touch ID 인증 게이트"
        }
    }

    private func setProtectionMode(_ mode: ProtectionMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
    }

    // MARK: - 상태

    /// 이번 세션 메모리에 열쇠가 있는지 (= Touch ID로 금고를 연 상태).
    var isVaultUnlocked: Bool {
        lock.lock(); defer { lock.unlock() }
        return cachedKey != nil
    }

    /// 키체인에 금고 열쇠 항목이 있는지 (데이터를 읽지 않으므로 Touch ID 프롬프트가 없다).
    var hasVaultKey: Bool {
        for dp in [true, false] {
            var query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: keyAccount,
                kSecReturnAttributes as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne,
                kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail
            ]
            if dp { query[kSecUseDataProtectionKeychain as String] = true }
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecSuccess || status == errSecInteractionNotAllowed { return true }
        }
        return false
    }

    var hasTemplates: Bool { FileManager.default.fileExists(atPath: templatesURL.path) }
    var hasPassword: Bool { FileManager.default.fileExists(atPath: passwordURL.path) }

    // MARK: - 열쇠 만들기

    /// 새 256비트 열쇠를 만들어 키체인에 저장하고 이번 세션 메모리에 캐시한다 (Touch ID 프롬프트 없음).
    func createAndCacheVaultKey() throws {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw FaceIDVaultError.randomFailed
        }
        let keyData = Data(bytes)
        deleteKeyItem()
        let mode = try addKeyItem(keyData)
        setProtectionMode(mode)
        lock.lock()
        cachedKey = SymmetricKey(data: keyData)
        lock.unlock()
    }

    private func addKeyItem(_ keyData: Data) throws -> ProtectionMode {
        // 1순위: kSecAccessControlBiometryAny(Touch ID) 접근 제어 + 데이터 보호 키체인.
        var acError: Unmanaged<CFError>?
        if let access = SecAccessControlCreateWithFlags(nil,
                                                        kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                        .biometryAny,
                                                        &acError) {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: keyAccount,
                kSecAttrAccessControl as String: access,
                kSecUseDataProtectionKeychain as String: true,
                kSecValueData as String: keyData
            ]
            let status = SecItemAdd(query as CFDictionary, nil)
            if status == errSecSuccess {
                AppLogger.shared.log("FaceIDKeychainStore: 생체 접근 제어(kSecAccessControlBiometryAny) 키체인 항목 생성")
                return .biometricAccessControl
            }
            AppLogger.shared.log("FaceIDKeychainStore: 생체 접근 제어 키체인 저장 실패(\(status)) → 앱 수준 Touch ID 게이트로 대체")
        }
        // 2순위: 열쇠는 여전히 키체인에만 두고, 읽기 전에 LAContext 생체 인증을 반드시 통과해야 한다.
        let fallback: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: keyAccount,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: keyData
        ]
        let status = SecItemAdd(fallback as CFDictionary, nil)
        guard status == errSecSuccess else { throw FaceIDVaultError.keychain(status) }
        AppLogger.shared.log("FaceIDKeychainStore: Touch ID 게이트 키체인 항목 생성")
        return .localAuthenticationGate
    }

    private func deleteKeyItem() {
        for dp in [true, false] {
            var q: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: keyAccount
            ]
            if dp { q[kSecUseDataProtectionKeychain as String] = true }
            SecItemDelete(q as CFDictionary)
        }
    }

    // MARK: - 금고 열기 (Touch ID)

    /// Touch ID로 금고를 열고 열쇠를 이번 세션 메모리에 캐시한다.
    /// - `.biometricAccessControl`: 생체 인증을 마친 `LAContext`를 키체인 읽기에 넘긴다.
    /// - `.localAuthenticationGate`: 키체인을 읽기 전에 LAContext 생체 인증을 반드시 통과해야 한다.
    @MainActor
    func unlockVault(reason: String) async throws -> SymmetricKey {
        if let key = currentKey() { return key }
        let context = LAContext()
        context.localizedCancelTitle = "취소"
        var canError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &canError) else {
            throw FaceIDVaultError.vaultLocked
        }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, error in
                if success {
                    continuation.resume()
                } else {
                    continuation.resume(throwing: error ?? FaceIDVaultError.vaultLocked)
                }
            }
        }
        let data = try readKeyItem(context: context)
        let key = SymmetricKey(data: data)
        lock.lock()
        cachedKey = key
        lock.unlock()
        return key
    }

    private func readKeyItem(context: LAContext?) throws -> Data {
        var lastStatus: OSStatus = errSecItemNotFound
        for dp in [true, false] {
            var q: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: keyAccount,
                kSecReturnData as String: true,
                kSecMatchLimit as String: kSecMatchLimitOne
            ]
            if dp { q[kSecUseDataProtectionKeychain as String] = true }
            if let ctx = context { q[kSecUseAuthenticationContext as String] = ctx }
            var item: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data, data.count == 32 {
                return data
            }
            lastStatus = status
        }
        throw FaceIDVaultError.keychain(lastStatus)
    }

    /// 메모리 캐시의 열쇠를 버린다 (Face ID 끄기 · 앱 종료).
    func lockVault() {
        lock.lock()
        cachedKey = nil
        lock.unlock()
    }

    // MARK: - AES-GCM 봉인/해제

    private func currentKey() -> SymmetricKey? {
        lock.lock(); defer { lock.unlock() }
        return cachedKey
    }

    private func requireKey() throws -> SymmetricKey {
        guard let key = currentKey() else { throw FaceIDVaultError.vaultLocked }
        return key
    }

    func seal(_ plaintext: Data) throws -> Data {
        let key = try requireKey()
        guard let combined = try? AES.GCM.seal(plaintext, using: key).combined else {
            throw FaceIDVaultError.cryptoFailed
        }
        return combined
    }

    func open(_ sealed: Data) throws -> Data {
        let key = try requireKey()
        guard let box = try? AES.GCM.SealedBox(combined: sealed),
              let plain = try? AES.GCM.open(box, using: key) else {
            throw FaceIDVaultError.cryptoFailed
        }
        return plain
    }

    // MARK: - 암호문 파일 (0600)

    private func ensureDirectory() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    private func writePrivate(_ data: Data, to url: URL) throws {
        do {
            try ensureDirectory()
            try data.write(to: url, options: [.atomic])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            throw FaceIDVaultError.storageFailed
        }
    }

    /// 얼굴 특징점(키드 아카이브 Data 배열)을 JSON → AES-GCM으로 봉인해 저장한다.
    func saveTemplates(_ archived: [Data]) throws {
        let payload = try JSONEncoder().encode(archived)
        let sealed = try seal(payload)
        try writePrivate(sealed, to: templatesURL)
    }

    func loadTemplates() throws -> [Data] {
        let sealed = try Data(contentsOf: templatesURL)
        let plain = try open(sealed)
        return try JSONDecoder().decode([Data].self, from: plain)
    }

    /// macOS 로그인 비밀번호를 AES-GCM으로 봉인해 저장한다 (평문 저장 금지).
    func savePassword(_ password: String) throws {
        let sealed = try seal(Data(password.utf8))
        try writePrivate(sealed, to: passwordURL)
    }

    func loadPassword() throws -> String {
        let sealed = try Data(contentsOf: passwordURL)
        let plain = try open(sealed)
        guard let text = String(data: plain, encoding: .utf8) else { throw FaceIDVaultError.cryptoFailed }
        return text
    }

    // MARK: - 즉시 전체 삭제

    /// "모든 얼굴·비밀번호 데이터 삭제" — 키체인 열쇠 · 암호문 파일 · 메모리 캐시 · 등록 수를 한 번에 지운다.
    func deleteAll() {
        deleteKeyItem()
        try? FileManager.default.removeItem(at: directory)
        lock.lock()
        cachedKey = nil
        lock.unlock()
        UserDefaults.standard.removeObject(forKey: modeKey)
        UserDefaults.standard.removeObject(forKey: FaceIDManager.templateCountKey)
    }
}
