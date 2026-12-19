import AppKit
import SwiftUI
import LabCore

private func norHex(_ n: Int) -> String { String(format: "0x%06X", n) }
private func byteHex(_ n: UInt8) -> String { String(format: "%02X", n) }

struct NORWindow: View {
    @ObservedObject var model: LabModel
    @StudioState private var snapshot: StorageSnapshot?
    @StudioState private var baseline: Data?
    @StudioState private var diff: NORPageDiff?
    @StudioState private var last: NORProgram?
    @StudioState private var erase: NORErase?
    @StudioState private var verification: NORVerification?
    @StudioState private var showingWrite = false
    @StudioState private var selection = 0
    @StudioState private var address = "000000"
    @StudioState private var error = ""
    @StudioState private var fileResult: FlashComparison?
    @StudioState private var fileName = ""
    @StudioState private var changes: [NORChange] = []
    @StudioState private var comparingRAM = false
    @StudioState private var history = false
    @StudioState private var exporting = false
    @StudioState private var planning = false
    @StudioState private var timing: TimingSelection?
    @StudioState private var pending = false
    @StudioState private var transactions: [NORTransaction] = []
    @StudioState private var refreshed: Date?
    private var base: Int { selection & ~255 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            toolbar
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            if let message = model.errorText {
                HStack {
                    Text(message).foregroundStyle(.red)
                    Button("关闭") { model.dismissError() }
                }
            }
            if let snapshot {
                HSplitView {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            navigation
                            if let result = fileResult { resultCard(result) }
                            if let erase {
                                EraseCard(info: erase, verification: verification, selection: selection, capacity: model.norModel.capacityBytes, jump: jump)
                            }
                            comparison
                            if showingWrite, let last {
                                NORGrid(base: last.base, current: last.after, old: last.before, selection: selection, select: select)
                            } else {
                                let range = base..<(base+256)
                                NORGrid(base: base, current: snapshot.bytes.subdata(in: range),
                                        old: baseline?.subdata(in: range), selection: selection, select: select)
                            }
                        }.padding(.trailing, 12)
                    }.frame(minWidth: 660, idealWidth: 710)
                    NORLog(transactions: transactions, image: snapshot.bytes, jump: jump,
                           inspect: { timing = model.instruments.spiTiming($0) })
                        .id(refreshed).padding(.leading, 12).frame(minWidth: 330, maxWidth: 590)
                }
            } else {
                ContentUnavailableView("等待 \(model.norModel.title) 快照", systemImage: "memorychip",
                    description: Text("选择「打开实验」并载入固件，运行后点击「暂停并刷新」。也可在板载电路中导入 \(model.norModel.capacityMB) MiB 镜像。"))
            }
        }
        .padding(18).background { StudioBackdrop() }
        .sheet(isPresented: $comparingRAM) {
            RAMCompareSheet(flashText: address, bulk: model.notes == Example.bulk.rawValue, norModel: model.norModel, received: model.received, cached: model.serial.map(\.count), submit: compareRAM)
        }
        .sheet(isPresented: $history) { FlashHistory(changes: changes, jump: jump) }
        .sheet(isPresented: $planning) { NORPlanSheet(start: selection, norModel: model.norModel, jump: jump) }
        .sheet(item: $timing) { SPITimingSheet(item: $0) }
        .onAppear { request() }
        .onChange(of: model.mediaRevision) { _, _ in request() }
        .onChange(of: model.norModel) { _, _ in
            selection = 0
            address = "000000"
            baseline = nil
            snapshot = nil
            diff = nil
            last = nil
            erase = nil
            fileResult = nil
            transactions = []
            request()
        }
        .onChange(of: model.state) { _, state in
            if state == .running || state == .loading { fileResult = nil; comparingRAM = false }
            if state == .loading {
                changes = []
                transactions = []; last = nil; erase = nil; showingWrite = false
            }
            if state != .running && state != .loading { request() }
        }
        .onChange(of: model.busy) { _, busy in if !busy && pending { request() } }
    }

    private var toolbar: some View {
        HStack(spacing: 12) {
            Label(model.norModel.title, systemImage: "memorychip").font(.headline)
            if !model.available {
                Picker("型号", selection: $model.norModel) {
                    ForEach(NORFlashModel.allCases) { item in
                        Text("\(item.title) (\(item.capacityMB)M)").tag(item)
                    }
                }.labelsHidden().fixedSize()
            } else {
                Text("\(model.norModel.capacityMB) MiB · JEDEC \(model.norModel.jedecHex)")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            if let raw = snapshot?.state, let status = NORStatus(raw, capacity: model.norModel.capacityBytes) {
                Text(String(format: "%@  SR1 %02X  SR2 %02X", status.mode, status.sr1, status.sr2))
                    .font(.caption.monospaced())
            }
            if let refreshed { Text(refreshed, style: .time).foregroundStyle(.secondary) }
            Spacer()
            if model.isRunning {
                Text("运行中 · 保留上次快照").foregroundStyle(.secondary)
                Button("暂停并刷新") { model.pause() }.buttonStyle(.glassProminent)
            } else {
                if !model.available {
                    ImageEditButton(model: model, chip: .nor, start: selection, snapshot: snapshot)
                    Menu("打开实验") {
                        Button("30,000 B 写入与 RAM 读回") { model.example(.bulk) }
                        Button("跨页连续读写") { model.example(.cross) }
                        Button("软件 SPI 与扇区擦除") { model.example(.erase) }
                        Button("整页读写与回绕") { model.example(.pages) }
                        Button("写忙与写保护") { model.example(.nor) }
                    }.fixedSize()
                    Button("载入固件") { model.load() }.disabled(model.firmware == nil)
                } else {
                    Button("运行") { model.run() }.buttonStyle(.glassProminent)
                    Button("采集 SPI 15 ms") {
                        guard !model.instruments.busy, !model.instruments.collecting else {
                            error = "请先结束虚拟仪器正在进行的采集。"
                            return
                        }
                        pending = true
                        model.instruments.captureSPI(model)
                    }.help("推进 15 ms 后暂停，采集 PA5、PA7、PA6、PB14 和 SPI1")
                    Menu("推进") {
                        ForEach([1, 5, 15, 20, 50, 250, 500], id: \.self) { ms in
                            Button("运行 \(ms) ms 后暂停") {
                                pending = true
                                model.advanceFirmware(milliseconds: ms)
                            }
                        }
                    }.fixedSize()
                    Button("停止") { model.stop() }
                }
                Button("刷新快照", systemImage: "arrow.clockwise", action: request)
                Button("设为基准") {
                    baseline = snapshot?.bytes
                    diff = nil
                    showingWrite = false
                }.disabled(snapshot == nil)
            }
        }.controlSize(.small).disabled(model.busy).padding(12).studioGlass()
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("十六进制地址", text: $address).frame(width: 108).onSubmit(go)
                Button("跳转", action: go)
                Button("RAM / 串口对比…") { comparingRAM = true }
                    .disabled(!model.available || model.isRunning || model.busy)
                    .help("暂停后读取 SRAM 或 CCM 缓冲区，与同一时刻的 Flash 镜像比较")
                Button("对比文件…", action: compareFile)
                    .help("从输入的十六进制地址开始，逐字节对照当前快照与原始文件")
                    .disabled(model.busy || model.isRunning)
                Button("跨页预览") { planning = true }
                Button("写入历史") { history = true }.disabled(changes.isEmpty)
                Spacer()
                Button("上一页") { jump(base-256) }.disabled(base == 0)
                Button("下一页") { jump(base+256) }.disabled(base+256 >= model.norModel.capacityBytes)
            }
            HStack {
                Picker("块", selection: Binding(get: { selection >> 16 }, set: { jump(($0 << 16) | (selection & 65535)) })) {
                    ForEach(0..<model.norModel.blockCount, id: \.self) { Text(String($0)).tag($0) }
                }
                Picker("块内扇区", selection: Binding(get: { (selection >> 12) & 15 }, set: { jump(($0 << 12) | (selection & ~0xf000)) })) {
                    ForEach(0..<16, id: \.self) { Text(String($0)).tag($0) }
                }
                Picker("扇区内页", selection: Binding(get: { (selection >> 8) & 15 }, set: { jump(($0 << 8) | (selection & ~0xf00)) })) {
                    ForEach(0..<16, id: \.self) { Text(String($0)).tag($0) }
                }
            }
            if model.notes == Example.bulk.rawValue && model.available && !model.isRunning {
                HStack {
                    Text("30,000 B 实验 · 从 0x0000FE 跨 119 页写入，读回 RAM 并发送至 USART1")
                    Spacer()
                    Button("推进 500 ms") {
                        pending = true
                        model.advanceFirmware(milliseconds: 500)
                    }.disabled(model.busy)
                }.foregroundStyle(Studio.accent)
            }
            Text("全片页号 \(base / 256)    \(norHex(base)) – \(norHex(base + 255))    从当前地址到页尾还可写 \(256 - (selection & 255)) B")
                .font(.callout.monospaced())
        }.controlSize(.small)
    }

    private var comparison: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("当前快照与基准") { showingWrite = false }.disabled(!showingWrite)
                Button("最后一次页编程") {
                    if let last { select(last.address); showingWrite = true }
                }.disabled(last == nil || showingWrite)
                Spacer()
                if !showingWrite {
                    Button("上一变化页") { navigateDiff(false) }.disabled(diff?.pages.isEmpty != false)
                    Button("下一变化页") { navigateDiff(true) }.disabled(diff?.pages.isEmpty != false)
                }
            }
            if showingWrite, let last {
                Text("历史快照 · \(norHex(last.address)) 写入 \(last.count) B · 实际变化 \(last.changed.count) B" + (last.wraps ? " · 页内回绕" : ""))
                    .foregroundStyle(last.wraps ? Color.orange : Studio.accent)
                if let result = last.verification {
                    if let first = result.first {
                        Text("写入请求与提交值有 \(result.failures) B 不同，首处 \(norHex(first))。请检查是否需要先擦除。")
                            .foregroundStyle(.orange)
                    } else {
                        Text("提交值与发送数据一致 · \(result.checked) B").foregroundStyle(Studio.accent)
                    }
                } else { Text("发送数据超过一页，未逐字节校验。") }
            } else {
                Text("全片相对基准变化 \(diff?.pages.count ?? 0) 页 · \(diff?.byteCount ?? 0) B    首次快照自动设为基准")
                    .foregroundStyle(.secondary)
            }
        }.controlSize(.small)
    }

    private func navigateDiff(_ forward: Bool) {
        guard let pages = diff?.pages, !pages.isEmpty else { return }
        let page = forward ? pages.first { $0 > base / 256 } ?? pages[0] :
            pages.last { $0 < base / 256 } ?? pages[pages.count-1]
        jump(page*256)
    }

    private func select(_ n: Int) {
        selection = n
        address = norHex(n)
        error = ""
    }
    private func jump(_ n: Int) {
        guard (0..<model.norModel.capacityBytes).contains(n) else { return }
        showingWrite = false
        select(n)
    }
    private func go() {
        guard let n = DebugAddress.parse(address), n < UInt32(model.norModel.capacityBytes) else {
            error = "请输入 0x000000 至 \(model.norModel.maxAddressHex) 的十六进制地址。"; return
        }
        jump(Int(n))
    }

    private func resultCard(_ result: FlashComparison) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(fileName) · Flash \(norHex(result.range.lowerBound)) · \(result.range.count) B")
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button(exporting ? "正在导出…" : "导出差异 CSV…") { export(result) }
                    .disabled(exporting || result.mismatches == 0)
                Button("关闭") { fileResult = nil }
            }
            if let rx = result.serial {
                Text("USART\(rx.uart) · RX 偏移 \(rx.offset) · 差异字节数")
                Text("Flash / RAM  \(result.flashReferenceDifferences)    RAM / RX  \(result.ramSerialDifferences)    Flash / RX  \(result.flashSerialDifferences)").monospaced()
            }
            if let first = result.first, let want = result.expected, let got = result.actual {
                HStack {
                    Text("\(result.mismatches) B 不一致 · 首处 \(norHex(first)) · Flash \(byteHex(got))")
                    if let ram = result.firstRAM {
                        Text(String(format: "RAM 0x%08X · %02X", ram, want))
                    } else { Text("文件 \(byteHex(want))") }
                    if let value = result.serialByte { Text("RX " + byteHex(value)) }
                    Button("定位") { jump(first) }
                }.foregroundStyle(.orange)
            } else {
                Label("逐字节一致", systemImage: "checkmark.circle").foregroundStyle(.green)
            }
        }.controlSize(.small).panelCard()
    }

    private func export(_ result: FlashComparison) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(model.norModel.title)-\(norHex(result.range.lowerBound)).csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                try await Task.detached(priority: .userInitiated) { try result.exportCSV(to: url) }.value
            } catch { self.error = error.localizedDescription }
        }
    }

    private func compareRAM(_ flash: Int, _ ram: UInt32, _ count: Int, _ port: Int, _ offset: Int) {
        comparingRAM = false
        guard model.available, !model.busy, !model.isRunning else {
            error = "请等待当前操作完成，并在暂停时对比 RAM。"
            return
        }
        fileResult = nil
        let serial: SerialReference?
        do {
            serial = port == 0 ? nil : try SerialReference(uart: port, data: model.serial[port-1],
                received: model.received[port-1], offset: offset, count: count)
        } catch { self.error = error.localizedDescription; return }
        let old = baseline
        model.boardAction({ session in
            let (snap, comparison) = try session.compareRAM(flash: flash, ram: ram, count: count, serial: serial)
            let delta = old.flatMap { NORPageDiff(baseline: $0, current: snap.bytes) }
            let info = try session.norErase()
            return (snap, try session.lastNORProgram(), delta, info, info?.verify(snap.bytes), try session.norChanges(), comparison)
        }) { result in
            update(result.0, result.1, result.2, result.3, result.4)
            changes = result.5
            fileName = String(format: "RAM 0x%08X", ram)
            fileResult = result.6
            jump(result.6.first ?? flash)
        }
    }

    private func compareFile() {
        fileResult = nil
        guard let snapshot, let n = DebugAddress.parse(address), n < UInt32(model.norModel.capacityBytes) else {
            error = "请输入 0x000000 至 \(model.norModel.maxAddressHex) 的十六进制起始地址。"
            return
        }
        let panel = NSOpenPanel()
        panel.message = "选择原始 TXT 或 BIN，逐字节核对当前快照。换行符也参与对比。"
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw LabFailure("请选择普通文件。")
            }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount: model.norModel.capacityBytes + 1) ?? Data()
            let result = try FlashComparison(image: snapshot.bytes, address: Int(n), file: data)
            jump(Int(n))
            fileName = url.lastPathComponent
            fileResult = result
        } catch { self.error = error.localizedDescription }
    }

    private func request() {
        pending = model.busy
        guard !pending, !model.isRunning else { return }
        error = ""
        fileResult = nil
        let old = baseline
        let chipModel = model.norModel
        if model.available {
            model.boardAction({ session in
                let snap = try session.storageSnapshot(.nor)
                let info = try session.norErase()
                let delta = old.flatMap { NORPageDiff(baseline: $0, current: snap.bytes) }
                return (snap, try session.lastNORProgram(), delta, info, info?.verify(snap.bytes), try session.norChanges())
            }) { result in
                update(result.0, result.1, result.2, result.3, result.4)
                changes = result.5
            }
        } else {
            changes = []
            let url = MediaChip.nor.imageURL(in: model.mediaFolder, norModel: chipModel)
            guard FileManager.default.fileExists(atPath: url.path) else { snapshot = nil; return }
            do {
                let data = try MediaChip.nor.readImage(url, norModel: chipModel)
                update(StorageSnapshot(bytes: data), nil, old.flatMap { NORPageDiff(baseline: $0, current: data) })
            } catch { self.error = error.localizedDescription }
        }
    }

    private func update(_ snap: StorageSnapshot, _ program: NORProgram?, _ difference: NORPageDiff?,
                        _ info: NORErase? = nil, _ verified: NORVerification? = nil) {
        erase = info
        verification = verified
        if baseline == nil { baseline = snap.bytes }
        snapshot = snap
        last = program
        diff = difference
        transactions = snap.events.compactMap { NORTransaction($0, norModel: model.norModel) }
        showingWrite = false
        refreshed = Date()
    }
}

