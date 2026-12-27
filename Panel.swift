import AppKit
import SwiftUI
import CoreBluetooth
import ServiceManagement

private let jade = Color(nsColor: NSColor(name: nil) { a in
    a.bestMatch(from: [.darkAqua,.aqua]) == .darkAqua
        ? NSColor(red:0.27,green:0.86,blue:0.74,alpha:1)
        : NSColor(red:0.01,green:0.45,blue:0.39,alpha:1)
})

final class Model: ObservableObject {
    let link = BudsLink()
    var shortcut = false
    var panelShortcut = false
    var settingsShortcut = false
    @Published var general = false
    @Published var blackFinish = UserDefaults.standard.object(forKey:"blackFinish") as? Bool ?? false {
        didSet { UserDefaults.standard.set(blackFinish, forKey:"blackFinish") }
    }
    var deviceWindowOpen = false
    var openDevice: ()->Void = {}
    var close: ()->Void = {}
    var updateIcon: ()->Void = {}
    @Published var iconVisible = UserDefaults.standard.object(forKey:"iconVisible") as? Bool ?? true {
        didSet { UserDefaults.standard.set(iconVisible, forKey:"iconVisible"); updateIcon() }
    }
    @Published var showTip = UserDefaults.standard.object(forKey:"showTip") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showTip, forKey:"showTip"); updateIcon() }
    }
    @Published var loginStatus = SMAppService.mainApp.status
    @Published var loginError: String?
    func readLoginStatus() {
        let state = SMAppService.mainApp.status
        if state != loginStatus { loginStatus = state; loginError = nil }
    }
    func setLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        loginError = nil
        do {
            if enabled {
                if service.status == .notRegistered || service.status == .notFound { try service.register() }
            } else if service.status == .enabled || service.status == .requiresApproval {
                try service.unregister()
            }
        } catch {
            loginError = "登录项设置失败：" + error.localizedDescription
        }
        loginStatus = service.status
        if loginStatus == .requiresApproval && enabled { SMAppService.openSystemSettingsLoginItems() }
    }
    var lastANC = 7
    var show: ()->Void = {}
    var active = false
    var wasOnline = false
    var denied: Bool { [.denied,.restricted].contains(CBManager.authorization) }
    var title: String {
        if denied { return "需要蓝牙权限" }
        if link.connected { return link.pending == nil ? "已连接" : "正在确认更改…" }
        if link.lastError != nil { return "控制通道不可用" }
        if link.device != nil { return "正在读取耳机状态…" }
        return "等待连接"
    }
    func start() {
        link.onChange = { [weak self] in
            guard let self else { return }
            let l = self.link
            if let b = l.mode, (4...7).contains(b) { self.lastANC = b }
            if l.connected && !self.deviceWindowOpen && !self.wasOnline && UserDefaults.standard.bool(forKey:"autoShow") { self.show() }
            self.wasOnline = l.connected
            self.objectWillChange.send()
        }
        refresh()
        Timer.scheduledTimer(withTimeInterval: 4, repeats:true) { [weak self] _ in
            guard let self else { return }
            if self.active || self.deviceWindowOpen || !self.link.connected || self.link.device?.isConnected() != true { self.refresh() }
        }
    }
    func refresh() {
        readLoginStatus()
        if CBManager.authorization == .allowedAlways { link.refresh() }
        objectWillChange.send()
    }
    func cycle() {
        if link.connected && link.pending == nil {
            link.setMode(link.mode == 8 || link.mode == 3 ? lastANC : 8)
        }
        show()
    }
    func settings() {
        let path = denied ? "com.apple.preference.security?Privacy_Bluetooth" : "com.apple.BluetoothSettings"
        if let url = URL(string:"x-apple.systempreferences:"+path) { NSWorkspace.shared.open(url) }
    }
}

struct Panel: View {
    @ObservedObject var model: Model
    @AppStorage("autoShow") var autoShow = false
    var link: BudsLink { model.link }
    var busy: Bool { !link.connected || link.pending != nil }
    var anc: Bool { [1,4,5,6,7].contains(link.mode ?? -1) }

    func cell(_ key:String,_ title:String,_ icon:String) -> some View {
        let item = link.battery[key]
        let value = item?.level ?? -1
        return VStack(spacing:5) {
            HStack(spacing:4) {
                Image(systemName:icon)
                Text(title)
            }.font(.system(size:11)).foregroundStyle(.secondary)
            HStack(spacing:2) {
                Text((0...100).contains(value) ? "\(value)%" : "—").font(.system(size:17,weight:.semibold,design:.rounded)).monospacedDigit()
                if item?.charging == true { Image(systemName:"bolt.fill").foregroundStyle(jade) }
            }
            Capsule().fill(.secondary.opacity(0.15)).frame(width:58,height:4)
                .overlay(alignment:.leading) {
                    if (0...100).contains(value) {
                        Capsule().fill(value <= 20 ? Color.orange : jade).frame(width:58*CGFloat(value)/100,height:4)
                    }
                }
        }.frame(maxWidth:.infinity).help(value < 0 ? "耳机暂未报告电量" : title)
    }

