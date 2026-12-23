import Foundation
import LabCore

/// 离线自检第 70 项（Phase 15 · v0.80.0 · 教学实验与中文手册）：
/// 验证：
/// 1) 课程完整覆盖 GPIO、串口、定时器、ADC、DMA、存储、FreeRTOS、工业总线与综合项目 9 大分类；
/// 2) 每课均具备目标、原理图定位、接线、源代码、编译方法、操作步骤、观察点、故障练习（含独立判断依据与恢复步骤）、答辩问题及版本绑定；
/// 3) 从干净配置按文档演练基础课、RTOS 课与多板课，并逐课核对所有固件、源码与示例路径离线存在。
func checkTeachingCurriculum() throws {
    let coveredCategories = Set(TeachingCurriculumCatalog.lessons.map(\.category))
    for cat in CurriculumCategory.allCases {
        guard coveredCategories.contains(cat) else {
            throw LabFailure("教学课程目录缺少分类：\(cat.rawValue)")
        }
    }

    let repoRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let report = TeachingCurriculumValidator.validateAll(repoRoot: repoRoot)
    for item in report.items {
        guard item.passed else {
            throw LabFailure("课程 \(item.lessonID)（\(item.category.rawValue)）校验失败：\(item.detail)")
        }
    }
    guard report.allPassed else {
        throw LabFailure("干净配置课程演练未同时覆盖基础课、RTOS 课与多板课")
    }

    // Verify Chinese handbook index exists offline.
    let handbookURL = repoRoot.appendingPathComponent("docs/teaching/README.md")
    guard FileManager.default.fileExists(atPath: handbookURL.path) else {
        throw LabFailure("缺失中文教学实验手册 docs/teaching/README.md")
    }

    print("PASS 教学实验与中文手册：9 大分类课程要素、版本绑定、离线固件/源码路径、故障判断恢复及三类干净配置演练均验证通过")
}
