import LabCore
import SwiftUI

struct NetworkAssistantFields: View {
    @Binding var config: NetworkAssistantConfiguration

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("助手名称（如 NetDebug-0）", text: $config.assistantName)
            TextField("本机 IPv4（如 192.168.1.10）", text: $config.localIP)
            Toggle("发送后自动回显（本地联调闭环）", isOn: $config.autoEcho)
            Toggle("记录 64 条通信日志", isOn: $config.captureLog)

            Divider()
            HStack {
                Text("TCP / UDP 会话列表（最多 8 路）")
                    .font(.caption.weight(.semibold))
                Spacer()
                Button("添加会话") {
                    let used = Set(config.sessions.map(\.sessionId))
                    guard let nextId = (0..<8).first(where: { !used.contains($0) }) else { return }
                    config.sessions.append(
                        NetworkSessionConfig(
                            sessionId: nextId,
                            name: "Session-\(nextId)",
                            proto: .tcpClient,
                            localPort: 50100 + nextId,
                            remoteIP: "192.168.1.100",
                            remotePort: 5000 + nextId,
                            autoStart: true
                        )
                    )
                }
                .controlSize(.small)
                .disabled(config.sessions.count >= 8)
            }

            ForEach($config.sessions) { $session in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("S\(session.sessionId)")
                            .font(.caption.monospaced().bold())
                            .frame(width: 24, alignment: .leading)
                        TextField("名称", text: $session.name)
                            .frame(maxWidth: 110)
                        Picker("协议", selection: $session.proto) {
                            ForEach(NetworkSessionProtocol.allCases) { p in
                                Text(p.title).tag(p)
                            }
                        }
                        .labelsHidden()
                        .frame(maxWidth: 110)
                        Spacer()
                        Toggle("自启", isOn: $session.autoStart)
                            .toggleStyle(.checkbox)
                            .font(.caption)
                        Button(role: .destructive) {
                            config.sessions.removeAll { $0.sessionId == session.sessionId }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .disabled(config.sessions.count <= 1)
                    }
                    HStack {
                        Text("本地端口")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        TextField("8080", value: $session.localPort, format: .number.grouping(.never))
                            .font(.caption.monospaced())
                            .frame(width: 64)
                        Text("对端")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        TextField("192.168.1.100", text: $session.remoteIP)
                            .font(.caption.monospaced())
                        TextField("5000", value: $session.remotePort, format: .number.grouping(.never))
                            .font(.caption.monospaced())
                            .frame(width: 64)
                    }
                }
                .padding(6)
                .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
            }

            Text("支持同时管理多路 TCP Server、TCP Client 与 UDP 端点，支持 HEX/UTF-8 收发、客户端连入/断链仿真及实时通信日志过滤。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

struct NetworkAssistantCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: NetworkAssistantSnapshot?
    @StudioState private var selectedSessionId = 0
    @StudioState private var payloadText = "HELLO STM32"
    @StudioState private var hexMode = false
    @StudioState private var appendCRLF = false
    @StudioState private var peerIP = "192.168.1.100"
    @StudioState private var peerPort = 5000
    @StudioState private var dirFilter = "ALL"
    @StudioState private var searchQuery = ""
    @StudioState private var statusNote = ""

    private var config: NetworkAssistantConfiguration {
        module.networkAssistant ?? NetworkAssistantConfiguration()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                let active = snapshot?.activeSessionCount ?? config.sessions.filter(\.autoStart).count
                let total = snapshot?.sessionCount ?? config.sessions.count
                Label(
                    "\(snapshot?.assistantName ?? config.assistantName) · \(active)/\(total) 会话活跃",
                    systemImage: "arrow.up.arrow.down.circle"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(active > 0 ? .green : .secondary)

                Spacer()

                Text(snapshot?.localIP ?? config.localIP)
                    .font(.caption2.monospaced())
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.blue.opacity(0.12), in: Capsule())

                Button("刷新") { refresh() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
            }

            if let snap = snapshot {
                HStack(spacing: 12) {
                    metric("TX 帧/字节", "\(snap.totalTxFrames) / \(snap.totalTxBytes)B")
                    metric("RX 帧/字节", "\(snap.totalRxFrames) / \(snap.totalRxBytes)B")
                    metric("自动回显", snap.autoEcho ? "开" : "关")
                    metric("日志条数", "\(snap.logs.count)")
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("会话连接管理")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(snap.sessions) { s in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(stateColor(s.state))
                                .frame(width: 7, height: 7)
                            Text("S\(s.sessionId) [\(s.proto.shortLabel)] \(s.name)")
                                .font(.caption.monospaced())
                                .lineLimit(1)
                            Spacer()
                            Text("\(s.state.title) · :\(s.localPort)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                            if s.state == .closed {
                                Button("启动") {
                                    model.boardAction({ session -> NetworkAssistantSnapshot in
                                        try session.networkAssistantOpenSession(module.id, sessionId: s.sessionId)
                                        return try session.networkAssistantSnapshot(module.id)
                                    }) { updated in
                                        snapshot = updated
                                        statusNote = "会话 S\(s.sessionId)（\(s.name)）已启动。"
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(!model.available || model.busy)
                            } else {
                                if s.proto == .tcpServer && s.state == .listen {
                                    Button("模拟连入") {
                                        model.boardAction({ session -> NetworkAssistantSnapshot in
                                            try session.networkAssistantSimulatePeerConnect(module.id, sessionId: s.sessionId, peerIP: peerIP, peerPort: peerPort)
                                            return try session.networkAssistantSnapshot(module.id)
                                        }) { updated in
                                            snapshot = updated
                                            statusNote = "客户端 \(peerIP):\(peerPort) 已连入 S\(s.sessionId)。"
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .disabled(!model.available || model.busy)
                                } else if s.state == .established {
                                    Button("断链") {
                                        model.boardAction({ session -> NetworkAssistantSnapshot in
                                            try session.networkAssistantSimulatePeerDisconnect(module.id, sessionId: s.sessionId)
                                            return try session.networkAssistantSnapshot(module.id)
                                        }) { updated in
                                            snapshot = updated
                                            statusNote = "会话 S\(s.sessionId) 对端连接已断开。"
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    .disabled(!model.available || model.busy)
                                }
                                Button("关闭") {
                                    model.boardAction({ session -> NetworkAssistantSnapshot in
                                        try session.networkAssistantCloseSession(module.id, sessionId: s.sessionId)
                                        return try session.networkAssistantSnapshot(module.id)
                                    }) { updated in
                                        snapshot = updated
                                        statusNote = "会话 S\(s.sessionId) 已关闭。"
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(!model.available || model.busy)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Picker("会话", selection: $selectedSessionId) {
                        ForEach(config.sessions) { s in
                            Text("S\(s.sessionId) \(s.proto.shortLabel)").tag(s.sessionId)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 112)

                    TextField("发送载荷（UTF-8 或 HEX）", text: $payloadText)
                        .textFieldStyle(.roundedBorder)

                    Toggle("HEX", isOn: $hexMode)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Toggle("CRLF", isOn: $appendCRLF)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }

                HStack(spacing: 8) {
                    Button("发送数据") {
                        do {
                            let bytes = try NetworkAssistantCodec.encodePayload(payloadText, hexMode: hexMode, appendCRLF: appendCRLF)
                            model.boardAction({ session -> NetworkAssistantSnapshot in
                                try session.networkAssistantSend(module.id, sessionId: selectedSessionId, payload: bytes, dstIP: peerIP, dstPort: peerPort)
                                return try session.networkAssistantSnapshot(module.id)
                            }) { updated in
                                snapshot = updated
                                statusNote = "已通过 S\(selectedSessionId) 发送 \(bytes.count) 字节。"
                            }
                        } catch {
                            model.report(error)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)

                    Button("模拟对端发来") {
                        do {
                            let bytes = try NetworkAssistantCodec.encodePayload(payloadText, hexMode: hexMode, appendCRLF: appendCRLF)
                            model.boardAction({ session -> NetworkAssistantSnapshot in
                                try session.networkAssistantInjectReceive(module.id, sessionId: selectedSessionId, payload: bytes, srcIP: peerIP, srcPort: peerPort)
                                return try session.networkAssistantSnapshot(module.id)
                            }) { updated in
                                snapshot = updated
                                statusNote = "已向 S\(selectedSessionId) 注入 \(bytes.count) 字节接收数据。"
                            }
                        } catch {
                            model.report(error)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)

                    Button((snapshot?.autoEcho ?? config.autoEcho) ? "关自动回显" : "开自动回显") {
                        let next = !(snapshot?.autoEcho ?? config.autoEcho)
                        model.boardAction({ session -> NetworkAssistantSnapshot in
                            try session.networkAssistantSetAutoEcho(module.id, enabled: next)
                            return try session.networkAssistantSnapshot(module.id)
                        }) { updated in
                            snapshot = updated
                            statusNote = next ? "已开启发送自动回显。" : "已关闭发送自动回显。"
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)

                    Button("清日志") {
                        model.boardAction({ session -> NetworkAssistantSnapshot in
                            try session.networkAssistantClearLog(module.id)
                            return try session.networkAssistantSnapshot(module.id)
                        }) { updated in
                            snapshot = updated
                            statusNote = "通信日志已清空。"
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)

                    Button("复位") {
                        model.boardAction({ session -> NetworkAssistantSnapshot in
                            try session.networkAssistantReset(module.id)
                            return try session.networkAssistantSnapshot(module.id)
                        }) { updated in
                            snapshot = updated
                            statusNote = "网络调试助手会话统计与日志已复位。"
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!model.available || model.busy)
                }
            }

            if let logs = snapshot?.logs, !logs.isEmpty {
                let dirEnum: NetworkTrafficDirection? = dirFilter == "ALL" ? nil : NetworkTrafficDirection(rawValue: dirFilter)
                let filtered = NetworkAssistantCodec.filterLogs(logs, sessionId: nil, direction: dirEnum, query: searchQuery)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("通信日志（\(filtered.count)/\(logs.count)）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("方向", selection: $dirFilter) {
                            Text("全部").tag("ALL")
                            Text("TX").tag("TX")
                            Text("RX").tag("RX")
                            Text("SYS").tag("SYS")
                        }
                        .labelsHidden()
                        .frame(width: 72)
                        TextField("过滤 IP/载荷", text: $searchQuery)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 110)
                    }
                    ForEach(filtered.suffix(8).reversed()) { rec in
                        Text("#\(rec.sequence) S\(rec.sessionId) [\(rec.direction.rawValue)] \(rec.proto.shortLabel) \(rec.endpoint) (\(rec.length)B) · \(rec.displayPayload)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            if !statusNote.isEmpty {
                Text(statusNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if let first = config.sessions.first { selectedSessionId = first.sessionId }
            if model.available && snapshot == nil { refresh() }
        }
    }

    private func stateColor(_ state: NetworkSessionState) -> Color {
        switch state {
        case .established, .bound: return .green
        case .listen: return .orange
        case .closed: return .gray
        }
    }

    private func metric(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.caption.monospacedDigit())
        }
    }

    private func refresh() {
        model.boardAction({ try $0.networkAssistantSnapshot(module.id) }) { snap in
            snapshot = snap
        }
    }
}
