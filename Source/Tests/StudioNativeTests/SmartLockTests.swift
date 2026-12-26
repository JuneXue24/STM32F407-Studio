import Foundation
import LabCore
import Testing

struct SmartLockTests {
    @Test func threeOfflineViewsAreBundled() throws {
        for name in ["BoardViewer", "BoardViewerF103", "BoardViewerSmartLock"] {
            let url = try #require(Board.asset(name, "html"))
            let html = try String(contentsOf: url, encoding: .utf8)
            #expect(!html.contains("__BOARD_DATA__"))
            if name == "BoardViewerSmartLock" {
                #expect(html.contains("smartlock-select"))
                #expect(html.contains("XYD SmartLock V2.3"))
                #expect(!html.contains("postMessage({key:"))
            }
        }
    }

    @Test func initialMeterPreviewUsesConfiguredGainAndLimit() {
        let preview = INA180Snapshot.modeled(from: INA180Configuration(currentMA: 500))
        #expect(preview.outputMV == 1000)
        #expect(!preview.saturated)
        #expect(preview.updates == 0)
        let high = INA180Snapshot.modeled(from: INA180Configuration(gain: .a2, currentMA: 1200))
        #expect(high.outputMV == 3300)
        #expect(high.saturated)
    }
}