private struct NORGrid: View {
    let base: Int
    let current: Data
    let old: Data?
    let selection: Int
    let select: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                Text("地址").frame(width: 62, alignment: .leading)
                ForEach(0..<16, id: \.self) { n in Text(String(format: "%02X", n)).frame(width: 23) }
                Text("ASCII")
            }.foregroundStyle(.secondary)
            ForEach(0..<16, id: \.self) { row in
                HStack(spacing: 3) {
                    Text(String(format: "%06X",base+row*16)).frame(width: 62, alignment: .leading)
                    ForEach(0..<16, id: \.self) { col in cell(row*16+col) }
                    Text(ascii(row)).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Divider()
            detail
        }.font(.system(size: 12, design: .monospaced)).panelCard()
    }

    private func cell(_ i: Int) -> some View {
        let changed = old != nil && old?[i] != current[i]
        return Button { select(base+i) } label: {
            Text(byteHex(current[i])).frame(width: 23, height: 20)
                .foregroundStyle(changed ? Color.orange : Color.primary)
                .background(selection == base+i ? Studio.accent.opacity(0.35) :
                                changed ? Color.orange.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 4))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(norHex(base+i))
    }

    private func ascii(_ row: Int) -> String {
        String(current[(row*16)..<(row*16+16)].map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "." })
    }

    private var detail: some View {
        let i = selection - base
        let value = current[i]
        let first = old?[i] ?? value
        let bits = String(value, radix: 2)
        let changes = current.indices.filter { current[$0] != old?[$0] }.count
        return VStack(alignment: .leading, spacing: 5) {
            Text("\(norHex(selection))    \(byteHex(first)) → \(byteHex(value))    十进制 \(value)    二进制 " + String(repeating:"0", count: 8-bits.count) + bits)
            Text("本页变化 \(changes) B · 橙色为差异，点击字节查看详情").foregroundStyle(.secondary)
        }.textSelection(.enabled)
    }
}

