import XCTest
@testable import LabCore

final class IdleTimelineTests: XCTestCase {
    private let row = "9 200 2 8 2 1 4142 100 0"
    private let feed = """
    1,4
    100,2,2,RX,IDLE,8,0,0,0
    100,2,2,RX,TC,0,0,1,2
    100,1,5,RX,TC,0,0,1,2
    100,2,2,RX,SWITCH,8,1,1,3
    101,2,2,IRQ,ENTER,0,0,0,0
    102,2,2,IRQ,EXIT,0,0,0,0
    200,2,2,RX,IDLE,8,1,0,0
    200,2,2,RX,REQUEST,8,1,1,3
    """

    func testSimultaneousEventsAndIndependentStreams() throws {
        let frame = try IdleFrame("\(row) 5 10"[...])
        let view = try IdleTimeline(uart: 1, frame: frame, flow: DMAFlow(feed))
        XCTAssertEqual(view.events.map(\.id), [5,7,8,9,10])
        XCTAssertEqual(view.events.map(\.action), ["TC","SWITCH","ENTER","EXIT","IDLE"])
        XCTAssertFalse(view.partial)
        XCTAssertEqual(view.count("ENTER"), 1)
        let lines = view.csv().components(separatedBy: "\r\n")
        XCTAssertEqual(lines.count, 7)
        XCTAssertEqual(lines[3], "1,9,2,5,10,0,8,101,2,2,IRQ,ENTER,,,,,58,4")
        XCTAssertEqual(lines[5], "1,9,2,5,10,0,10,200,2,2,RX,IDLE,8,1,,,,4")
    }

    func testLostPrefixAndEvictedEnd() throws {
        let frame = try IdleFrame("\(row) 5 10"[...])
        let tail = try DMAFlow("0,10\n200,2,2,RX,IDLE,8,1,0,0")
        let partial = try IdleTimeline(uart: 1, frame: frame, flow: tail)
        XCTAssertTrue(partial.partial)
        XCTAssertTrue(partial.csv().contains("1,9,2,5,10,1,10,200"))
        XCTAssertThrowsError(try IdleTimeline(uart: 1, frame: frame, flow: DMAFlow("0,11")))
        XCTAssertThrowsError(try IdleTimeline(uart: 1, frame: frame, flow: DMAFlow("0,0")))
        let short = try IdleFrame("\(row) 10 10"[...])
        XCTAssertFalse(try IdleTimeline(uart: 1, frame: short, flow: tail).partial)
    }

    func testUnlinkedAndInvalidIntervals() throws {
        for suffix in ["", " -1 -1"] {
            let frame = try IdleFrame((row + suffix)[...])
            XCTAssertNil(frame.eventRange)
            XCTAssertThrowsError(try IdleTimeline(uart: 1, frame: frame, flow: DMAFlow(feed)))
        }
        for suffix in [" 5", " -1 1", " 3 2", " 0 -1", " -2 -2", " 0 \(Int.max)", " 1 2 3"] {
            XCTAssertThrowsError(try IdleFrame((row + suffix)[...]))
        }
        XCTAssertThrowsError(try IdleFrame("9 200 2 8 0 1 - -1 0 5 10"))
        let flow = try DMAFlow(feed)
        for suffix in [" 4 10", " 5 9", " 5 11"] {
            XCTAssertThrowsError(try IdleTimeline(uart: 1, frame: IdleFrame((row + suffix)[...]), flow: flow))
        }
        let frame = try IdleFrame("\(row) 5 10"[...])
        XCTAssertThrowsError(try IdleTimeline(uart: 2, frame: frame, flow: flow))
        for end in ["201,2,2,RX,IDLE,8", "200,2,2,RX,IDLE,7", "200,2,5,RX,IDLE,8"] {
            let wrong = try DMAFlow("0,10\n\(end),0,0,0")
            XCTAssertThrowsError(try IdleTimeline(uart: 1, frame: frame, flow: wrong))
        }
    }
}
