import LabCore
import SwiftUI

struct RTOSInspectionView: View {
    let report: RTOSInspection
    @StudioState private var copied = false
    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            HStack {
                Label(report.summary,systemImage: "doc.text.magnifyingglass").font(.headline)
                Spacer()
                Button(copied ? "已复制" : "复制检查结果") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    copied = pasteboard.setString(report.text,forType: .string)
                }
            }
            Text(report.file).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
            Text(report.guidance).foregroundStyle(.secondary).fixedSize(horizontal: false,vertical: true)
            ScrollView {
                VStack(spacing: 7) {
                    ForEach(report.items) { item in
                        HStack(alignment: .top,spacing: 12) {
                            Image(systemName: item.found ? "checkmark.circle.fill" : "questionmark.circle")
                                .foregroundStyle(item.found ? Color.green : Color.secondary)
                            Text(item.name).bold().frame(width: 98,alignment: .leading)
                            Text(item.status).frame(width: 114,alignment: .leading)
                            Text(item.detail).font(.callout).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity,alignment: .leading)
                        }.padding(12).studioGlass()
                    }
                }.padding(.trailing,5).textSelection(.enabled)
            }
        }
    }
}