private struct NORLog: View {
    let transactions: [NORTransaction]
    let image: Data
    let jump: (Int) -> Void
    let inspect: (NORTransaction) -> Void
    @StudioState private var filter = 0
    @StudioState private var expanded: Int?
    @StudioState private var scrollToken = 0
    @StudioState private var target = 0
    private var issues: [Int] { transactions.indices.filter { transactions[$0].diagnosis != nil } }

    private var indices: [Int] {
        transactions.indices.filter { i in
            let t = transactions[i]
            switch filter {
            case 1: return t.isTransfer
            case 2: return t.diagnosis != nil
            case 3: return t.eraseRange != nil
            default: return true
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("SPI 事务 · \(indices.count)").font(.headline)
                Spacer()
                Button("定位异常 · \(issues.count)") {
                    let next = issues.first { $0 > (expanded ?? -1) } ?? issues.first
                    guard let next else { return }
                    filter = 0
                    expanded = next
                    if let address = transactions[next].address { jump(address) }
                    target = next
                    scrollToken += 1
                }.disabled(issues.isEmpty).controlSize(.small)
            }
            Picker("筛选", selection: $filter) {
                Text("全部").tag(0)
                Text("读写").tag(1)
                Text("擦除").tag(3)
                Text("诊断").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            Text("最近 32 笔 · 读数据最多 512 B，写数据最多 256 B").font(.caption).foregroundStyle(.secondary)
            if indices.isEmpty {
                Text(transactions.isEmpty ? "运行固件后暂停并刷新。停机镜像不含事务。" : "没有符合条件的事务。")
                    .foregroundStyle(.secondary)
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(indices, id: \.self) { index in
                            entry(index).id(index)
                        }
                    }
                }.onChange(of: scrollToken) { _, _ in reader.scrollTo(target, anchor: .top) }
            }
        }
    }

    private func entry(_ index: Int) -> some View {
        let t = transactions[index]
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(t.title).bold()
                Text(t.gpioMode.map { "GPIO · 模式 \($0)" } ?? "SPI1").font(.caption).foregroundStyle(Studio.accent)
                Spacer()
                Text("\(t.timestamp) ns").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                if let address = t.address {
                    Button(norHex(address)) { jump(address) }.buttonStyle(.link)
                }
                if t.isTransfer { Text("数据 \(t.payloadCount) B") }
                Spacer()
                Button("逐位时序") { inspect(t) }
                Button(expanded == index ? "收起" : "详情") { expanded = expanded == index ? nil : index }
            }.controlSize(.small)
            if let span = t.eraseRange {
                Text("目标 " + norHex(span.lowerBound) + " – " + norHex(span.upperBound-1)).font(.caption.monospaced())
            }
            if let diagnosis = t.diagnosis {
                Text(diagnosis).font(.callout).foregroundStyle(t.rejected ? Color.red : Color.orange)
            } else if t.result == "ACCEPT" {
                Text("已受理 · 完成时间取决于 BUSY").font(.caption).foregroundStyle(.secondary)
            }
            if expanded == index {
                transactionDetails(t)
            }
        }.panelCard()
    }

    private func transactionDetails(_ t: NORTransaction) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("总线 \(t.length) B" + (t.opcode == 11 ? " · 含 1 B 空时钟" : ""))
            Text("TX " + t.tx.prefix(12).map(byteHex).joined(separator: " ") + (t.length > 12 ? " …" : ""))
            Text("RX " + t.rx.prefix(12).map(byteHex).joined(separator: " ") + (t.length > 12 ? " …" : ""))
            if let report = t.verifyRead(image) {
                if let first = report.first {
                    Text("与当前镜像有 \(report.failures) B 不同，首处 \(norHex(first))。读后写入或擦除也会造成差异。")
                        .foregroundStyle(.orange)
                } else {
                    Text("读回与当前镜像一致 · \(report.checked) B").foregroundStyle(Studio.accent)
                }
            }
            if t.opcode == 5 && t.rx.count > 1 && !t.rejected {
                let sr = t.rx[1]
                Text("首个 SR1 · BUSY \(sr & 1)   WEL \((sr >> 1) & 1)")
            }
            if !t.payload.isEmpty {
                Text(t.opcode == 2 ? "发送数据 MOSI" : "返回数据 MISO").foregroundStyle(Studio.accent)
                Text(dump(t.payload))
                if t.payload.count < t.payloadCount { Text("仅展示前 \(t.payload.count) B") }
                Button("复制数据 HEX") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(t.payload.map(byteHex).joined(separator: " "), forType: .string)
                }.controlSize(.small)
            }
        }.font(.caption.monospaced()).textSelection(.enabled)
    }

    private func dump(_ data: Data) -> String {
        stride(from: 0, to: data.count, by: 8).map { i in
            String(format: "+%02X  ", i) + data[i..<min(i+8, data.count)].map(byteHex).joined(separator: " ")
        }.joined(separator: "\n")
    }
}

