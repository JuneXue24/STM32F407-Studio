import XCTest
@testable import LabCore

final class TeachingCurriculumTests: XCTestCase {
    func testAllNineCategoriesPresentAndComplete() {
        let categories = Set(TeachingCurriculumCatalog.lessons.map(\.category))
        XCTAssertEqual(categories, Set(CurriculumCategory.allCases))
        for lesson in TeachingCurriculumCatalog.lessons {
            XCTAssertTrue(lesson.isMetadataComplete, "Lesson \(lesson.id) incomplete")
            XCTAssertTrue(lesson.faultExercise.isComplete, "Fault exercise incomplete for \(lesson.id)")
            XCTAssertEqual(lesson.boundStudioVersion, TeachingCurriculumCatalog.boundVersion)
            XCTAssertEqual(lesson.boundBuildNumber, TeachingCurriculumCatalog.boundBuild)
        }
    }

    func testLessonCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(TeachingCurriculumCatalog.lessons)
        let decoded = try JSONDecoder().decode([TeachingLesson].self, from: data)
        XCTAssertEqual(decoded, TeachingCurriculumCatalog.lessons)
    }
}
