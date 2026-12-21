import AppKit
import LabCore
import SwiftUI

struct BoardNetworkPane: View {
    @ObservedObject var model: LabModel
    @StudioState private var profile = BoardProfile.xyd407
    @StudioState private var stepPolicy = MultiMCUPeerStepPolicy.freezePeersAndHoldInFlight

    @StudioState private var duration = 25

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Picker("开发板", selection: $profile) {
                    ForEach(BoardProfile.allCases) { Text($0.name).tag($0) }
                }
                Text(profile.summary).font(.caption).foregroundStyle(.secondary)
                Button("添加开发板并选择 AXF / ELF…") { addNode() }
                    .disabled(model.boardNetwork.nodes.count >= 4)
                ForEach(model.boardNetwork.nodes) { node in
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(node.name).font(.headline)
                            Text(node.profile.name + " · " + node.filename).font(.caption)
                            Text("SHA-256 \(String(node.digest.prefix(12))) · 独立断点/内存/复位代次")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("移除") {
                            model.boardNetwork.nodes.removeAll { $0.id == node.id }
                            model.boardNetwork.link = .isolated
                            model.networkReport = ""
                        }
                    }
                }
                if model.boardNetwork.nodes.count >= 2 {
                    Picker("板间连线", selection: $model.boardNetwork.link) {
                        ForEach(availableLinks, id: \.self) { Text($0.title).tag($0) }
                    }
                    if model.boardNetwork.link == .uart1 || model.boardNetwork.link == .uart2 {
                        Picker("UART 时序模式", selection: $model.boardNetwork.uartTimingMode) {
                            ForEach(UARTTimingMode.allCases) { Text($0.title).tag($0) }
                        }
                        Text(model.boardNetwork.uartTimingMode.accuracyNote)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if model.boardNetwork.link == .rs485 {
                        Text("RS485 半双工共享总线：各节点独立维护 DE/RE 方向与站号，记录占用/空闲/响应时间与收发端路径；两路同时驱动或重复地址回复触发显式冲突（不静默串行化）。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if model.boardNetwork.link == .can1 {
                        Text("CAN1 共享总线：共享逐位非破坏性仲裁（与节点顺序无关，失败方自动重试且不递增 TEC），各节点独立拥有邮箱、过滤器与接收 FIFO；被动监听器不提供 ACK，无有效应答节点触发 ACK 错误并在恢复后自动续通。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if model.boardNetwork.link == .i2c1 {
                        Text("I²C1 开漏网络（单主多从）：支持 7-bit 地址应答/无应答、Repeated START、开漏上拉校验、时钟拉伸与重复地址冲突拦截；未支持的从机模式（10-bit/双地址/General Call/SMBus）启动前明确告知。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if model.boardNetwork.link == .spi1 {
                        Text("SPI1 主从网络：独立绑定 SCK/MOSI/MISO 与各从机 CS 及 CPOL/CPHA（Mode 0–3），检测错误片选、模式不匹配与双从机同时选中（MISO 竞争）；未支持的从机模式（16-bit/TI/NSS脉冲/硬件CRC/半双工）启动前明确告知。")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Picker("单节点步进规则", selection: $stepPolicy) {
                        ForEach(MultiMCUPeerStepPolicy.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text(stepPolicy.ruleSummary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    DisclosureGroup("可视化接线（节点/端口/网络 · 撤销/重做）") {
                        VisualWiringCanvas(network: $model.boardNetwork)
                            .padding(.top, 4)
                    }
                }
                if model.boardNetwork.nodes.isEmpty {
                    Button("载入 F103 最小系统示例") { loadDemo(pair: false) }
                    Button("载入 F103 ↔ F407 串口示例") { loadDemo(pair: true) }
                } else {
                    HStack {
                        Picker("时长", selection: $duration) {
                            ForEach([25, 100, 500, 1000], id: \.self) { Text("\($0) ms").tag($0) }
                        }
                        Button("从复位运行") { runTrial() }.buttonStyle(.borderedProminent)
                    }
                }
                Text("多 MCU 会话默认全局暂停，统一虚拟时间同步（串行执行 · 500 µs 全局量子 · 固定随机种子 · 零延迟循环守卫），暂停/继续/单步/停止绝不提前投递在途消息；每个节点维护独立固件摘要、断点、SRAM 与复位代次，装载失败时自动销毁临时会话。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("节点固件随工程保存。打开工程时不自动运行。").font(.caption).foregroundStyle(.secondary)
                if !model.networkReport.isEmpty { Text(model.networkReport).font(.caption.monospaced()).textSelection(.enabled) }
            }.padding(6)
        } label: {
            Label("多开发板实验 · \(model.boardNetwork.nodes.count)/4", systemImage: "cpu")
        }.disabled(model.busy || model.available)
        .onChange(of: model.boardNetwork.link) { _, _ in model.networkReport = "" }
        if model.available { Text("请先停止主工作台仿真再启动多板实验。").font(.caption) }
    }

    private func loadDemo(pair: Bool) {
        do {
            guard let url = Bundle.main.url(forResource: "mini103", withExtension: "elf") else {
                throw LabFailure("缺少 mini103.elf，请从 Firmware 目录添加。")
            }
            let board = try BoardNode(profile: .mini103, name: "F103", url: url)
            var trial = BoardNetwork(nodes: [board])
            if pair {
                guard let peer = Bundle.main.url(forResource: "link407", withExtension: "elf") else {
                    throw LabFailure("缺少 link407.elf。")
                }
                trial.nodes.append(try BoardNode(profile: .xyd407, name: "F407", url: peer))
                trial.link = .uart1
            }
            model.boardNetwork = trial
            model.networkReport = ""
        } catch { model.report(error) }
    }

    private func runTrial() {
        guard let install = model.install else { model.report(LabFailure("请先选择 Renode。")); return }
        let network = model.boardNetwork
        let period = duration
        model.busy = true
        model.networkReport = "正在创建板卡并执行固件…"
        Task {
            defer { model.busy = false }
            do {
                let rows = try await model.worker.run { session in
                    guard session == nil else { throw LabFailure("请先停止主工作台仿真。") }
                    return try network.run(install: install, milliseconds: period)
                }
                model.networkReport = "\(period) ms · \(network.link.title)\n" + rows.map(\.description).joined(separator: "\n")
            } catch {
                model.networkReport = error.localizedDescription
                model.report(error)
            }
        }
    }

    private func addNode() {
        let panel = NSOpenPanel()
        panel.title = profile.name + " · 选择 Flash 固件"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            var draft = model.boardNetwork
            let name = (1...4).map { "节点 \($0)" }.first { name in !draft.nodes.contains { $0.name == name } }
            guard let name else { return }
            draft.nodes.append(try BoardNode(profile: profile, name: name, url: url))
            if draft.nodes.count != 2 && !draft.link.isSharedMultiNodeBus { draft.link = .isolated }
            try draft.validate()
            model.boardNetwork = draft
            model.networkReport = ""
        } catch { model.report(error) }
    }

    private var availableLinks: [BoardLink] {
        model.boardNetwork.nodes.count == 2 ? BoardLink.allCases : [.isolated, .rs485, .can1, .i2c1, .spi1]
    }
}
