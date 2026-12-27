// Adapted from BudsDeck 1f12e8c (MIT, see BudsDeck-LICENSE.txt)
// BudsDeck — menu bar control for OnePlus / OPPO earbuds that speak the
// HeyMelody ("enco link") protocol over Bluetooth Classic RFCOMM.
//
// Frame:  AA <len varint> 00 00 <cmd u16le> <seq u8> <paylen u16le> <payload>
// Reply:  same cmd with bit 15 set; payload[0] is a status byte (00 = ok).
// Verified on OnePlus Buds 3 (2026-10-31): battery 0x0106, noise mode get 0x010C / set 0x0404.
import AppKit
import SwiftUI
import IOBluetooth
import CoreBluetooth
import ServiceManagement
import CoreAudio
import IOKit

// MARK: - Noise modes (bit index in the 0x0404 / 0x010C bitmap)

let modeOff = 3
let modeTransparency = 8
// MARK: - Protocol

enum Cmd: UInt16 {
    case hello = 0x0100, features = 0x010D, spatial = 0x012A
    case featureSet = 0x0403, spatialSet = 0x0422
    case battery = 0x0106, noiseGet = 0x010C, noiseSet = 0x0404
    case wearGet = 0x0109, notify = 0x0204, productGet = 0x0103
}

/// Per-bud status pairs `(idx, flags)…` (idx 1 = L, 2 = R, 3 = case) → in-ear map.
/// In each flags byte, 0x02 set = in an ear (0x01 clear = in the case).
func parseWear(_ pairs: ArraySlice<UInt8>) -> [String: Bool] {
    var out: [String: Bool] = [:], i = pairs.startIndex
    while i + 1 < pairs.endIndex {
        if let n = [1: "L", 2: "R"][Int(pairs[i])] { out[n] = pairs[i + 1] & 0x02 != 0 }
        i += 2
    }
    return out
}

let notWornMessage = "请戴好耳机后再切换降噪模式"
func varint(_ v: Int) -> [UInt8] {
    var v = v, out: [UInt8] = []
    repeat { var b = UInt8(v & 0x7F); v >>= 7; if v > 0 { b |= 0x80 }; out.append(b) } while v > 0
    return out
}

func frame(_ cmd: UInt16, seq: UInt8, _ payload: [UInt8] = []) -> [UInt8] {
    let inner = [UInt8(cmd & 0xFF), UInt8(cmd >> 8), seq,
                 UInt8(payload.count & 0xFF), UInt8(payload.count >> 8)] + payload
    return [0xAA] + varint(2 + inner.count) + [0x00, 0x00] + inner
}

/// Pull whole frames out of `buf`, leaving any partial tail in place.
func takeFrames(_ buf: inout [UInt8]) -> [(cmd: UInt16, seq: UInt8, payload: [UInt8])] {
    var out: [(UInt16, UInt8, [UInt8])] = [], i = 0
    while i < buf.count {
        guard buf[i] == 0xAA else { i += 1; continue }
        var p = i + 1, shift = 0, done = false
        while p < buf.count { let b = buf[p]; shift += 7; p += 1; if b & 0x80 == 0 { done = true; break } }
        guard done, p + 7 <= buf.count else { break }
        guard buf[p] == 0, buf[p + 1] == 0 else { i += 1; continue }
        let cmd = UInt16(buf[p + 2]) | UInt16(buf[p + 3]) << 8
        let len = Int(buf[p + 5]) | Int(buf[p + 6]) << 8
        let end = p + 7 + len
        guard end <= buf.count else { break }
        out.append((cmd, buf[p + 4], Array(buf[(p + 7)..<end])))
        i = end
    }
    buf.removeFirst(min(i, buf.count))
    return out
}

