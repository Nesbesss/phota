import AppKit
import ApplicationServices

struct AXKey: Hashable {
    let el: AXUIElement
    static func == (a: AXKey, b: AXKey) -> Bool { CFEqual(a.el, b.el) }
    func hash(into h: inout Hasher) { h.combine(CFHash(el)) }
}

enum AX {
    static func get(_ e: AXUIElement, _ attr: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success ? v : nil
    }
    static func string(_ e: AXUIElement, _ attr: String) -> String? { get(e, attr) as? String }
    static func bool(_ e: AXUIElement, _ attr: String) -> Bool? { (get(e, attr) as? NSNumber)?.boolValue }
    static func element(_ v: CFTypeRef?) -> AXUIElement? {
        guard let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }
    static func element(_ e: AXUIElement, _ attr: String) -> AXUIElement? { element(get(e, attr)) }
    static func elements(_ e: AXUIElement, _ attr: String) -> [AXUIElement] { get(e, attr) as? [AXUIElement] ?? [] }
    static func settable(_ e: AXUIElement, _ attr: String) -> Bool {
        var b: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(e, attr as CFString, &b) == .success && b.boolValue
    }
    static func actions(_ e: AXUIElement) -> [String] {
        var v: CFArray?
        return AXUIElementCopyActionNames(e, &v) == .success ? (v as? [String] ?? []) : []
    }
    static func windowID(_ e: AXUIElement) -> Int? {
        var id: CGWindowID = 0
        return _AXUIElementGetWindow(e, &id) == .success && id != 0 ? Int(id) : nil
    }
    static func frame(_ pos: CFTypeRef?, _ size: CFTypeRef?) -> CGRect? {
        guard let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
    static func range(_ e: AXUIElement, _ attr: String) -> CFRange? {
        guard let v = get(e, attr), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CFRange()
        return AXValueGetValue(v as! AXValue, .cfRange, &r) ? r : nil
    }
    static func frame(_ e: AXUIElement) -> CGRect? {
        let v = many(e, [kAXPositionAttribute, kAXSizeAttribute] as CFArray, 2)
        return v.map { frame($0[0], $0[1]) } ?? nil
    }

    /// One round trip for every attribute of a node. This is what makes a scan fast.
    static func many(_ e: AXUIElement, _ attrs: CFArray, _ count: Int) -> [CFTypeRef?]? {
        var out: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(e, attrs, AXCopyMultipleAttributeOptions(rawValue: 0), &out) == .success,
              let list = out as [AnyObject]?, list.count == count else { return nil }
        return list.map { v in
            let id = CFGetTypeID(v)
            if id == CFNullGetTypeID() { return nil }
            if id == AXValueGetTypeID(), AXValueGetType(v as! AXValue) == .axError { return nil }
            return v
        }
    }
}

/// Everything a row needs, read in one call.
struct Node {
    static let attrs = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                        kAXEnabledAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute,
                        kAXPlaceholderValueAttribute, kAXTitleUIElementAttribute, kAXSelectedAttribute, kAXHelpAttribute] as CFArray
    let role, subrole: String
    let title, desc, placeholder, help: String
    let value: CFTypeRef?
    let enabled: Bool
    let frame: CGRect?
    let children: [AXUIElement]
    let titleElement: AXUIElement?
    let selected: Bool?

    init?(_ e: AXUIElement) {
        guard let v = AX.many(e, Node.attrs, 13), let r = v[0] as? String else { return nil }
        role = r
        subrole = v[1] as? String ?? ""
        title = v[2] as? String ?? ""
        desc = v[3] as? String ?? ""
        value = v[4]
        enabled = (v[5] as? NSNumber)?.boolValue ?? true
        frame = AX.frame(v[6], v[7])
        children = v[8] as? [AXUIElement] ?? []
        placeholder = v[9] as? String ?? ""
        titleElement = AX.element(v[10])
        selected = (v[11] as? NSNumber)?.boolValue
        help = v[12] as? String ?? ""
    }

    var secure: Bool { subrole == "AXSecureTextField" }
    var valueText: String? {
        if let s = value as? String { return s }
        if let n = value as? NSNumber { return n.stringValue }
        return nil
    }
    var number: Int? {
        if let n = value as? NSNumber { return n.intValue }
        if let s = value as? String { return Int(s) }
        return nil
    }

    /// The Windows control type the engine already understands.
    var type: String? {
        switch role {
        case "AXButton":
            return subrole == "AXSwitch" || subrole == "AXToggle" ? "CheckBox" : "Button"
        case "AXMenuButton", "AXDisclosureTriangle", "AXColorWell": return "Button"
        case "AXTextField", "AXSearchField", "AXTextArea", "AXDateField", "AXTimeField": return "Edit"
        case "AXCheckBox", "AXSwitch", "AXToggle": return "CheckBox"
        case "AXRadioButton": return subrole == "AXTabButton" ? "TabItem" : "RadioButton"
        case "AXTab": return "TabItem"
        case "AXPopUpButton", "AXComboBox": return "ComboBox"
        case "AXMenuItem", "AXMenuBarItem": return "MenuItem"
        case "AXLink": return "Hyperlink"
        case "AXStaticText": return "Text"
        case "AXImage": return "Image"
        case "AXSlider": return "Slider"
        case "AXIncrementor", "AXStepper": return "Spinner"
        case "AXRow": return subrole == "AXOutlineRow" ? "TreeItem" : "ListItem"
        case "AXWebArea": return "Document"
        case "AXWindow", "AXSheet", "AXDrawer": return "Window"
        case "AXToolbar": return "ToolBar"
        case "AXProgressIndicator", "AXBusyIndicator": return "ProgressBar"
        case "AXGroup", "AXRadioGroup", "AXList": return "Group"
        default: return nil
        }
    }

    /// The control's own label, without looking at other elements.
    var ownName: String {
        if role == "AXStaticText" { return valueText.flatMap { $0.isEmpty ? nil : $0 } ?? (title.isEmpty ? desc : title) }
        switch subrole {
        case "AXCloseButton": return "Close window"
        case "AXMinimizeButton": return "Minimize window"
        case "AXZoomButton", "AXFullScreenButton": return "Zoom window"
        default: break
        }
        if !title.isEmpty { return title }
        if !desc.isEmpty { return desc }
        return ""
    }
}