    func modeButton(_ title:String,_ icon:String,_ chosen:Bool,_ bit:Int) -> some View {
        Button { link.setMode(bit) } label: {
            VStack(spacing:6) {
                Image(systemName:icon).font(.system(size:19,weight:.medium)).frame(height:23)
                Text(title).font(.system(size:12,weight:.medium))
            }.frame(maxWidth:.infinity).padding(.vertical,9)
            .foregroundStyle(chosen ? jade : Color.primary)
            .background(chosen ? jade.opacity(0.14) : Color.secondary.opacity(0.065),in:.rect(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).stroke(chosen ? jade.opacity(0.38) : .clear))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(chosen ? "已选中" : "未选中")
    }

    var body: some View {
        VStack(spacing:12) {
            HStack(spacing:11) {
                ProductPhoto(black:model.blackFinish).frame(width:44,height:44)
                    .shadow(color:.black.opacity(0.14),radius:2,y:2)
                VStack(alignment:.leading,spacing:3) {
                    Text("OPPO Enco X3").font(.system(size:17,weight:.semibold))
                    HStack(spacing:5) {
                        Circle().fill(link.connected ? jade : .secondary).frame(width:6,height:6)
                        Text(model.title).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button { link.noiseNotice = nil; model.refresh() } label: { Image(systemName:"arrow.clockwise") }
                    .buttonStyle(.glass).buttonBorderShape(.circle).help("刷新耳机状态")
                Menu {
                    Toggle("显示菜单栏图标",isOn:$model.iconVisible)
                    Toggle("显示图标悬停提示",isOn:$model.showTip)
                    Toggle("连接时自动展开",isOn:$autoShow)
                    Toggle("登录时自动启动",isOn:Binding(get:{ model.loginStatus == .enabled },set:{model.setLogin($0)}))
                    if model.loginStatus == .requiresApproval || model.loginError != nil {
                        Button("打开系统登录项设置…") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Divider()
                    Text(model.panelShortcut ? "展开或收起面板    ⌃⌥E" : "重新打开 EncoBar 可展开面板")
                    Text(model.shortcut ? "降噪与通透切换    ⌃⌥N" : "快捷键不可用")
                    Divider()
                    Button("退出 EncoBar") { NSApp.terminate(nil) }.keyboardShortcut("q")
                } label: { Image(systemName:"ellipsis.circle").font(.title3) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("更多选项")
                Button { model.close() } label: {
                    Image(systemName:"xmark.circle.fill").font(.system(size:17)).foregroundStyle(.secondary)
                        .frame(width:21,height:24).contentShape(Rectangle())
                }.buttonStyle(.plain).help("收起面板").accessibilityLabel("收起面板")
            }
            HStack(spacing:0) {
                cell("L","左耳","earbuds")
                Divider().frame(height:32)
                cell("R","右耳","earbuds")
                Divider().frame(height:32)
                cell("Case","充电盒","airpods.chargingcase")
            }.padding(.vertical,12).background(.background.opacity(0.5),in:.rect(cornerRadius:17))

            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Text("噪声控制").font(.headline)
                    Spacer()
                    if model.shortcut { Text("⌃⌥N").font(.caption).foregroundStyle(.secondary).help("切换降噪与通透") }
                }
                HStack(spacing:7) {
                    modeButton("关闭","speaker.wave.2",link.mode == 3,3)
                    modeButton("降噪","waveform.badge.minus",anc,model.lastANC)
                    modeButton("通透","waveform",link.mode == 8,8)
                }
                Picker("降噪强度",selection:Binding(get:{anc ? link.mode ?? 7 : model.lastANC},set:{link.setMode($0)})) {
                    Text("智能").tag(7); Text("轻度").tag(6); Text("中度").tag(5); Text("深度").tag(4)
                }.labelsHidden().pickerStyle(.segmented).disabled(!anc)
            }.disabled(busy)
            Divider()
            VStack(alignment:.leading,spacing:10) {
                HStack {
                    Label("空间音频",systemImage:"person.wave.2").font(.headline)
                    Spacer()
                    if link.space == nil {
                        Text(link.connected && !link.caps.isEmpty && !link.has(43) ? "需手机端处理" : "未读取").font(.caption).foregroundStyle(.secondary)
                    } else if !link.has(47) {
                        Toggle("空间音频",isOn:Binding(get:{link.space == 1},set:{link.setSpace($0 ? 1 : 0)})).labelsHidden().toggleStyle(.switch)
                    }
                }
                if link.has(47) && link.has(43) {
                    Picker("空间音频",selection:Binding(get:{Int(link.space ?? 255)},set:{link.setSpace(UInt8($0))})) {
                        Text("关闭").tag(0); Text("固定").tag(1); Text("头部跟踪").tag(2)
                    }.labelsHidden().pickerStyle(.segmented).disabled(link.space == nil)
                }
                HStack {
                    Label("游戏模式",systemImage:"gamecontroller").font(.headline)
                    Spacer()
                    if link.game == nil { Text("未读取").font(.caption).foregroundStyle(.secondary) }
                    Toggle("游戏模式",isOn:Binding(get:{link.game == 1},set:{link.setGame($0 ? 1 : 0)}))
                        .labelsHidden().toggleStyle(.switch).disabled(link.game == nil)
                }
            }.disabled(busy)
            if let note = model.loginError ?? link.noiseNotice ?? link.lastError {
                Text(note).font(.caption).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            } else if model.loginStatus == .requiresApproval {
                Button("在系统登录项中允许 EncoBar 启动…") { SMAppService.openSystemSettingsLoginItems() }
                    .font(.caption).buttonStyle(.link)
            } else if !link.connected {
                Text(model.denied ? "请在隐私与安全性中允许 EncoBar 使用蓝牙。" : "请在系统蓝牙设置中连接 OPPO Enco X3。").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            Button { model.openDevice() } label: {
                HStack {
                    Image(systemName:"gearshape")
                    Text("耳机设置…")
                    Spacer()
                    Image(systemName:"arrow.up.forward").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.secondary)
        }.padding(17).frame(width:348).tint(jade)
    }
}
