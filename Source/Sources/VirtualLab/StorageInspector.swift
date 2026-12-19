import AppKit
import SwiftUI
import LabCore

struct StorageInspector: View {
    @ObservedObject var model: LabModel
    @Environment(\.openWindow) private var openWindow
    let chip: MediaChip
    @StudioState private var snapshot: StorageSnapshot?
    @StudioState private var baseline: Data?
    @StudioState private var address = "00"
    @StudioState private var pattern = ""
    @StudioState private var selection = 0
    @StudioState private var message = ""
    @StudioState private var showHistory = false
    @StudioState private var refreshPending = false
    @StudioState private var previousQuery = ""
    private var base: Int { selection & ~255 }
    private var chipSize: Int { chip.imageSize(norModel: model.norModel) }
    private var image: URL { chip.imageURL(in: model.mediaFolder, norModel: model.norModel) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if chip == .eeprom {
                Button("打开 AT24C02 页面与 I²C 应答", systemImage: "square.grid.3x3") {
                    openWindow(id: "eeprom-window")
                }.buttonStyle(.glassProminent)
                Picker("7 位地址", selection: $model.eepromAddress) {
                    ForEach(80..<88, id: \.self) { n in Text(String(format: "0x%02X", n)).tag(n) }
                }.disabled(model.available || model.busy)
                Toggle("WP 高电平 · 禁止写入全部 256 B", isOn: $model.eepromWPHigh)
                    .disabled(model.available || model.busy)
                Toggle("GPIO 模拟 I²C 写忙 5 ms", isOn: $model.eepromDelay)
                    .disabled(model.available || model.busy)
                Text("本次应用会话有效。硬件 I²C1 记录事务，不模拟写忙。").font(.caption)
            } else {
                Button("打开 \(model.norModel.title) 页面与 SPI 事务", systemImage: "square.grid.3x3") {
                    openWindow(id: "nor-window")
                }.buttonStyle(.glassProminent)
                Picker("NOR 型号与容量", selection: $model.norModel) {
                    ForEach(NORFlashModel.allCases) { item in
                        Text("\(item.title) · \(item.capacityMB) MiB").tag(item)
                    }
                }.disabled(model.available || model.busy)
                Text("JEDEC \(model.norModel.jedecHex) · \(model.norModel.blockCount) 块 · \(model.norModel.sectorCount) 扇区 · \(model.norModel.pageCount) 页")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                Toggle("/WP 低电平 · 配合 SRP 保护状态寄存器", isOn: $model.norWPLow)
                    .disabled(model.available || model.busy)
            }
            Text("虚拟引脚仅可在停机时调整，重新打开应用后恢复默认。").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("刷新快照", systemImage: "arrow.clockwise", action: refresh).disabled(model.busy)
                Button("设为对比基准") { baseline = snapshot?.bytes; message = "后续刷新将与当前快照对比。" }
                    .disabled(snapshot == nil)
            }
            if let snapshot {
                if chip == .nor, let status = NORStatus(snapshot.state, capacity: model.norModel.capacityBytes) {
                    norPanel(status)
                } else if chip == .eeprom && !snapshot.state.isEmpty {
                    Text("地址指针 0x" + snapshot.state).font(.callout.monospaced())
                }
                Picker("内容", selection: $showHistory) {
                    Text("存储内容").tag(false)
                    Text("通信记录 · \(snapshot.events.count)").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
                if showHistory { history(snapshot) } else { browser(snapshot) }
            } else {
                Text("载入固件或导入镜像后查看数据。").foregroundStyle(.secondary)
            }
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                ImageEditButton(model: model, chip: chip, start: selection, snapshot: snapshot)
                Button("导入镜像…", action: loadImage)
                Button("导出镜像…", action: saveImage).disabled(snapshot == nil)
            }.disabled(model.available || model.busy)
            Text("停机后可导入或导出原始 BIN。导入前自动备份原镜像。").font(.caption).foregroundStyle(.secondary)
        }
        .onAppear { requestRefresh() }
        .onChange(of: model.mediaRevision) { _, _ in requestRefresh() }
        .onChange(of: model.norModel) { _, _ in
            if chip == .nor {
                selection = 0
                address = "00"
                baseline = nil
                snapshot = nil
                requestRefresh()
            }
        }
        .onChange(of: model.available) { _, _ in
            snapshot = nil
            requestRefresh()
        }
        .onChange(of: model.busy) { _, busy in
            if !busy && refreshPending { requestRefresh() }
        }
    }

    private func norPanel(_ status: NORStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(status.mode == "SLEEP" ? "休眠" : status.busy ? "写入中" : "就绪",
                      systemImage: status.busy ? "clock" : "memorychip")
                    .foregroundStyle(status.busy ? Color.orange : Color.primary)
                Spacer()
                Text(String(format: "SR1 %02X   SR2 %02X", status.sr1, status.sr2))
            }
            Text("BUSY \(status.busy ? 1 : 0)   WEL \(status.enabled ? 1 : 0)   BP \(status.bp)   TB \(status.bottom ? 1 : 0)   SEC \(status.sectors ? 1 : 0)   CMP \(status.inverted ? 1 : 0)")
                .font(.caption.monospaced())
            Text("SRP \(status.srp ? 1 : 0)   SRL \(status.srl ? 1 : 0)   QE \(status.qe ? 1 : 0)   /WP \(model.norWPLow ? 0 : 1)")
                .font(.caption.monospaced())
            Text(status.registerLock(wpLow: model.norWPLow)).font(.caption)
            if let region = status.protectedRange {
                Button(String(format: "写保护  0x%06X – 0x%06X", region.lowerBound, region.upperBound)) {
                    showHistory = false
                    select(region.lowerBound)
                }.buttonStyle(.link)
                Label(region.contains(selection) ? "当前地址受保护" : "当前地址未受保护",
                      systemImage: region.contains(selection) ? "lock.fill" : "lock.open")
            } else {
                Text("未设置区域写保护")
            }
        }.font(.callout.monospaced())
    }

    private func browser(_ snap: StorageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("0x")
                TextField("地址", text: $address).frame(width: 84).onSubmit(jump)
                Button("跳转", action: jump)
                Spacer()
                Button("上一页") { select(base - 256) }.disabled(base == 0)
                Button("下一页") { select(base + 256) }.disabled(base + 256 >= chipSize)
            }
            HStack {
                TextField("十六进制字节，如 EF 40 17", text: $pattern).onSubmit(search)
                Button("查找下一个", action: search)
            }
            Text(chip == .nor ? "页 \(selection / 256) · 扇区 \(selection / 4096) · 64 KiB 块 \(selection / 65536)" :
                    "8 字节页 \(selection / 8) · 页内偏移 \(selection % 8)")
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("地址     00 01 02 03 04 05 06 07  08 09 0A 0B 0C 0D 0E 0F   ASCII").foregroundStyle(.secondary)
                    ForEach(0..<16, id: \.self) { row in
                        let start = base + row * 16
                        Text(line(snap.bytes, start))
                    }
                }.font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            }
            Text("蓝底为当前地址，橙色为相对基准变化的字节。").font(.caption)
        }
    }

    private func line(_ data: Data, _ start: Int) -> AttributedString {
        var row = AttributedString(String(format: "%06X   ", start))
        var ascii = ""
        for i in start..<(start + 16) {
            let byte = data[i]
            var part = AttributedString(String(format: "%02X", byte))
            if let baseline, byte != baseline[i] { part.foregroundColor = Color.orange }
            if i == selection { part.backgroundColor = Color.blue.opacity(0.4) }
            row += part
            row += AttributedString(i % 8 == 7 ? "  " : " ")
            ascii.append((32...126).contains(byte) ? Character(UnicodeScalar(byte)) : ".")
        }
        return row + AttributedString(ascii)
    }

    private func history(_ snap: StorageSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("最近 32 条 · 新记录在前 · 每条最多显示前 12 字节").font(.caption)
            if snap.events.isEmpty { Text("尚无通信记录，运行固件后刷新。") }
            ForEach(snap.events.indices, id: \.self) { i in
                Divider()
                Text(StorageSnapshot.describe(snap.events[i], chip: chip)).font(.caption.monospaced()).textSelection(.enabled)
                HStack {
                    if let target = StorageSnapshot.targetAddress(snap.events[i], chip: chip, norModel: model.norModel) {
                        Button(String(format: chip == .nor ? "查看 0x%06X" : "查看 0x%02X", target)) {
                            select(target)
                            showHistory = false
                        }
                    }
                    if chip == .nor {
                        Button("定位 SPI 波形") { locate(snap.events[i]) }
                    }
                }.buttonStyle(.link)
            }
        }
    }

    private func locate(_ event: String) {
        let scope = model.instruments
        guard !scope.collecting, !scope.busy, let shot = scope.frozen, shot.face == .logic,
              let item = StorageSnapshot.spiInterval(event, in: shot.frame) else {
            model.report(LabFailure("未匹配到完整事务。请在逻辑分析仪添加 SPI1 · W25Q64 探针，采集并停止后选择对应记录。"))
            return
        }
        scope.recall(shot)
        scope.inspectFrame(item)
        model.select(.instruments)
    }

    private func select(_ n: Int) {
        selection = n
        address = String(format: "%06X", n)
        message = ""
    }

    private func jump() {
        let raw = address.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let n = Int(raw.hasPrefix("0x") ? String(raw.dropFirst(2)) : raw, radix: 16),
              (0..<chipSize).contains(n) else { message = "地址无效或超出芯片容量。"; return }
        previousQuery = ""
        select(n)
    }

    private func search() {
        do {
            let hit = try snapshot?.find(pattern, after: previousQuery == pattern ? selection : -1)
            previousQuery = pattern
            if let hit { select(hit) } else { message = "整片镜像中未找到匹配数据。" }
        } catch { model.report(error) }
    }

    private func display(_ snap: StorageSnapshot) {
        if baseline == nil { baseline = snap.bytes }
        snapshot = snap
        previousQuery = ""
        message = "快照更新于 " + Date().formatted(date: .omitted, time: .standard)
    }

    private func requestRefresh() {
        refreshPending = model.busy
        if !refreshPending { refresh() }
    }

    private func refresh() {
        if model.available {
            model.boardAction({ try $0.storageSnapshot(chip) }, done: display)
        } else if !model.busy {
            do {
                guard FileManager.default.fileExists(atPath: image.path) else { snapshot = nil; return }
                display(StorageSnapshot(bytes: try chip.readImage(image, norModel: model.norModel)))
            } catch { snapshot = nil; model.report(error) }
        }
    }

    private func loadImage() {
        let panel = NSOpenPanel()
        guard panel.runModal() == .OK, let url = panel.url, !model.available, !model.busy else { return }
        do {
            try chip.importImage(url, into: model.mediaFolder, norModel: model.norModel)
            model.mediaRevision += 1
        } catch { model.report(error) }
    }

    private func saveImage() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = chip.displayName(norModel: model.norModel) + ".bin"
        guard panel.runModal() == .OK, let url = panel.url, !model.available, !model.busy else { return }
        do { try chip.readImage(image, norModel: model.norModel).write(to: url, options: .atomic) }
        catch { model.report(error) }
    }
}
