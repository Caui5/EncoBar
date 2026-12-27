import AppKit
import SwiftUI
import Carbon
import CoreBluetooth

func test() {
    let l = BudsLink()
    var buf = [UInt8]()
    let f = frame(0x8106,seq:1,[0,3,1,83,2,0xB2,3,255])
    buf += f.prefix(5)
    precondition(takeFrames(&buf).isEmpty)
    buf += f.dropFirst(5)
    buf += frame(0x810C,seq:2,[0,1,1,128,0])
    for packet in takeFrames(&buf) { l.handle(packet.cmd,packet.payload) }
    precondition(l.mode == 7 && l.battery["L"]?.level == 83 && l.battery["R"]?.charging == true && l.battery["Case"] == nil)
    l.handle(0x8100,[0,0,0,0,0,0,136,0])
    l.handle(0x812A,[0,2])
    l.handle(0x810D,[0,2,6,1,27,0])
    precondition(l.space == 2 && l.game == 1)
    l.handle(0x8100,[0,0,0,0,0,0,8,2])
    l.handle(0x810D,[0,2,40,0,27,1])
    precondition(l.space == 1 && l.game == 0)
    l.handle(0x810C,[0,1,1,0,2])
    precondition(l.mode == 8)
    l.handle(0x8404,[14])
    precondition(l.noiseNotice != nil)
    l.resetState()
    precondition(l.space == nil && l.mode == nil && l.game == nil)
    print("EncoBar protocol tests passed")
}
if CommandLine.arguments.contains("--test") { test(); exit(0) }