extension NORWindow {
    @MainActor static func checkRendering() -> Bool {
        let data = Data((0..<256).map { UInt8($0) })
        let grid = NORGrid(base: 0, current: data, old: Data(repeating: 255, count: 256),
                           selection: 255, select: { _ in })
        guard let tx = NORTransaction("500:020001FEAABBCCDD FFFFFFFFFFFFFFFF 8 ACCEPT WRAP") else { return false }
        let view = HStack {
            grid.frame(width: 645)
            NORLog(transactions: [tx], image: data, jump: { _ in }, inspect: { _ in }).frame(width: 380)
        }.frame(height: 640)
        let sheet = SPITimingSheet(item: TimingSelection(record: tx, capture: nil))
        guard let change = NORChange("2200000 PROGRAM 254 2 2") else { return false }
        let history = FlashHistory(changes: [change], jump: { _ in })
        let ram = RAMCompareSheet(flashText: "0xFE", bulk: true, received: [30000,0], cached: [30000,0], submit: { _,_,_,_,_ in })
        return ImageRenderer(content: view).cgImage != nil && ImageRenderer(content: sheet).cgImage != nil
            && ImageRenderer(content: history).cgImage != nil && ImageRenderer(content: ram).cgImage != nil
    }
}

private struct EraseCard: View {
    let info: NORErase
    let verification: NORVerification?
    let selection: Int
    let capacity: Int
    let jump: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(info.busy ? "正在擦除 · BUSY" : "最近一次擦除已完成",
                      systemImage: info.busy ? "clock" : "checkmark.circle")
                    .foregroundStyle(info.busy ? Color.orange : Studio.accent)
                Spacer()
                Text("\(byteHex(info.opcode))h · \(info.range.count / 1024) KiB · 虚拟耗时 \(info.durationUS / 1000) ms")
            }
            HStack {
                if info.range.count != capacity {
                    Button("指令地址 " + norHex(info.address)) { jump(info.address) }
                }
                Spacer()
                Button(norHex(info.range.lowerBound)) { jump(info.range.lowerBound) }
                Text("至")
                Button(norHex(info.range.upperBound-1)) { jump(info.range.upperBound-1) }
            }.buttonStyle(.link)
            HStack(spacing: 3) {
                ForEach(0..<16, id: \.self) { i in
                    let n = info.range.count / 16
                    let first = info.range.lowerBound + n*i
                    let selected = (first..<(first+n)).contains(selection)
                    Button { jump(first) } label: {
                        Text(String(i)).font(.caption.monospaced())
                            .frame(maxWidth: .infinity, minHeight: 22)
                            .background(Studio.accent.opacity(selected ? 0.45 : 0.12), in: RoundedRectangle(cornerRadius: 4))
                    }.buttonStyle(.plain).help(norHex(first) + " – " + norHex(first+n-1))
                }
            }
            Text("每格 \(info.range.count / 16) B · 点击查看对应区域").foregroundStyle(.secondary)
            if let changed = info.changed, let verification {
                if let first = verification.first {
                    Button("已擦除后，当前有 \(verification.failures) B 非 FF · 首处 \(norHex(first))") { jump(first) }
                        .buttonStyle(.link)
                } else {
                    Text("擦除时改变 \(changed) B · 当前 \(verification.checked) B 全部为 FF").foregroundStyle(Studio.accent)
                }
            } else {
                Text("等待写忙结束，镜像仍保留擦除前的数据。").foregroundStyle(.orange)
            }
        }.font(.callout).panelCard()
    }
}
