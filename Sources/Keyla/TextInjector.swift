import Cocoa
import ApplicationServices

/// Marker put on every event Keyla posts, so its own event tap ignores them.
let kSyntheticMarker: Int64 = 0x4B45594C
/// Marker on a real keystroke Keyla held back and re-posts (still handled as typing).
let kHeldMarker: Int64 = 0x4B45594D

enum TextInjector {
    private static let source = CGEventSource(stateID: .privateState)

    /// Keyla's own key-downs that are posted but not yet seen by the event tap.
    /// Real keys typed meanwhile are held back until they pass, so text never interleaves (see KeyboardEngine).
    static var inFlight = 0
    static var inFlightSince = Date.distantPast

    private static func post(_ e: CGEvent, down: Bool) {
        e.setIntegerValueField(.eventSourceUserData, value: kSyntheticMarker)
        if down {
            if inFlight == 0 { inFlightSince = Date() }
            inFlight += 1
        }
        e.post(tap: .cghidEventTap)
    }

    static func key(_ code: CGKeyCode, flags: CGEventFlags = []) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            post(e, down: down)
        }
    }

    static func backspace(_ n: Int) { for _ in 0..<max(0, n) { key(51) } }

    /// Types text independent of the active layout.
    static func type(_ text: String) {
        for ch in text {
            let units = Array(String(ch).utf16)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                units.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
                post(e, down: down)
            }
        }
    }

    static func replace(deleting n: Int, with text: String) {
        backspace(n)
        type(text)
    }

    // MARK: Clipboard-based paste (for long text: dictation, AI rewrites)

    static func paste(_ text: String) {
        let pb = NSPasteboard.general
        let saved = pb.pasteboardItems?.map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t, $0) } })
        } ?? []
        pb.clearContents()
        pb.setString(text, forType: .string)
        key(9, flags: .maskCommand) // ⌘V
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            pb.clearContents()
            let items = saved.map { dict -> NSPasteboardItem in
                let it = NSPasteboardItem()
                for (t, data) in dict { it.setData(data, forType: t) }
                return it
            }
            if !items.isEmpty { pb.writeObjects(items) }
        }
    }

    /// Selected text: Accessibility first, ⌘C fallback for apps that don't expose it.
    static func selectedText(completion: @escaping (String?) -> Void) {
        if let s = AX.selectedText(), !s.isEmpty { completion(s); return }
        let pb = NSPasteboard.general
        let before = pb.changeCount
        let saved = pb.string(forType: .string)
        key(8, flags: .maskCommand) // ⌘C
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            guard pb.changeCount != before, let s = pb.string(forType: .string), !s.isEmpty else { completion(nil); return }
            if let saved { pb.clearContents(); pb.setString(saved, forType: .string) }
            completion(s)
        }
    }
}

enum AX {
    static func focused() -> AXUIElement? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.15)
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &v) == .success, let v else { return nil }
        return (v as! AXUIElement)
    }

    static func selectedText() -> String? {
        guard let el = focused() else { return nil }
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextAttribute as CFString, &v) == .success else { return nil }
        return v as? String
    }

    static func selectedRange(_ el: AXUIElement) -> CFRange? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &v) == .success, let v else { return nil }
        var r = CFRange()
        return AXValueGetValue(v as! AXValue, .cfRange, &r) ? r : nil
    }

    static func select(_ el: AXUIElement, _ range: CFRange) {
        var r = range
        guard let v = AXValueCreate(.cfRange, &r) else { return }
        AXUIElementSetAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, v)
    }

    static func string(_ el: AXUIElement, _ range: CFRange) -> String? {
        var r = range
        guard let rv = AXValueCreate(.cfRange, &r) else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, kAXStringForRangeParameterizedAttribute as CFString, rv, &out) == .success
        else { return nil }
        return out as? String
    }

    /// Bounds of a text range, global top-left coordinates.
    static func bounds(_ el: AXUIElement, _ range: CFRange) -> CGRect? {
        var r = range
        guard let rv = AXValueCreate(.cfRange, &r) else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString, rv, &out) == .success,
              let out else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(out as! AXValue, .cgRect, &rect), rect.origin != .zero else { return nil }
        return rect
    }

    /// Asking the app costs an IPC round trip (up to 50 ms in Telegram/Safari); fields don't change mid-word.
    static var secureCheckedAt = Date.distantPast
    private static var secureCached = false
    static func isSecureFieldCached() -> Bool {
        if Date().timeIntervalSince(secureCheckedAt) < 2 { return secureCached }
        secureCached = isSecureField()
        secureCheckedAt = Date()
        return secureCached
    }

    static func isSecureField() -> Bool {
        guard let el = focused() else { return false }
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXSubroleAttribute as CFString, &v)
        return (v as? String) == (kAXSecureTextFieldSubrole as String)
    }

    /// Caret rectangle in Cocoa screen coordinates, if the app exposes it.
    /// Caret bounds in global top-left coordinates. Safe off the main thread.
    static func caretCGRect() -> CGRect? {
        guard let el = focused() else { return nil }
        var rangeV: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXSelectedTextRangeAttribute as CFString, &rangeV) == .success,
              let rangeV else { return nil }
        var boundsV: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(el, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         rangeV, &boundsV) == .success, let boundsV else { return nil }
        var r = CGRect.zero
        guard AXValueGetValue(boundsV as! AXValue, .cgRect, &r), r.width >= 0, r.origin != .zero else { return nil }
        return r
    }

    /// The caret's full line box: many apps return a zero-height rect for an empty range,
    /// so measure the character before the caret when it is on the same line.
    static func caretLineCGRect() -> CGRect? {
        guard let el = focused(), let sel = selectedRange(el) else { return nil }
        let caret = bounds(el, CFRange(location: sel.location + sel.length, length: 0))
        if sel.location > 0, let ch = string(el, CFRange(location: sel.location - 1, length: 1)), ch != "\n", ch != "\r",
           let prev = bounds(el, CFRange(location: sel.location - 1, length: 1)), prev.height > 4 {
            return CGRect(x: max(prev.maxX, caret?.minX ?? 0), y: prev.minY, width: 0, height: prev.height)
        }
        return caret
    }

    static func caretRect() -> NSRect? {
        guard let r = caretCGRect() else { return nil }
        let h = NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x: r.minX, y: h - r.maxY, width: max(r.width, 1), height: max(r.height, 1))
    }
}
