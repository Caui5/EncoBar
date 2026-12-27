import SwiftUI
import AppKit
import ServiceManagement

// Official OPPO Enco X3 product images, bundled for offline display.
struct ProductPhoto: View {
    let black: Bool
    var body: some View {
        if let image = NSImage(named: black ? "black" : "white") {
            Image(nsImage:image).resizable().interpolation(.high).scaledToFit()
                .accessibilityLabel(black ? "OPPO Enco X3 雅黑" : "OPPO Enco X3 米白")
        } else {
            Image(systemName:"earbuds").resizable().scaledToFit().foregroundStyle(.secondary)
        }
    }
}

struct ChoiceRow: View {
    let labels: [String]
    let icons: [String]
    let selected: Int?
    let choose: (Int)->Void
    var body: some View {
        HStack(spacing:6) {
            ForEach(labels.indices,id:\.self) { i in
                let on = selected == i
                Button { choose(i) } label: {
                    VStack(spacing:6) {
                        Image(systemName:icons[i]).font(.system(size:21,weight:.medium)).frame(height:26)
                        Text(labels[i]).font(.system(size:12,weight:.medium))
                    }.foregroundStyle(on ? Color.white : .primary)
                        .frame(maxWidth:.infinity).padding(.vertical,9)
                        .background(on ? Color.accentColor : Color.secondary.opacity(0.075),in:.rect(cornerRadius:12))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel(labels[i]).accessibilityValue(on ? "已选择" : "未选择")
            }
        }
    }
}

struct DeviceSettings: View {
    @ObservedObject var model: Model
    @AppStorage("autoShow") var autoShow = false
    var link:BudsLink { model.link }
    var busy:Bool { !link.connected || link.pending != nil }
    var anc:Bool { [1,4,5,6,7].contains(link.mode ?? -1) }
    var noise:Int? { anc ? 1 : link.mode == 8 ? 2 : link.mode == 3 ? 0 : nil }
    func charge(_ key:String,_ name:String) -> some View {
        let info = link.battery[key]
        let value = info?.level ?? -1
        return HStack(spacing:5) {
            Text(name).foregroundStyle(.secondary)
            if info?.charging == true { Image(systemName:"bolt.fill").foregroundStyle(.green) }
            if (0...100).contains(value) {
                Image(systemName:"battery.\(min(100,((value+12)/25)*25))percent").symbolRenderingMode(.palette)
                    .foregroundStyle(value < 20 ? Color.orange : .green,.secondary)
            }
            Text((0...100).contains(value) ? "\(value)%" : "—").monospacedDigit().fontWeight(.medium)
        }.font(.system(size:12)).frame(maxWidth:.infinity)
    }
    var device: some View {
        VStack(spacing:17) {
            VStack(spacing:6) {
                ProductPhoto(black:model.blackFinish).frame(width:132,height:132)
                    .shadow(color:.black.opacity(0.14),radius:7,y:5)
                Text("OPPO Enco X3").font(.system(size:22,weight:.semibold))
                HStack(spacing:5) {
                    Circle().fill(link.connected ? Color.green : .secondary).frame(width:7,height:7)
                    Text(model.title).font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing:0) {
                    charge("L","左耳"); Divider(); charge("R","右耳"); Divider(); charge("Case","充电盒")
                }.frame(maxWidth:430).frame(height:18).padding(.top,6)
            }
            if let message = link.lastError ?? link.noiseNotice {
                Text(message).foregroundStyle(.orange).font(.callout)
            } else if !link.connected {
                Button(model.denied ? "允许 EncoBar 使用蓝牙…" : "在蓝牙设置中连接耳机…") { model.settings() }
            }
            section("噪声控制") {
                ChoiceRow(labels:["关闭","降噪","通透"],icons:["speaker.wave.2","waveform.badge.minus","waveform"],selected:noise) {
                    link.setMode([3,model.lastANC,8][$0])
                }.disabled(busy)
                Divider()
                HStack {
                    Text("降噪强度")
                    Spacer()
                    Picker("降噪强度",selection:Binding(get:{anc ? link.mode ?? 7 : model.lastANC},set:{link.setMode($0)})) {
                        Text("智能").tag(7); Text("轻度").tag(6); Text("中度").tag(5); Text("深度").tag(4)
                    }.labelsHidden().pickerStyle(.segmented).disabled(!anc || busy)
                }
            }
            section("空间音频") {
                if link.has(43) && link.has(47) {
                    ChoiceRow(labels:["关闭","固定","头部跟踪"],icons:["speaker.slash","person.wave.2","person.crop.circle.dashed"],selected:link.space.map(Int.init)) {
                        link.setSpace(UInt8($0))
                    }.disabled(busy || link.space == nil)
                } else {
                    Toggle("空间音频",isOn:Binding(get:{link.space == 1},set:{ link.setSpace($0 ? 1 : 0) })).disabled(busy || link.space == nil)
                    if link.space == nil { Text(link.connected ? "耳机未提供可用的空间音频开关" : "连接后读取空间音频模式").font(.caption).foregroundStyle(.secondary) }
                }
            }
            section("") {
                HStack {
                    Image(systemName:"gamecontroller.fill").foregroundStyle(.tint).font(.title2)
                    VStack(alignment:.leading,spacing:2) {
                        Text("游戏模式")
                        Text(link.game == nil ? "尚未读取耳机状态" : "降低游戏时的音频延迟").foregroundStyle(.secondary).font(.caption)
                    }
                    Spacer()
                    Toggle("游戏模式",isOn:Binding(get:{link.game == 1},set:{ link.setGame($0 ? 1 : 0) })).labelsHidden().disabled(busy || link.game == nil)
                }
            }
        }
    }
    func section<C:View>(_ name:String,@ViewBuilder content:()->C) -> some View {
        VStack(alignment:.leading,spacing:7) {
            if !name.isEmpty { Text(name).font(.headline).padding(.leading,3) }
            VStack(alignment:.leading,spacing:11) { content() }
                .frame(maxWidth:.infinity,alignment:.leading).padding(13)
                .background(.background.opacity(0.72),in:.rect(cornerRadius:16))
                .overlay(RoundedRectangle(cornerRadius:16).stroke(.secondary.opacity(0.14)))
        }
    }
    func setting(_ title:String,isOn:Binding<Bool>) -> some View {
        HStack { Text(title); Spacer(); Toggle(title,isOn:isOn).labelsHidden() }
    }
    func detail(_ name:String,value:String) -> some View {
        HStack { Text(name); Spacer(); Text(value).foregroundStyle(.secondary) }
    }
    var options: some View {
        VStack(spacing:20) {
            section("启动与显示") {
                setting("登录时自动启动",isOn:Binding(get:{ model.loginStatus == .enabled },set:{model.setLogin($0)}))
                if let error = model.loginError { Text(error).foregroundStyle(.orange) }
                if model.loginStatus == .requiresApproval { Button("打开系统登录项设置…") { SMAppService.openSystemSettingsLoginItems() } }
                Divider(); setting("连接时自动展开快捷面板",isOn:$autoShow)
                Divider(); setting("显示菜单栏图标",isOn:$model.iconVisible)
                Divider(); setting("显示图标悬停提示",isOn:$model.showTip).disabled(!model.iconVisible)
            }
            section("键盘快捷键") {
                detail("打开耳机设置",value:model.settingsShortcut ? "⌃ ⌥ ," : "不可用")
                Divider(); detail("展开或收起快捷面板",value:model.panelShortcut ? "⌃ ⌥ E" : "不可用")
                Divider(); detail("切换降噪和通透",value:model.shortcut ? "⌃ ⌥ N" : "不可用")
            }
            section("设备外观") {
                HStack {
                    ProductPhoto(black:model.blackFinish).frame(width:48,height:48)
                    Text("耳机颜色")
                    Spacer()
                    Picker("耳机颜色",selection:$model.blackFinish) {
                        Text("米白").tag(false)
                        Text("雅黑").tag(true)
                    }.labelsHidden().pickerStyle(.segmented)
                }
                Divider(); detail("设备类型",value:"入耳式真无线耳机")
            }
            section("关于") {
                detail("设备名称",value:"OPPO Enco X3")
                Divider(); detail("产品编号",value:link.productID ?? "—")
                Divider(); detail("EncoBar 版本",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—")
            }
            HStack { Spacer(); Button("退出 EncoBar") { NSApp.terminate(nil) } }
        }.padding(.top,12)
    }
    var body: some View {
        VStack(spacing:0) {
            HStack {
                Button { model.settings() } label:{ Label(model.denied ? "蓝牙权限" : "蓝牙设置",systemImage:"gearshape").foregroundStyle(.primary) }
                    .buttonStyle(.glass).frame(width:118,alignment:.leading)
                Spacer()
                Picker("设置页面",selection:$model.general) {
                    Text("耳机").tag(false)
                    Text("通用").tag(true)
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large)
                Spacer()
                Button { link.noiseNotice = nil; model.refresh() } label:{ Image(systemName:"arrow.clockwise") }
                    .buttonStyle(.glass).buttonBorderShape(.circle).help("刷新状态").frame(width:118,alignment:.trailing)
            }.padding(.horizontal,24).padding(.vertical,8)
            ScrollView {
                Group { if model.general { options } else { device } }
                    .padding(.horizontal,26).padding(.bottom,22).frame(maxWidth:680)
                    .frame(maxWidth:.infinity)
            }
        }.toggleStyle(.switch).background(Color(nsColor:.windowBackgroundColor))
    }
}
