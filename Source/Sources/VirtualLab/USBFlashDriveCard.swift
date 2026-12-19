import LabCore
import SwiftUI

struct USBFlashDriveFields: View {
    @Binding var config: USBFlashDriveConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("U 盘容量与文件系统", selection: $config.capacity) {
                ForEach(USBFlashDriveCapacity.allCases) { item in
                    Text(item.pickerTitle).tag(item)
                }
            }
            Text("接口 J7 · OTG_FS (PA11 D- / PA12 D+) · USB Host Mass Storage Class (BOT / SCSI)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
            HStack {
                TextField("卷标", text: $config.volumeLabel)
                TextField("厂商", text: $config.vendor)
                TextField("产品型号", text: $config.product)
            }
            HStack {
                Text("VID/PID \(config.vidPidText)").font(.caption.monospaced())
                Spacer()
                TextField("序列号", text: $config.serialNumber).frame(width: 140)
            }
            Toggle("仿真启动时插入 U 盘", isOn: $config.initialAttached)
            Toggle("插入后自动完成 USB Host 枚举", isOn: $config.autoEnumerate)
            Toggle("开启硬件写保护（SCSI WRITE 拒绝）", isOn: $config.writeProtect)
        }
    }
}

struct USBFlashDriveCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: USBFlashDriveSnapshot?
    @StudioState private var fatReport: FatFsReport?
    @StudioState private var lastProbeText: String = ""

    private var config: USBFlashDriveConfiguration {
        module.usbFlashDrive ?? USBFlashDriveConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(config.capacity.pickerTitle)
                    .font(.caption.bold().monospaced())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Studio.accent.opacity(0.14), in: Capsule())
                Text(config.vidPidText)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                Spacer()
                if let snap = snapshot {
                    Text(snap.hostState.title)
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background((snap.hostState == .mscReady ? Color.green : Color.orange).opacity(0.16), in: Capsule())
                        .foregroundStyle(snap.hostState == .mscReady ? .green : .orange)
                    if snap.writeProtect {
                        Text("写保护")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.orange.opacity(0.18), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                }
            }

            if let snap = snapshot {
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("USB Host 地址/配置").font(.caption2).foregroundStyle(.secondary)
                        Text("ADDR \(snap.usbAddress) · CFG \(snap.configurationValue) · 枚举 \(snap.enumerationCount) 次")
                            .font(.caption.monospacedDigit())
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("扇区读写").font(.caption2).foregroundStyle(.secondary)
                        Text("读 \(snap.readSectors) · 写 \(snap.writeSectors) · 失败 \(snap.cswFailed)")
                            .font(.caption.monospacedDigit())
                    }
                }
                Text("最近 SCSI：\(snap.lastOpcodeText) · LBA \(snap.lastLBA) · \(snap.senseText)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            } else {
                Text("启动仿真后可实时控制 U 盘热插拔、USB Host 枚举、SCSI BOT 探针测试与 FatFs 文件系统校验。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let rep = fatReport {
                Text("FatFs：\(rep.summaryLine)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(rep.isValid ? .green : .red)
            }
            if !lastProbeText.isEmpty {
                Text(lastProbeText)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Toggle("已插入", isOn: Binding(
                    get: { snapshot?.attached ?? config.initialAttached },
                    set: { val in model.boardAction({ try $0.usbFlashDriveSetAttached(module.id, attached: val) }) { refresh() } }
                ))
                Toggle("写保护", isOn: Binding(
                    get: { snapshot?.writeProtect ?? config.writeProtect },
                    set: { val in model.boardAction({ try $0.usbFlashDriveSetWriteProtect(module.id, enabled: val) }) { refresh() } }
                ))
            }
            .font(.caption)
            .disabled(!model.available || model.busy)

            HStack(spacing: 6) {
                Button("USB Host 枚举") {
                    model.boardAction({ try $0.usbFlashDriveEnumerate(module.id) }) { snap in
                        snapshot = snap
                        lastProbeText = "枚举完成：ADDR=\(snap.usbAddress) CFG=\(snap.configurationValue) 状态=\(snap.hostState.title)"
                    }
                }
                Button("SCSI 探针") { runSCSIProbe() }
                Button("写入测试文件") {
                    let payload = Data("STM32F407 USB Host MSC FatFs Test\r\n".utf8)
                    model.boardAction({ try $0.usbFlashDriveWriteTestFile(module.id, name: "USBTEST.TXT", content: payload) }) { rep in
                        fatReport = rep
                        lastProbeText = "已写入 USBTEST.TXT (\(payload.count) B)"
                        refresh()
                    }
                }
                Spacer()
                Button("刷新") { refresh() }
                Button("复位") {
                    model.boardAction({ try $0.usbFlashDriveReset(module.id) }) { refresh() }
                }
            }
            .controlSize(.small)
            .disabled(!model.available || model.busy)
        }
        .onChange(of: model.available) { _, on in
            if on { refresh() } else { snapshot = nil; fatReport = nil; lastProbeText = "" }
        }
    }

    private func refresh() {
        model.boardAction({ session -> (USBFlashDriveSnapshot, FatFsReport) in
            let snap = try session.usbFlashDriveSnapshot(module.id)
            let rep = try session.usbFlashDriveInspectFatFs(module.id)
            return (snap, rep)
        }) { result in
            snapshot = result.0
            fatReport = result.1
        }
    }

    private func runSCSIProbe() {
        model.boardAction({ session -> (USBFlashDriveSnapshot, String) in
            let inqCBW = try USBMSCBOT.inquiryCBW(tag: 101)
            let inqRes = try session.usbFlashDriveSubmitCBW(module.id, cbw: inqCBW)
            let inq = try USBMSCBOT.parseInquiry(inqRes.dataIn)
            let capCBW = try USBMSCBOT.readCapacity10CBW(tag: 102)
            let capRes = try session.usbFlashDriveSubmitCBW(module.id, cbw: capCBW)
            let cap = try USBMSCBOT.parseReadCapacity10(capRes.dataIn)
            let snap = try session.usbFlashDriveSnapshot(module.id)
            let msg = "INQUIRY: \(inq.vendor) \(inq.product) v\(inq.revision) · \(cap.totalBlocks) 扇区 × \(cap.blockSize) B"
            return (snap, msg)
        }) { result in
            snapshot = result.0
            lastProbeText = result.1
        }
    }
}