/// Answers to requests the buds send on connect, as HeyMelody gives them (QuickBuds docs, section 11).
/// Nord Buds 3 Pro asks for the time (0x0500) and resets the link 3–5 s after every connect when
/// nobody answers (QuickBuds issue #2, packet capture); BudsDeck answered nothing before 0.4.0.
/// Buds 3 never asks (tested 2026-12-11), which is why it was unaffected.
func replyPayload(to cmd: UInt16, now: Date = Date()) -> [UInt8]? {
    switch cmd {
    case 0x0500:   // time: status, Unix seconds u32 LE
        let t = UInt32(truncatingIfNeeded: Int(now.timeIntervalSince1970))
        return [0, UInt8(t & 0xFF), UInt8(t >> 8 & 0xFF), UInt8(t >> 16 & 0xFF), UInt8(t >> 24)]
    case 0x050C: return [0, 1, 0]   // foreground app on the buds' list: no
    case 0x051C: return [0, 0, 0]   // app capabilities: fast discovery off
    case 0x051D: return [1]         // phone spatial mode: none
    default: return nil
    }
}

func bitmap(_ bit: Int) -> [UInt8] { let v = 1 << bit; return [UInt8(v & 0xFF), UInt8(v >> 8)] }

// MARK: - Link to the buds

/// The same control protocol over GATT, on the classic connection macOS already has open.
/// Fallback for buds whose RFCOMM channel never answers: the buds take a single RFCOMM control
/// connection (a phone app may hold it), while GATT answered in 0.1 s on Buds 3 even with
/// Adapted from BudsDeck 1f12e8c (MIT, see BudsDeck-LICENSE.txt)
// BudsDeck holding RFCOMM (tested 2026-12-11). Frames are identical: commands go to `0100079A`,
/// replies and pushes arrive on `0200079A`.
final class GATTLink: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let service = CBUUID(string: "0000079A-D102-11E1-9B23-00025B00A5A5")
    static let writeID = CBUUID(string: "0100079A-D102-11E1-9B23-00025B00A5A5")
    static let notifyID = CBUUID(string: "0200079A-D102-11E1-9B23-00025B00A5A5")
    var onData: ([UInt8]) -> Void = { _ in }
    /// Once per open: true when ready to write, false when it failed or closed.
    var onState: (Bool) -> Void = { _ in }
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?
    private var writer: CBCharacteristic?
    private var pending: [Data] = []
    private var name: String?
    /// Why the last open failed, for diagnostics ("no_service", "ambiguous", "error").
    private(set) var failure: String?
    var isOpen: Bool { writer != nil && peripheral?.state == .connected }

    func open(named: String) {
        close(); name = named; failure = nil
        if let central, central.state == .poweredOn { attach(central) }
        else if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
    }

    func write(_ frame: [UInt8]) { pending.append(Data(frame)); flush() }

    /// Drops this app's GATT link only; the audio connection stays up. Never calls onState.
    func close() {
        if let peripheral { peripheral.delegate = nil; central?.cancelPeripheralConnection(peripheral) }
        peripheral = nil; writer = nil; pending.removeAll(); name = nil
    }

    private func fail(_ why: String) {
        guard name != nil else { return }
        failure = why; close(); onState(false)
    }

    private func attach(_ central: CBCentralManager) {
        // CoreBluetooth hides the address, so only an unambiguous name match is safe.
        let found = central.retrieveConnectedPeripherals(withServices: [Self.service]).filter { $0.name == name }
        guard found.count == 1, let p = found.first else { return fail(found.isEmpty ? "no_service" : "ambiguous") }
        peripheral = p; p.delegate = self
        central.connect(p)
    }

    private func flush() {
        guard let peripheral, let writer else { return }
        while !pending.isEmpty, peripheral.canSendWriteWithoutResponse {
            peripheral.writeValue(pending.removeFirst(), for: writer, type: .withoutResponse)
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        guard name != nil, peripheral == nil else { return }
        if c.state == .poweredOn { attach(c) } else if c.state != .unknown && c.state != .resetting { fail("error") }
    }
    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) { p.discoverServices([Self.service]) }
    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) { fail("error") }
    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        fail("closed")
    }
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        guard let s = p.services?.first(where: { $0.uuid == Self.service }) else { return fail("no_service") }
        p.discoverCharacteristics([Self.writeID, Self.notifyID], for: s)
    }
    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        let chars = s.characteristics ?? []
        guard let w = chars.first(where: { $0.uuid == Self.writeID }),
              let n = chars.first(where: { $0.uuid == Self.notifyID }) else { return fail("no_service") }
        writer = w
        p.setNotifyValue(true, for: n)
    }
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard c.uuid == Self.notifyID else { return }
        if error != nil || !c.isNotifying { return fail("error") }
        onState(true); flush()
    }
    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        if let v = c.value { onData([UInt8](v)) }
    }
    func peripheralIsReady(toSendWriteWithoutResponse p: CBPeripheral) { flush() }
}

