import Foundation
import LabCore
import Testing

struct SmartLockStartupTableTests {
    private let header = "场景\tPC4 采样\tPC5 解出 0x12/总数\t模型启动/结束\tvTaskStartScheduler\txPortStartScheduler\tStart_TaskFunction\tNV400_SendCMD\tTask1\tTask2"
    private let hits = "0.400\t0.420\t无符号\t1.500\t未命中\t1000.000"
    private var normal: String { "normal\t0\t1/1\t1/1\t" + hits }

    @Test func sixScenariosAndManualBoundary() throws {
        let body = ["off\t0\t0/0\t未接入\t" + hits,
                    "manual\t0→1\t1/1\t未接入\t" + hits.replacingOccurrences(of: "1000.000", with: "1050.000"),
                    normal, "inverted\t1\t1/32（仅前 32 条）\t1/1（与末态不同）\t" + hits,
                    "stuck\t1\t1/1\t1/0\t" + hits, "silent\t0\t0/0\t0/0\t" + hits]
        let preface = ["\u{feff}两份 Flash 镜像一致。首次入口以 ms 计，采样在 1000 ms，manual 另采 1050 ms。",
                       "仅观测函数首次进入，不能单凭调用调度器判定调度成功、任务阻塞原因或业务完成。"]
        let data = Data((preface + [header] + body + [""]).joined(separator: "\r\n").utf8)
        let table = try SmartLockStartupTable(data: data)
        #expect(table.rows.map(\.id) == ["off", "manual", "normal", "inverted", "stuck", "silent"])
        #expect(table.rows[1].pin == "0→1" && table.rows[1].entries.last == "1050.000")
        #expect(table.rows[2].entries[2] == "无符号" && table.rows[2].entries[4] == "未命中")
        #expect(table.rows[3].feedback == "1/1（与末态不同）")
    }

    @Test func rejectMalformedSummary() {
        let bad = [normal + "\n" + normal, normal + "\textra", "manual\t0\t1/1\t未接入\t" + hits,
                   "off\t1\t1/1\t1/1\t" + hits, "normal\t0\t1/1\t1/1\t" + Array(repeating: "无符号", count: 6).joined(separator: "\t"),
                   "other\t0\t1/1\t1/1\t" + hits, "normal\t0\t1/1\t4294967296/1\t" + hits,
                   "normal\t0\t1/1\t1/2\t" + hits, "normal\t0\t2/1\t1/1\t" + hits,
                   "normal\t0\t1/32\t1/1\t" + hits, "normal\t0\t1/1（仅前 32 条）\t1/1\t" + hits]
        for line in bad + ["1000.001", "-1.000", "NaN", "1e2", "1.5", "01.000"].map({ normal.replacingOccurrences(of: "1000.000", with: $0) }) {
            #expect(throws: LabFailure.self) { try SmartLockStartupTable(data: Data((header + "\n" + line).utf8)) }
        }
        for data in [Data([0xff]), Data(), Data(repeating: 0, count: 16385), Data((header + "\n").utf8)] {
            #expect(throws: LabFailure.self) { try SmartLockStartupTable(data: data) }
        }
    }

    @Test func readOnlyLocalSummary() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("example.tsv")
        let data = Data((header + "\n" + normal).utf8)
        try data.write(to: file, options: .withoutOverwriting)
        let table = try SmartLockStartupTable(url: file)
        #expect(table.rows.count == 1)
        let link = root.appendingPathComponent("link.tsv")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(throws: LabFailure.self) { try SmartLockStartupTable(url: link) }
        #expect(throws: LabFailure.self) { try SmartLockStartupTable(url: file.appendingPathExtension("txt")) }
        #expect(try Data(contentsOf: file) == data)
    }
}
