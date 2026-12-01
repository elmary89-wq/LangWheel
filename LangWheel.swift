// LangWheel — смена раскладки клавиатуры в macOS строго по кругу, как в Windows.
// Запуск: клавиша с глобусом (одиночное нажатие) и Ctrl+Пробел.
//
// Крутит те раскладки, которые включены у человека в системе
// (Системные настройки → Клавиатура → Источники ввода). Никаких зашитых языков.
// Порядок: как в системном списке; при желании задаётся файлом
// ~/Library/Application Support/LangWheel/order — по одному идентификатору в строке
// (список своих идентификаторов: LangWheel --list).
//
// Глобус ловится слушающим event tap'ом (listenOnly): он ничего не перехватывает,
// поэтому Fn+стрелки, Fn+F-клавиши и прочие сочетания работают как раньше.
// Нужно разрешение «Мониторинг ввода» — macOS спросит сама. Ctrl+Пробел разрешений не требует.
import Cocoa
import Carbon

struct Source { let id: String; let code: String; let name: String }
struct Entry { let src: TISInputSource; let info: Source }

func prop(_ s: TISInputSource, _ key: CFString) -> AnyObject? {
    guard let p = TISGetInputSourceProperty(s, key) else { return nil }
    return Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
}

func sourceID(_ s: TISInputSource) -> String? { prop(s, kTISPropertyInputSourceID) as? String }

/// Короткий код для плашки: язык раскладки («en» → EN), иначе первые буквы названия.
func makeCode(_ s: TISInputSource, name: String) -> String {
    if let langs = prop(s, kTISPropertyInputSourceLanguages) as? [String], let l = langs.first, !l.isEmpty {
        return String(l.prefix(2)).uppercased()
    }
    return String(name.prefix(2)).uppercased()
}

/// Включённые раскладки и режимы ввода, которыми можно переключиться.
func enabledSources() -> [Entry] {
    guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else { return [] }
    var out: [Entry] = []
    for s in list {
        guard let cat = prop(s, kTISPropertyInputSourceCategory) as? String,
              cat == (kTISCategoryKeyboardInputSource as String),
              (prop(s, kTISPropertyInputSourceIsSelectCapable) as? Bool) == true,
              let id = sourceID(s) else { continue }
        let name = (prop(s, kTISPropertyLocalizedName) as? String) ?? id
        out.append(Entry(src: s, info: Source(id: id, code: makeCode(s, name: name), name: name)))
    }
    return orderSources(out)
}

/// Порядок: файл order (если есть) → порядок из системных настроек → как отдала система.
func orderSources(_ items: [Entry]) -> [Entry] {
    let orderFile = NSHomeDirectory() + "/Library/Application Support/LangWheel/order"
    var wanted: [String] = []
    if let text = try? String(contentsOfFile: orderFile, encoding: .utf8) {
        wanted = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    } else if let arr = CFPreferencesCopyAppValue("AppleEnabledInputSources" as CFString,
                                                   "com.apple.HIToolbox" as CFString) as? [[String: Any]] {
        for e in arr {
            if let n = e["KeyboardLayout Name"] as? String {
                wanted.append("com.apple.keylayout." + n.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ".", with: ""))
            }
            if let m = e["Input Mode"] as? String { wanted.append(m) }
            if let b = e["Bundle ID"] as? String { wanted.append(b) }
        }
    }
    var result: [Entry] = []
    var used = Set<String>()
    for w in wanted {
        if let it = items.first(where: { $0.info.id == w || $0.info.id.hasPrefix(w + ".") }), !used.contains(it.info.id) {
            result.append(it); used.insert(it.info.id)
        }
    }
    for it in items where !used.contains(it.info.id) { result.append(it) }   // остальные — в конец
    return result
}

if CommandLine.arguments.contains("--list") {
    for e in enabledSources() { print("\(e.info.id)\t\(e.info.code)\t\(e.info.name)") }
    exit(0)
}

let palette: [NSColor] = [.systemBlue, .systemRed, .systemGreen, .systemOrange, .systemPurple, .systemTeal, .systemPink, .systemIndigo]

final class HUD {
    private let panel: NSPanel
    private let label: NSTextField
    private var hideWork: DispatchWorkItem?

    init() {
        let size = NSSize(width: 320, height: 220)
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = true
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let box = NSView(frame: NSRect(origin: .zero, size: size))
        box.wantsLayer = true
        box.layer?.cornerRadius = 32
        panel.contentView = box

        label = NSTextField(labelWithString: "")
        label.font = NSFont.systemFont(ofSize: 150, weight: .heavy)
        label.textColor = .white
        label.alignment = .center
        label.frame = NSRect(x: 0, y: 10, width: size.width, height: 190)
        box.addSubview(label)
    }

    func show(code: String, color: NSColor) {
        label.stringValue = code
        panel.contentView?.layer?.backgroundColor = color.withAlphaComponent(0.92).cgColor
        let screen = NSScreen.screens.first(where: { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }) ?? NSScreen.main
        if let f = screen?.frame {
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
        }
        panel.alphaValue = 1
        panel.orderFrontRegardless()
        hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }
}

let hud = HUD()