final class EarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var dismiss: ()->Void = {}
    override func cancelOperation(_ sender: Any?) { dismiss() }
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 53 { dismiss() } else { super.keyDown(with:event) }
    }
}

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate, CBCentralManagerDelegate {
    var permission: CBCentralManager?
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if CBManager.authorization != .notDetermined { model.refresh() }
    }
    let model = Model()
    let panel = EarPanel(contentRect: NSRect(x:0,y:0,width:348,height:452),
                         styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
    var anchor: NSRect?
    var display: NSScreen?
    var desiredHeight: CGFloat = 452
    var outside: Any?
    var host: NSHostingView<AnyView>!
    var item: NSStatusItem!
    var key: EventHotKeyRef?
    var panelKey: EventHotKeyRef?
    var settingsKey: EventHotKeyRef?
    var deviceWindow: NSWindow?
    @objc func openDevice() {
        hide()
        if deviceWindow == nil {
            let w = NSWindow(contentRect:NSRect(x:0,y:0,width:580,height:696),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
            w.title = "EncoBar · 耳机设置"
            w.isReleasedWhenClosed = false
            w.delegate = self
            let settings = NSHostingView(rootView:DeviceSettings(model:model))
            settings.sizingOptions = []
            w.contentView = settings
            w.contentMinSize = NSSize(width:475,height:420)
            w.center()
            w.setFrameAutosaveName("EncoBarDeviceSettings")
            deviceWindow = w
        }
        model.general = false
        model.deviceWindowOpen = true
        model.refresh()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
        deviceWindow?.deminiaturize(nil)
        deviceWindow?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification:Notification) {
        if notification.object as? NSWindow === deviceWindow {
            model.deviceWindowOpen = false
            NSApp.setActivationPolicy(.accessory)
        }
    }
    func installMenu() {
        let menu = NSMenu()
        let entry = menu.addItem(withTitle:"EncoBar",action:nil,keyEquivalent:"")
        let appMenu = NSMenu()
        entry.submenu = appMenu
        appMenu.addItem(withTitle:"耳机设置…",action:#selector(openDevice),keyEquivalent:",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"隐藏 EncoBar",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"退出 EncoBar",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let win = menu.addItem(withTitle:"窗口",action:nil,keyEquivalent:"")
        let wm = NSMenu(title:"窗口")
        win.submenu = wm
        wm.addItem(withTitle:"最小化",action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        wm.addItem(withTitle:"关闭窗口",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        NSApp.mainMenu = menu
        NSApp.windowsMenu = wm
    }
    func updateIcon() {
        item.isVisible = model.iconVisible
        item.button?.toolTip = model.showTip ? "EncoBar · OPPO Enco X3" : nil
    }
    var iconFrame: NSRect? {
        guard model.iconVisible, let button = item.button, let window = button.window else { return nil }
        return window.convertToScreen(button.convert(button.bounds,to:nil))
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        model.openDevice = { [weak self] in self?.openDevice() }
        item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        let button = item.button!
        button.image = NSImage(systemSymbolName:"earbuds",accessibilityDescription:"EncoBar") ?? NSImage(systemSymbolName:"headphones",accessibilityDescription:"EncoBar")
        model.updateIcon = { [weak self] in self?.updateIcon() }
        model.close = { [weak self] in self?.hide() }
        panel.dismiss = model.close
        updateIcon()
        // Decide visibility once on press, before mouse-up can reopen a dismissed panel.
        button.sendAction(on: [.leftMouseDown])
        button.target = self; button.action = #selector(toggle)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace,.fullScreenAuxiliary,.transient]
        panel.delegate = self
        let body = Panel(model:model).fixedSize(horizontal:false,vertical:true)
            .onGeometryChange(for:CGFloat.self,of:{ $0.size.height }) { [weak self] h in
                DispatchQueue.main.async {
                    guard let self, h > 0, ceil(h) != self.desiredHeight else { return }
                    self.desiredHeight = ceil(h)
                    if self.panel.isVisible { self.place() }
                }
            }
        host = NSHostingView(rootView:AnyView(body))
        host.sizingOptions = []
        let backdrop = NSVisualEffectView()
        backdrop.material = .popover
        backdrop.state = .active
        backdrop.blendingMode = .behindWindow
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 22
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.masksToBounds = true
        backdrop.layer?.borderWidth = 1
        backdrop.layer?.borderColor = NSColor.white.withAlphaComponent(0.18).cgColor
        panel.contentView = backdrop
        host.frame = backdrop.bounds
        host.autoresizingMask = [.width,.height]
        backdrop.addSubview(host)
        NotificationCenter.default.addObserver(self, selector:#selector(hide),
            name:NSApplication.didChangeScreenParametersNotification, object:nil)
        model.show = { [weak self] in DispatchQueue.main.async { self?.show() } }
        var spec = EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(GetApplicationEventTarget(),{ _,event,ptr in
            guard let ptr else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr, id.signature == 0x454E434F else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<Delegate>.fromOpaque(ptr).takeUnretainedValue()
            if id.id == 3 { owner.openDevice() } else if id.id == 2 { owner.toggle() } else if id.id == 1 { owner.model.cycle() }
            return noErr
        },1,&spec,Unmanaged.passUnretained(self).toOpaque(),nil)
        if installed == noErr {
            model.settingsShortcut = RegisterEventHotKey(UInt32(kVK_ANSI_Comma),UInt32(controlKey | optionKey),EventHotKeyID(signature:0x454E434F,id:3),GetApplicationEventTarget(),0,&settingsKey) == noErr
            model.panelShortcut = RegisterEventHotKey(UInt32(kVK_ANSI_E),UInt32(controlKey | optionKey),EventHotKeyID(signature:0x454E434F,id:2),GetApplicationEventTarget(),0,&panelKey) == noErr
            model.shortcut = RegisterEventHotKey(UInt32(kVK_ANSI_N),UInt32(controlKey | optionKey),EventHotKeyID(signature:0x454E434F,id:1),GetApplicationEventTarget(),0,&key) == noErr
        }
        if CommandLine.arguments.contains("--inspect") {
            print("Bluetooth already authorized:", CBManager.authorization == .allowedAlways, "Login enabled:", model.loginStatus == .enabled); fflush(stdout)
        }
        if CBManager.authorization == .notDetermined { permission = CBCentralManager(delegate:self,queue:.main) }
        if CommandLine.arguments.contains("--enable-login") {
            model.setLogin(true)
            print("Login item:", model.loginStatus.rawValue, model.loginError ?? ""); fflush(stdout)
        }
        model.start()
        if CommandLine.arguments.contains("--inspect") {
            for seconds in [3,8,16,30,60,120] {
                DispatchQueue.main.asyncAfter(deadline:.now()+Double(seconds)) { [self] in
                    let l = model.link
                    print("EncoBar",seconds,model.title,model.shortcut,l.productID ?? "-",l.caps,l.mode ?? -1,l.game ?? 255,l.space ?? 255,l.switches,l.battery.mapValues{$0.level},l.lastError ?? "-")
                    fflush(stdout)
                }
            }
        }
        let event = NSAppleEventManager.shared().currentAppleEvent
        let login = event?.paramDescriptor(forKeyword:AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
            || event?.paramDescriptor(forKeyword:AEKeyword(keyAELaunchedAsLogInItem)) != nil
        if !login && !CommandLine.arguments.contains("--background") {
            DispatchQueue.main.async { self.openDevice() }
        }
    }
    @objc func toggle() {
        if panel.isVisible { hide() } else { show() }
    }
    @objc func hide() {
        if let outside { NSEvent.removeMonitor(outside); self.outside = nil }
        model.active = false
        panel.orderOut(nil)
    }
    func place() {
        guard let screen = display else { return }
        let safe = screen.visibleFrame.insetBy(dx:8,dy:8)
        let top = min(safe.maxY, screen.frame.maxY - NSStatusBar.system.thickness - 8)
        let height = min(desiredHeight, top - safe.minY)
        let mid = anchor?.midX ?? (safe.maxX-174)
        let left = min(max(safe.minX,round(mid-174)),safe.maxX-348)
        panel.setFrame(NSRect(x:left,y:top-height,width:348,height:height),display:true)
        panel.invalidateShadow()
    }
    func show() {
        let mouse = NSEvent.mouseLocation
        let rect = iconFrame
        let clicked = NSApp.currentEvent?.type == .leftMouseDown && rect?.contains(mouse) == true
        let point = clicked ? mouse : rect.map { NSPoint(x:$0.midX,y:$0.midY) } ?? mouse
        display = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        anchor = clicked ? NSRect(origin:mouse,size:.zero) : rect
        model.active = true
        model.refresh()
        place()
        panel.makeKeyAndOrderFront(nil)
        if outside == nil {
            outside = NSEvent.addGlobalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] _ in
                guard let self, self.iconFrame?.contains(NSEvent.mouseLocation) != true else { return }
                self.hide()
            }
        }
    }
    func windowDidResignKey(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible, !self.panel.isKeyWindow,
                  self.iconFrame?.contains(NSEvent.mouseLocation) != true,
                  !NSApp.windows.contains(where:{ $0.isKeyWindow && $0 !== self.panel }) else { return }
            self.hide()
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool { openDevice(); return true }
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