final class BudsLink: NSObject, IOBluetoothRFCOMMChannelDelegate {
    static let serviceUUID: IOBluetoothSDPUUID = {
        let hex = "0000079ad10211e19b2300025b00a5a5"
        let bytes = stride(from: 0, to: 32, by: 2).map { i -> UInt8 in
            let s = hex.index(hex.startIndex, offsetBy: i)
            return UInt8(hex[s..<hex.index(s, offsetBy: 2)], radix: 16)!
        }
        return IOBluetoothSDPUUID(bytes: bytes, length: 16)
    }()

    var device: IOBluetoothDevice?
    var channel: IOBluetoothRFCOMMChannel?
    var opening = false          // one open at a time; extra opens never complete and leak
    var ready = false            // false until the buds' on-open burst has passed
    /// Injectable for tests; default finds a connected HeyMelody device.
    var deviceProvider: () -> IOBluetoothDevice? = BudsLink.findConnected
    var seq: UInt8 = 0
    var rx: [UInt8] = []
    var queue: [[UInt8]] = []

    var battery: [String: (level: Int, charging: Bool)] = [:]
    var mode: Int?               // current bit index
    /// Model code the buds report (0x8103), e.g. "063C14" on OnePlus Buds 3. Same for every
    /// unit of a model, so it identifies unknown models without anything personal.
    var productID: String?
    /// Reports why connecting failed (permission, no device, timeout) with diagnostic fields.
    var onFailure: (_ reason: String, _ extra: [String: Any]) -> Void = { _, _ in }
    let gatt = GATTLink()
    /// True while the control link runs over GATT instead of RFCOMM.
    private(set) var viaGATT = false
    /// Forces one transport ("rfcomm" / "gatt"); for `--probe`.
    var forcedTransport: String?
    /// The buds only report the case while docked / lid recently open, so keep the last reading.
    var store = UserDefaults.standard
    /// Keyed per device so a second pair of buds never shows the first pair's case.
    private var caseKey: String { "case-" + (device?.addressString ?? "") }
    /// Per device: the last model code read (diagnostics when a later connect fails) and
    /// "gatt" once RFCOMM timed out but GATT worked, so reconnects skip the 10 s wait.
    private var pidKey: String { "pid-" + (device?.addressString ?? "") }
    private var transportKey: String { "transport-" + (device?.addressString ?? "") }
    var lastCase: (level: Int, charging: Bool, at: Date)? {
        guard let d = store.dictionary(forKey: caseKey), let at = d["at"] as? Date,
              let level = d["level"] as? Int else { return nil }
        return (level, d["charging"] as? Bool ?? false, at)
    }
    var lastError: String?       // connection problems
    var noiseNotice: String?     // why the last noise-mode change didn't happen
    var inEar: [String: Bool] = [:]
    /// nil until the buds have reported wear status. The buds run noise control with one
    /// bud in, so only "no bud in" blocks a mode change.
    var anyWorn: Bool? { inEar.isEmpty ? nil : inEar.values.contains(true) }
    var onChange: () -> Void = {}

