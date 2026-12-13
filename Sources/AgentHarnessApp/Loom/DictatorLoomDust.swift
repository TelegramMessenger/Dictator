import AppKit
import LoomCore
import LoomUI

@MainActor
struct DictatorLoomDust {
    struct Row: Equatable {
        let rect: NSRect
        let radius: CGFloat
        let ancestors: [String]
    }

    static let minimumSize = NSSize(width: 120, height: 32)

    let rows: [String: Row]
    let captured: NSRect
    let image: CGImage?

    static func capture(_ loomView: LoomView) -> DictatorLoomDust? {
        guard SettingsMotion.enabled, loomView.window != nil else { return nil }
        let visible = loomView.visibleRect
        guard visible.width >= 1, visible.height >= 1 else { return nil }
        let rows = rows(in: loomView, visible: visible)
        guard !rows.isEmpty else { return nil }
        var image: CGImage?
        if let rep = loomView.bitmapImageRepForCachingDisplay(in: visible) {
            loomView.cacheDisplay(in: visible, to: rep)
            image = rep.cgImage
        }
        return DictatorLoomDust(rows: rows, captured: visible, image: image)
    }

    private static func isKeyedItem(_ element: Element) -> Bool {
        guard !element.kind.isTransparent else { return false }
        var parent = element.parent
        while let current = parent {
            if current.kind == .forEach { return true }
            guard current.kind.isTransparent else { return false }
            parent = current.parent
        }
        return false
    }

    private static func fits(_ rect: NSRect) -> Bool {
        rect.width >= minimumSize.width && rect.height >= minimumSize.height
    }

    static func rows(in loomView: LoomView, visible: NSRect) -> [String: Row] {
        var rows: [String: Row] = [:]
        func visit(_ element: Element, ancestors: [String], item: Element?) {
            guard !element.style.hidden else { return }
            var path = ancestors
            let item = isKeyedItem(element) ? element : item
            let id = element.style.id
            if !id.isEmpty {
                if rows[id] == nil {
                    var owner = element
                    var rect = loomView.rect(of: element)
                    if !fits(rect), let item, item !== element {
                        owner = item
                        rect = loomView.rect(of: item)
                    }
                    if fits(rect), rect.intersects(visible) {
                        rows[id] = Row(rect: rect, radius: owner.style.cornerRadius, ancestors: ancestors)
                    }
                }
                path.append(id)
            }
            for child in element.children where element.hostsChosenAlternative(child) {
                visit(child, ancestors: path, item: item)
            }
        }
        visit(loomView.runtime.root, ancestors: [], item: nil)
        return rows
    }

    static func ids(in loomView: LoomView) -> Set<String> {
        var ids = Set<String>()
        func visit(_ element: Element) {
            guard !element.style.hidden else { return }
            if !element.style.id.isEmpty {
                ids.insert(element.style.id)
            }
            for child in element.children where element.hostsChosenAlternative(child) {
                visit(child)
            }
        }
        visit(loomView.runtime.root)
        return ids
    }

    func vanished(remaining: Set<String>) -> [String] {
        let gone = Set(rows.keys).subtracting(remaining)
        let outermost = gone.filter { id in
            !(rows[id]?.ancestors.contains(where: gone.contains) ?? false)
        }.sorted { ((rows[$0]?.rect.minY ?? 0), $0) < ((rows[$1]?.rect.minY ?? 0), $1) }
        var seen: [NSRect] = []
        return outermost.filter { id in
            guard let rect = rows[id]?.rect, !seen.contains(where: { $0.contains(rect) }) else { return false }
            seen.append(rect)
            return true
        }
    }

    func slices(_ ids: [String], in loomView: LoomView) -> [SettingsDustSlice] {
        guard let image else { return [] }
        let zoomX = CGFloat(image.width) / max(1, captured.width)
        let zoomY = CGFloat(image.height) / max(1, captured.height)
        return ids.compactMap { id in
            guard let row = rows[id] else { return nil }
            let rect = row.rect.intersection(captured)
            guard rect.width >= 4, rect.height >= 4 else { return nil }
            let top = loomView.isFlipped ? rect.minY - captured.minY : captured.maxY - rect.maxY
            let crop = CGRect(x: (rect.minX - captured.minX) * zoomX, y: top * zoomY, width: rect.width * zoomX, height: rect.height * zoomY).integral
            guard let piece = image.cropping(to: crop) else { return nil }
            return SettingsDustSlice(rect: loomView.convert(rect, to: nil), image: piece, radius: rect == row.rect ? row.radius : 0)
        }
    }

    @discardableResult
    func release(in loomView: LoomView) -> [String] {
        let gone = vanished(remaining: DictatorLoomDust.ids(in: loomView))
        guard !gone.isEmpty, SettingsDust.claim() else { return [] }
        SettingsDust.dissolve(slices(gone, in: loomView), from: loomView)
        return gone
    }
}
