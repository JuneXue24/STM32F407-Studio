import LabCore
import SwiftUI

struct MQTTFields: View {
    @Binding var config: MQTTConfiguration
    @StudioState private var newFilter = ""
    @StudioState private var newQoS: MQTTQoS = .qos0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                TextField("Broker 名称", text: $config.brokerName)
                TextField("Broker IP", text: $config.brokerIP).frame(width: 120)
                TextField("端口", value: $config.brokerPort, format: .number.grouping(.never)).frame(width: 68)
            }
            TextField("Client ID", text: $config.clientId)
            HStack {
                Stepper("心跳 \(config.keepAliveSeconds) s", value: $config.keepAliveSeconds, in: 5...3600, step: 5)
                Stepper("重连 \(config.reconnectIntervalMS) ms", value: $config.reconnectIntervalMS, in: 500...30_000, step: 500)
            }
            HStack {
                Toggle("启动自动连接", isOn: $config.autoConnect)
                Toggle("自动断线重连", isOn: $config.autoReconnect)
                Toggle("Clean Session", isOn: $config.cleanSession)
            }.font(.caption)
            Divider()
            Text("遗嘱消息（LWT · 异常断线时由 Broker 自动发布）").font(.caption.bold())
            HStack {
                TextField("LWT Topic", text: $config.lwtTopic)
                TextField("LWT Payload", text: $config.lwtPayload).frame(width: 110)
            }
            HStack {
                Picker("LWT QoS", selection: $config.lwtQos) {
                    ForEach(MQTTQoS.allCases) { q in Text(q.shortTitle).tag(q) }
                }.pickerStyle(.segmented)
                Toggle("Retain", isOn: $config.lwtRetain).fixedSize()
            }
            Divider()
            Text("初始订阅主题（最多 16 条，支持 + 与 # 通配符）").font(.caption.bold())
            ForEach(config.subscriptions.indices, id: \.self) { idx in
                HStack {
                    Text(config.subscriptions[idx].topicFilter).font(.caption.monospaced())
                    Spacer()
                    Text(config.subscriptions[idx].qos.shortTitle).font(.caption2).foregroundStyle(.secondary)
                    Button {
                        config.subscriptions.remove(at: idx)
                    } label: { Image(systemName: "minus.circle") }.buttonStyle(.borderless)
                }
            }
            HStack {
                TextField("添加主题过滤器，例如 stm32/sensor/+", text: $newFilter)
                Picker("QoS", selection: $newQoS) {
                    ForEach(MQTTQoS.allCases) { q in Text(q.shortTitle).tag(q) }
                }.labelsHidden().frame(width: 78)
                Button("添加") {
                    let f = newFilter.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !f.isEmpty, config.subscriptions.count < 16,
                          !config.subscriptions.contains(where: { $0.topicFilter == f }) else { return }
                    config.subscriptions.append(MQTTSubscriptionConfig(topicFilter: f, qos: newQoS))
                    newFilter = ""
                }
            }
            Text("零 GPIO 占用 · 可与 W5500、原生 ETH PHY 或虚拟交换机共存进行物联网通信实验。").font(.caption2).foregroundStyle(.secondary)
        }
    }
}

struct MQTTCard: View {
    @ObservedObject var model: LabModel
    let module: ModuleSpec

    @StudioState private var snapshot: MQTTSnapshot?
    @StudioState private var pubTopic = "stm32/telemetry/temp"
    @StudioState private var pubPayload = "{\"temp\":26.4,\"unit\":\"C\"}"
    @StudioState private var pubQoS: MQTTQoS = .qos1
    @StudioState private var pubRetain = false
    @StudioState private var pubHexMode = false
    @StudioState private var pubFromBroker = false
    @StudioState private var subInput = "stm32/ota/#"
    @StudioState private var subQoS: MQTTQoS = .qos1
    @StudioState private var eventFilter: MQTTEventType? = nil
    @StudioState private var searchQuery = ""