    /// Any paired device (connected or not) that advertises the HeyMelody service.
    static func hasPairedCompatible() -> Bool {
        ((IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []).contains { d in
            ((d.services as? [IOBluetoothSDPServiceRecord]) ?? []).contains { $0.matchesUUIDArray([serviceUUID]) }
        }
    }

    /// First paired + connected device that advertises the HeyMelody service.
    static func findConnected() -> IOBluetoothDevice? {
        let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        return paired.first { d in
            d.isConnected() && d.name == "OPPO Enco X3" && ((d.services as? [IOBluetoothSDPServiceRecord]) ?? [])
                .contains { $0.matchesUUIDArray([BudsLink.serviceUUID]) }
        }
    }

    /// Forget everything about the last connection so the panel never shows stale data.
    func resetState() {
        device = nil; channel = nil; opening = false; ready = false
        gatt.close(); viaGATT = false
        queue.removeAll(); rx.removeAll()
        battery = [:]; mode = nil; caps = []; switches = [:]; spatial = nil; pending = nil; inEar = [:]; noiseNotice = nil; productID = nil
    }

    func ensureOpen() {
        if device?.isConnected() == false { resetState() }
        if channel?.isOpen() == true || gatt.isOpen || opening { return }
        ready = false
        guard let dev = deviceProvider() else {
            resetState(); lastError = nil; onChange()  // the header already says "No buds connected"
            // Not a failure if compatible buds are paired but just not connected right now.
            if !BudsLink.hasPairedCompatible() { onFailure("no_compatible_device", [:]) }
            return
        }
        device = dev
        if (forcedTransport ?? store.string(forKey: transportKey)) == "gatt" { return openGATT(afterTimeout: false) }
        let rec = (dev.services as? [IOBluetoothSDPServiceRecord])?
            .first { $0.matchesUUIDArray([BudsLink.serviceUUID]) }
        var chID: BluetoothRFCOMMChannelID = 0
        guard rec?.getRFCOMMChannelID(&chID) == kIOReturnSuccess else {
            lastError = "找不到耳机控制通道"; onChange(); onFailure("no_control_channel", [:]); return
        }
        var ch: IOBluetoothRFCOMMChannel?
        let r = dev.openRFCOMMChannelAsync(&ch, withChannelID: chID, delegate: self)
        guard r == kIOReturnSuccess, let ch else {
            lastError = "无法连接控制通道，请关闭手机欢律后重试"; channel = nil; queue.removeAll(); onChange()
            onFailure("open_failed", [:]); return
        }
        channel = ch; opening = true
        // If the open never completes, give up so the next refresh can retry.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.opening, self.channel === ch else { return }
            ch.close(); self.channel = nil; self.opening = false
            if self.forcedTransport == "rfcomm" { self.queue.removeAll(); self.lastError = "无法连接控制通道，请关闭手机欢律后重试"; self.onChange(); return }
            self.openGATT(afterTimeout: true)   // queued commands wait for whichever link opens
        }
    }