var cycleGen = 0   // номер последнего переключения: новое нажатие отменяет проверку старого

/// Включает раскладку и сверяет результат с тем, что реально стоит в системе.
/// Если после нашего выбора раскладку ещё раз сменил кто-то другой (например, системное
/// действие глобуса, не успевшее выключиться), — выбираем нужную снова. Плашка в итоге
/// показывает то, что действительно включено, а не то, что мы хотели.
func verify(_ target: Entry, in all: [Entry], gen: Int, attempt: Int) {
    guard gen == cycleGen else { return }
    let cur = sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue()) ?? ""
    if cur == target.info.id { return }
    NSLog("LangWheel: рассинхрон, хотели \(target.info.id), стоит \(cur), попытка \(attempt)")
    if attempt < 3 {
        _ = TISSelectInputSource(target.src)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { verify(target, in: all, gen: gen, attempt: attempt + 1) }
    } else if let n = all.firstIndex(where: { $0.info.id == cur }) {
        hud.show(code: all[n].info.code, color: palette[n % palette.count])   // не удалось — честно покажем, что стоит
    }
}

func cycle() {
    // Список читаем при каждом нажатии: добавил или убрал раскладку в системе — подхватится сразу.
    let all = enabledSources()
    guard all.count > 1 else { return }       // одна раскладка — крутить нечего
    let cur = sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue()) ?? ""
    let idx = all.firstIndex(where: { $0.info.id == cur }) ?? -1
    for step in 1...all.count {
        let n = (idx + step + all.count) % all.count
        let err = TISSelectInputSource(all[n].src)
        if err == noErr {
            hud.show(code: all[n].info.code, color: palette[n % palette.count])
            cycleGen += 1
            let gen = cycleGen, target = all[n]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { verify(target, in: all, gen: gen, attempt: 1) }
            return
        }
        NSLog("LangWheel: TISSelectInputSource(\(all[n].info.id)) error \(err)")
    }
}

// ── Ctrl+Пробел (Carbon: разрешений не требует; системное сочетание «Предыдущий
// источник ввода» должно быть выключено — это делает install.sh) ──
var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
    DispatchQueue.main.async { cycle() }
    return noErr
}, 1, &spec, nil, nil)

var hotKeyRef: EventHotKeyRef?
let hkID = EventHotKeyID(signature: OSType(0x4C574845) /* 'LWHE' */, id: 1)
let hkStatus = RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey), hkID,
                                   GetApplicationEventTarget(), 0, &hotKeyRef)
if hkStatus != noErr { NSLog("LangWheel: не удалось занять Ctrl+Space, код \(hkStatus)") }

// ── Глобус: одиночное нажатие Fn без других клавиш и модификаторов ──
var fnDown = false
var fnTainted = false
var fnT0: CFAbsoluteTime = 0
var tapPort: CFMachPort?
let otherMods: CGEventFlags = [.maskControl, .maskAlternate, .maskCommand, .maskShift]

let tapCallback: CGEventTapCallBack = { _, type, event, _ in
    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        if let p = tapPort { CGEvent.tapEnable(tap: p, enable: true) }
    case .keyDown:
        if fnDown { fnTainted = true }          // Fn+стрелка, Fn+F1 и т. п. — не наш случай
    case .flagsChanged:
        let flags = event.flags
        let fn = flags.contains(.maskSecondaryFn)
        if fn && !fnDown {
            fnDown = true
            fnTainted = !flags.intersection(otherMods).isEmpty
            fnT0 = CFAbsoluteTimeGetCurrent()
        } else if fn && fnDown {
            fnTainted = true                    // при зажатом Fn нажали другой модификатор
        } else if !fn && fnDown {
            fnDown = false
            let held = CFAbsoluteTimeGetCurrent() - fnT0
            if !fnTainted && held < 0.6 { DispatchQueue.main.async { cycle() } }
        }
    default: break
    }
    return Unmanaged.passUnretained(event)
}

func installTap() -> Bool {
    let mask: CGEventMask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
    guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                       options: .listenOnly, eventsOfInterest: mask,
                                       callback: tapCallback, userInfo: nil) else { return false }
    tapPort = port
    let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
    CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
    CGEvent.tapEnable(tap: port, enable: true)
    return true
}

// Разрешение «Мониторинг ввода» даётся один раз. Без него события глобуса не приходят,
// поэтому tap ставим только после проверки; пока разрешения нет — просим и проверяем
// каждые 3 секунды.
func tryEnableGlobe() -> Bool {
    guard CGPreflightListenEventAccess() else { return false }
    return installTap()
}

if tryEnableGlobe() {
    NSLog("LangWheel: запущен, глобус и Ctrl+Space работают")
} else {
    NSLog("LangWheel: глобус ждёт разрешения «Мониторинг ввода» (Системные настройки → Конфиденциальность и безопасность → Мониторинг ввода → включить LangWheel); Ctrl+Space уже работает")
    _ = CGRequestListenEventAccess()
    Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { t in
        if tryEnableGlobe() { NSLog("LangWheel: разрешение получено, глобус включён"); t.invalidate() }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory) // без значка в Dock
app.run()