    private var cfg: MQTTConfiguration { module.mqttLab ?? MQTTConfiguration() }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if let snap = snapshot {
                    stateBadge(snap.state)
                    Text("\(snap.brokerIP):\(snap.brokerPort) · \(snap.clientId)")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                } else {
                    Text("\(cfg.brokerIP):\(cfg.brokerPort) · \(cfg.clientId)")
                        .font(.caption.monospaced()).foregroundStyle(.secondary)
                }
                Spacer()
                Button("刷新") { refresh() }.controlSize(.small)
                Button("重置") {
                    model.boardAction({ try $0.mqttReset(module.id); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                }.controlSize(.small)
            }

            if let snap = snapshot {
                HStack(spacing: 12) {
                    Text("发布 \(snap.pubTxCount)").font(.caption.monospacedDigit())
                    Text("收到 \(snap.pubRxCount)").font(.caption.monospacedDigit())
                    Text("连接 \(snap.connectCount)").font(.caption.monospacedDigit())
                    Text("断连 \(snap.disconnectCount)").font(.caption.monospacedDigit())
                    Text("重连 \(snap.reconnectAttempts)").font(.caption.monospacedDigit())
                    Text("心跳 \(snap.pingCount)").font(.caption.monospacedDigit())
                }.foregroundStyle(.secondary)

                // Connection lifecycle controls
                HStack(spacing: 6) {
                    if snap.state != .connected {
                        Button("连接") {
                            model.boardAction({ try $0.mqttConnect(module.id); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                        }.controlSize(.small)
                        Button("触发重连") {
                            model.boardAction({ try $0.mqttTriggerReconnect(module.id); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                        }.controlSize(.small)
                    } else {
                        Button("心跳 PING") {
                            model.boardAction({ try $0.mqttPing(module.id); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                        }.controlSize(.small)
                        Button("正常断开") {
                            model.boardAction({ try $0.mqttDisconnect(module.id, unexpected: false); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                        }.controlSize(.small)
                        Button("模拟异常掉线 (LWT)") {
                            model.boardAction({ try $0.mqttDisconnect(module.id, unexpected: true); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                        }.controlSize(.small)
                    }
                    Spacer()
                    Toggle("自动重连", isOn: Binding(
                        get: { snap.autoReconnect },
                        set: { val in
                            model.boardAction({ try $0.mqttSetAutoReconnect(module.id, enabled: val); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                        }
                    )).toggleStyle(.checkbox).font(.caption)
                }

                // Publish section
                VStack(alignment: .leading, spacing: 6) {
                    Text("发布消息（Publish）").font(.caption.bold())
                    HStack(spacing: 6) {
                        TextField("Topic", text: $pubTopic).font(.caption.monospaced())
                        Picker("QoS", selection: $pubQoS) {
                            ForEach(MQTTQoS.allCases) { q in Text(q.shortTitle).tag(q) }
                        }.labelsHidden().frame(width: 76)
                        Toggle("Retain", isOn: $pubRetain).toggleStyle(.checkbox).font(.caption)
                        Toggle("HEX", isOn: $pubHexMode).toggleStyle(.checkbox).font(.caption)
                    }
                    HStack(spacing: 6) {
                        TextField(pubHexMode ? "HEX 载荷，例如 01 02 AA 55" : "UTF-8 载荷", text: $pubPayload)
                            .font(.caption.monospaced())
                        Toggle("Broker 下行", isOn: $pubFromBroker).toggleStyle(.checkbox).font(.caption)
                        Button("发布") { sendPublish() }.controlSize(.small)
                    }
                }.padding(8).background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))

                // Subscriptions section
                VStack(alignment: .leading, spacing: 4) {
                    Text("当前订阅（\(snap.subscriptions.count)）").font(.caption.bold())
                    ForEach(snap.subscriptions) { sub in
                        HStack {
                            Text(sub.topicFilter).font(.caption.monospaced())
                            Text(sub.qos.shortTitle).font(.caption2).foregroundStyle(.secondary)
                            Spacer()
                            Text("投递 \(sub.deliveredCount)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            Button("退订") {
                                model.boardAction({ try $0.mqttUnsubscribe(module.id, topicFilter: sub.topicFilter); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                            }.controlSize(.mini)
                        }
                    }
                    HStack(spacing: 6) {
                        TextField("新订阅过滤器 (+ / #)", text: $subInput).font(.caption.monospaced())
                        Picker("QoS", selection: $subQoS) {
                            ForEach(MQTTQoS.allCases) { q in Text(q.shortTitle).tag(q) }
                        }.labelsHidden().frame(width: 76)
                        Button("订阅") {
                            let filter = subInput.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !filter.isEmpty else { return }
                            model.boardAction({ try $0.mqttSubscribe(module.id, topicFilter: filter, qos: subQoS); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                        }.controlSize(.small)
                    }
                }

                if !snap.retainedMessages.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("保留消息（Retained · \(snap.retainedMessages.count)）").font(.caption.bold())
                            Spacer()
                            Button("清空保留") {
                                model.boardAction({ try $0.mqttClearRetained(module.id); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                            }.controlSize(.mini)
                        }
                        ForEach(snap.retainedMessages) { msg in
                            HStack {
                                Text(msg.topic).font(.caption2.monospaced())
                                Text("[\(msg.qos.shortTitle)]").font(.caption2).foregroundStyle(.secondary)
                                Text(msg.displayPayload).font(.caption2.monospaced()).lineLimit(1)
                                Spacer()
                            }
                        }
                    }
                }

                // Event log
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("通信与连接事件日志（\(snap.events.count)/64）").font(.caption.bold())
                        Spacer()
                        Picker("类型", selection: $eventFilter) {
                            Text("全部").tag(MQTTEventType?.none)
                            ForEach(MQTTEventType.allCases, id: \.self) { t in Text(t.label).tag(MQTTEventType?.some(t)) }
                        }.labelsHidden().frame(width: 96)
                        TextField("筛选主题/载荷", text: $searchQuery).frame(width: 110).font(.caption)
                        Button("清空") {
                            model.boardAction({ try $0.mqttClearLog(module.id); return try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
                        }.controlSize(.mini)
                    }
                    let rows = MQTTTopicMatcher.filterEvents(snap.events, eventType: eventFilter, query: searchQuery).suffix(12).reversed()
                    ForEach(Array(rows)) { rec in
                        HStack(spacing: 6) {
                            Text("#\(rec.sequence)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                            Text(rec.eventType.label).font(.caption2.bold())
                            Text(rec.topic).font(.caption2.monospaced()).lineLimit(1)
                            if rec.retain { Text("R").font(.caption2.bold()).foregroundStyle(.orange) }
                            Spacer()
                            Text(rec.displayPayload).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            } else {
                Text("启动仿真后可实时进行 MQTT 发布、通配符订阅、保留消息与断线重连（LWT）联调。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .disabled(!model.available || model.busy)
        .onAppear { if model.available { refresh() } }
        .onChange(of: model.available) { _, on in if on { refresh() } else { snapshot = nil } }
    }

    private func stateBadge(_ state: MQTTConnectionState) -> some View {
        let color: Color = state == .connected ? .green : (state == .reconnecting ? .orange : .secondary)
        return Text(state.title)
            .font(.caption2.bold())
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    private func refresh() {
        model.boardAction({ try $0.mqttSnapshot(module.id) }) { snapshot = $0 }
    }

    private func sendPublish() {
        do {
            let data = try NetworkAssistantCodec.encodePayload(pubPayload, hexMode: pubHexMode)
            let topic = pubTopic.trimmingCharacters(in: .whitespacesAndNewlines)
            let qos = pubQoS, retain = pubRetain, fromBroker = pubFromBroker
            model.boardAction({
                try $0.mqttPublish(module.id, topic: topic, payload: data, qos: qos, retain: retain, fromBroker: fromBroker)
                return try $0.mqttSnapshot(module.id)
            }) { snapshot = $0 }
        } catch {
            model.report(error)
        }
    }
}
