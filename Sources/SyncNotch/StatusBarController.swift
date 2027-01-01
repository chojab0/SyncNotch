import Foundation
import AppKit

/// 선택형 메뉴 막대 아이콘 (기본 OFF — 설정의 "메뉴 막대 아이콘 표시"로 켠다).
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    var menuBuilder: ((NSMenu) -> Void)?

    func setVisible(_ visible: Bool) {
        if visible {
            if statusItem == nil { createItem() }
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func createItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = Self.statusIcon()
            button.imagePosition = .imageOnly
            button.toolTip = "SyncNotch"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menuBuilder?(menu)
    }

    /// 템플릿 아이콘: 노치(위에서 매달린 검은 알약) 모양을 직접 그린다.
    static func statusIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor.black.setFill()
        let body = NSBezierPath(roundedRect: NSRect(x: 2.5, y: 5.0, width: 13, height: 6.5), xRadius: 3.25, yRadius: 3.25)
        body.fill()
        let stem = NSBezierPath(roundedRect: NSRect(x: 5.5, y: 10.0, width: 7, height: 3.5), xRadius: 1.5, yRadius: 1.5)
        stem.fill()
        image.unlockFocus()
        image.isTemplate = true
        return image
    }
}
