import LabCore
import SwiftUI

struct RTOSQueueView: View {
    let report: RTOSQueueReport
    @Binding var selection: UInt32?
    let demo: Bool
    let key: (Int) -> Void
    let timeout: () -> Void

    var body: some View {
        if let q = report.queues.first(where: { $0.id == selection }) ?? report.queues.first {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("队列", selection: Binding(get: { q.id }, set: { selection = $0 })) {
                        ForEach(report.queues) { item in
                            Text("\(item.name) · \(hex(item.address))").tag(item.id)
                        }
                    }.frame(maxWidth: 295)
                    Spacer()
                    if demo {
                        Button("K3 发送") { key(2) }.disabled(q.sendCount > 0)
                            .buttonStyle(.borderedProminent)
                        Button("K4 接收") { key(3) }.disabled(q.receiveCount > 0)
                        Button("推进 350 ms", action: timeout)
                            .help("等待上限为 300 Tick，推进后查看超时结果")
                    }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        contents(q)
                        HStack(alignment: .top) {
                            waiters("等待发送", tasks: q.sending, count: q.sendCount)
                            waiters("等待接收", tasks: q.receiving, count: q.receiveCount)
                        }
                        if report.missed > 0 {
                            Text(report.automatic ? "本次快照还有 \(report.missed) 个队列未列出。"
                                 : "登记槽已满，累计漏记 \(report.missed) 次创建。").foregroundStyle(.orange)
                        }
                        if report.automatic {
                            Text("按全局句柄读取暂停时的队列，未记录收发历史。").foregroundStyle(.secondary)
                        } else { history(q) }
                    }.padding(.trailing, 5)
                }
            }
        }
    }

    private func contents(_ q: RTOSQueue) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(q.status).bold().foregroundStyle(q.available == 0 ? Color.orange : Color.accentColor)
                ProgressView(value: Double(q.messages.count), total: Double(q.capacity))
                    .frame(maxWidth: 146).tint(q.available == 0 ? Color.orange : Color.accentColor)
                Text("\(q.messages.count) / \(q.capacity) 条").bold()
                Spacer()
                Text("空位 \(q.available) · 每条 \(q.width) B")
                Text("下次写入槽 \(q.write)").foregroundStyle(.secondary)
            }.monospacedDigit()
            if q.messages.isEmpty {
                Label(demo ? "暂无消息。按 K4 让 Consumer 等待，再按 K3 发送。" : "暂无消息。",
                      systemImage: "tray").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 66)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(q.messages) { message in
                            messageCard(message, first: q.first == message.id)
                        }
                    }.padding(.bottom, 3)
                }
            }
        }.padding(12).studioGlass()
    }

    private func messageCard(_ message: RTOSQueue.Message, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(first ? "队首 · 下次接收" : "待接收").fontWeight(.medium)
                Spacer()
                Text("槽 \(message.id)")
            }.font(.caption)
            if let number = message.value {
                Text(String(number)).font(.title3.bold().monospacedDigit())
            }
            Text(message.hexBytes).font(.caption.monospaced()).foregroundStyle(.secondary)
                .lineLimit(2).help(message.hexBytes).textSelection(.enabled)
        }.padding(10).frame(width: 194, alignment: .leading)
            .background((first ? Color.teal : Color.blue).opacity(0.12), in: RoundedRectangle(cornerRadius: 9))
    }

    private func waiters(_ title: String, tasks: [RTOSTask], count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(title) · \(count)").bold().foregroundStyle(count > 0 ? Color.orange : Color.primary)
            if count == 0 { Text("无阻塞任务").foregroundStyle(.secondary) }
            ForEach(tasks) { task in
                HStack {
                    Text(task.name).lineLimit(1).help(hex(task.id))
                    Spacer()
                    Text(task.remaining.map { "剩余 \($0) Tick" } ?? "无限期").monospacedDigit()
                }
            }
            if count > tasks.count { Text("另有 \(count - tasks.count) 个未登记任务") }
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
    }

    private func history(_ q: RTOSQueue) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("队列事件 · 最新在上").font(.headline)
                Spacer()
                Text("全部队列共保留最近 16 条 · 已覆盖 \(report.overwritten)").foregroundStyle(.secondary)
            }
            if q.events.isEmpty {
                Text("尚无可显示的任务收发记录。").foregroundStyle(.secondary)
            }
            ForEach(q.events.reversed()) { event in
                HStack {
                    Text("#\(event.id)").frame(width: 70, alignment: .leading)
                    Text("Tick \(event.tick)").frame(width: 120, alignment: .leading)
                    Text(event.action).bold().frame(width: 78, alignment: .leading)
                    Text("操作前 \(event.before) 条")
                    Spacer()
                    Text(preview(event, width: q.width)).textSelection(.enabled)
                    Text(hex(event.tcb)).font(.caption.monospaced()).foregroundStyle(.secondary)
                        .frame(width: 112, alignment: .trailing).help("触发事件的任务 TCB")
                }.font(.callout.monospacedDigit())
            }
        }
    }

    private func preview(_ event: RTOSQueue.Event, width: Int) -> String {
        guard let value = event.preview else { return "—" }
        return width <= 4 ? "消息 \(value)" : "前 4 B（小端）\(hex(value))"
    }
}