    /// Opens the GATT link. After an RFCOMM timeout, reports the timeout once GATT has an answer.
    private func openGATT(afterTimeout: Bool) {
        guard let name = device?.name else { return }
        opening = true
        let ever = store.string(forKey: pidKey)
        func report(_ gattResult: String) {
            guard afterTimeout else { return }
            var extra: [String: Any] = ["gatt": gattResult, "ever_connected": ever != nil]
            if let ever { extra["product_id"] = ever }
            onFailure("timeout", extra)
        }
        gatt.onData = { [weak self] bytes in self?.receive(bytes) }
        gatt.onState = { [weak self] ok in
            guard let self else { return }
            opening = false
            if ok {
                viaGATT = true; lastError = nil
                if afterTimeout { store.set("gatt", forKey: transportKey) }
                report("ok")
                // Same on-open burst as RFCOMM: give it a second before sending.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    guard let self, viaGATT else { return }
                    ready = true; flush()
                }
            } else {
                let why = gatt.failure ?? "error"
                // GATT was preferred but failed: retry RFCOMM next time. Not on "closed" (buds in the case).
                if why != "closed" && !afterTimeout { store.removeObject(forKey: transportKey) }
                viaGATT = false; ready = false
                if why == "closed" { resetState() } else { lastError = "无法连接控制通道，请关闭手机欢律后重试"; queue.removeAll() }
                report(why)
                if !afterTimeout && why != "closed" { onFailure("gatt_failed", ["gatt": why]) }
            }
            onChange()
        }
        gatt.open(named: name)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, opening, !gatt.isOpen else { return }
            gatt.close(); opening = false; queue.removeAll()
            store.removeObject(forKey: transportKey)
            lastError = "无法连接控制通道，请关闭手机欢律后重试"; onChange()
            report("timeout")
            if !afterTimeout { onFailure("gatt_failed", ["gatt": "timeout"]) }
        }
    }

    func send(_ cmd: Cmd, _ payload: [UInt8] = []) {
        ensureOpen()
        // No connection and none in progress: drop it. Queueing would replay stale
        // commands (including settings changes) whenever the buds reconnect.
        guard channel != nil || opening || gatt.isOpen else { return }   // GATT has no channel object
        seq = seq &+ 1; if seq == 0 { seq = 1 }
        queue.append(frame(cmd.rawValue, seq: seq, payload))
        flush()
    }

    var caps: [UInt8] = []
    var switches: [UInt8:UInt8] = [:]
    var spatial: UInt8?
    func has(_ i: Int) -> Bool { caps.count > i/8 && caps[i/8] & (1 << (i%8)) != 0 }
    var gameID: UInt8 { has(49) ? 0x28 : 6 }
    var game: UInt8? { switches[gameID] }
    var space: UInt8? { has(43) ? (has(47) ? spatial : switches[0x1B]) : nil }
    var connected: Bool { ready && mode != nil }
    var pending: UUID?
    func refresh() {
        guard pending == nil, queue.isEmpty else { return }
        if caps.isEmpty { send(.hello) }
        guard opening || channel != nil || gatt.isOpen else { return }
        if productID == nil { send(.productGet) }
        send(.noiseGet,[1,1]); send(.battery); send(.wearGet)
        readEffects()
    }
    func readEffects() {
        send(.features,[3,6,0x1B,0x28])
        if has(47) { send(.spatial) }
    }
    func change(_ cmd: Cmd, _ payload: [UInt8], check: @escaping (BudsLink)->Bool) {
        guard connected, pending == nil, device?.isConnected() == true else { return }
        let id = UUID()
        pending = id; noiseNotice = nil
        send(cmd,payload); onChange()
        for delay in [cmd == .noiseSet ? 0.38 : 1.35, 2.1, 3.2] {
            DispatchQueue.main.asyncAfter(deadline:.now()+delay) { [weak self] in
                guard let self, self.pending == id else { return }
                if delay > 3 {
                    self.pending = nil
                    if !check(self) { self.noiseNotice = "耳机未确认更改，请刷新后重试" }
                    self.onChange()
                } else if cmd == .noiseSet { self.send(.noiseGet,[1,1]) }
                else { self.readEffects() }
            }
        }
        confirm = check
    }
    var confirm: (BudsLink)->Bool = { _ in false }
    func setMode(_ bit: Int) {
        guard bit != mode, (3...8).contains(bit) else { return }
        if anyWorn == false { noiseNotice = notWornMessage; onChange(); return }
        change(.noiseSet,[1,1]+bitmap(bit)) { $0.mode == bit }
    }
    func setSpace(_ v: UInt8) {
        guard let old = space, old != v, v <= (has(47) ? 2 : 1) else { return }
        change(has(47) ? .spatialSet : .featureSet, has(47) ? [v] : [0x1B,v]) { $0.space == v }
    }
    func setGame(_ v: UInt8) {
        guard let old = game, old != v, v <= 1 else { return }
        change(.featureSet,[gameID,v]) { $0.game == v }
    }

    private var sending = false
    private func flush() {
        guard ready, !sending, !queue.isEmpty else { return }
        sending = true
        defer { DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { [weak self] in
            self?.sending = false; self?.flush()
        } }
        if viaGATT {
            guard gatt.isOpen else { return }
            if !queue.isEmpty { gatt.write(queue.removeFirst()) }
            return
        }
        guard let ch = channel, ch.isOpen() else { return }
        if !queue.isEmpty {
            var f = queue.removeFirst()
            _ = ch.writeSync(&f, length: UInt16(f.count))
        }
    }

    private func writeNow(_ f: [UInt8]) {
        if viaGATT { gatt.write(f) } else if let ch = channel, ch.isOpen() { var f = f; _ = ch.writeSync(&f, length: UInt16(f.count)) }
    }

    private func receive(_ bytes: [UInt8]) {
        rx += bytes
        for f in takeFrames(&rx) {
            // Answer at once, before the post-open delay: the buds ask within ~0.4 s of connecting.
            if let r = replyPayload(to: f.cmd) { writeNow(frame(f.cmd | 0x8000, seq: f.seq, r)) }
            handle(f.cmd, f.payload)
        }
        onChange()
    }

    // MARK: IOBluetoothRFCOMMChannelDelegate

    func rfcommChannelOpenComplete(_ ch: IOBluetoothRFCOMMChannel!, status: IOReturn) {
        guard ch === channel else { return }   // a superseded/timed-out attempt
        opening = false
        guard status == kIOReturnSuccess else {
            lastError = "无法连接控制通道，请关闭手机欢律后重试"; channel = nil; queue.removeAll(); onChange()
            onFailure("open_failed", [:]); return
        }
        lastError = nil
        // The buds push a host-list notification right after open and drop
        // commands sent during that burst; give it a second.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, self.channel === ch else { return }
            self.ready = true; self.flush()
        }
    }

    func rfcommChannelClosed(_ ch: IOBluetoothRFCOMMChannel!) {
        guard ch === channel else { return }
        resetState(); onChange()   // e.g. buds went into the case; next refresh reconnects
    }

    func rfcommChannelData(_ ch: IOBluetoothRFCOMMChannel!, data ptr: UnsafeMutableRawPointer!, length: Int) {
        guard ch === channel, ptr != nil else { return }
        receive(Array(UnsafeBufferPointer(start: ptr.assumingMemoryBound(to: UInt8.self), count: length)))
    }

    func handle(_ cmd: UInt16, _ p: [UInt8]) {
        defer { if pending != nil && confirm(self) { pending = nil } }
        switch cmd {
        case 0x8100 where p.first == 0:
            caps = Array(p.dropFirst())
            if has(47), device != nil { send(.spatial) }
        case 0x812A where p.count >= 2 && p[0] == 0 && p[1] <= 2:
            spatial = p[1]
        case 0x810D where p.count >= 2 && p[0] == 0 && p.count >= 2+2*Int(p[1]):
            var current: [UInt8:UInt8] = [:]
            for i in 0..<Int(p[1]) where p[3+i*2] <= 1 {
                current[p[2+i*2]] = p[3+i*2]
            }
            switches = current
        case 0x8403,0x8422:
            if p.first != 0 { pending = nil; noiseNotice = "耳机拒绝了更改，请检查双连或音频状态" }
        case Cmd.battery.rawValue | 0x8000 where p.count >= 2 && p[0] == 0:
            let names = [1: "L", 2: "R", 3: "Case"]
            battery = [:]   // drop entries the buds no longer report (e.g. the case)
            var i = 2
            while i + 1 < p.count, i < 2 + Int(p[1]) * 2 {
                if let n = names[Int(p[i])], p[i + 1] != 0xFF { battery[n] = (Int(p[i + 1] & 0x7F), p[i + 1] & 0x80 != 0) }
                i += 2
            }
            if let c = battery["Case"] {
                store.set(["level": c.level, "charging": c.charging, "at": Date()], forKey: caseKey)
            }
        case Cmd.noiseGet.rawValue | 0x8000 where p.count >= 4 && p[0] == 0 && p[2] == 0x01:
            let bits = p[3...].enumerated().reduce(0) { $0 | Int($1.element) << ($1.offset * 8) }
            mode = (0..<16).first { bits & (1 << $0) != 0 }.map { [0:3,2:8,9:8][$0] ?? $0 }
        case Cmd.noiseSet.rawValue | 0x8000:
            // 0x0E = buds refuse while not worn (observed on Buds 3).
            switch p.first {
            case 0?: noiseNotice = nil
            case 0x0E?: pending = nil; noiseNotice = notWornMessage
            case let s?: pending = nil; noiseNotice = "当前模式不可用（代码 \(s)）"
            case nil: break
            }
        case Cmd.wearGet.rawValue | 0x8000 where p.count >= 2 && p[0] == 0:
            applyWear(parseWear(p[2...]))
        case Cmd.notify.rawValue where p.count >= 6 && p[0] == 0x02:
            applyWear(parseWear(p[2...]))   // live wear change: [02, ?, 01, L, 02, R, …]
        case Cmd.productGet.rawValue | 0x8000 where p.count >= 4 && p[0] == 0:
            productID = String(format: "%02X%02X%02X", p[3], p[2], p[1])
            if device != nil { store.set(productID, forKey: pidKey) }
        default: break  // other notifications (e.g. 0x0204 host list) ignored
        }
    }

    private func applyWear(_ w: [String: Bool]) {
        guard !w.isEmpty else { return }
        inEar.merge(w) { $1 }
        if anyWorn == true, noiseNotice == notWornMessage { noiseNotice = nil }
    }
}
