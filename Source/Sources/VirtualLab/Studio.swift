import AppKit
import LabCore
import SwiftUI

typealias StudioState<Value> = SwiftUI.State<Value>

struct BoardDock: View {
    @ObservedObject var model:LabModel
    var detached=false
    @Environment(\.openWindow) var openWindow
    @Environment(\.dismissWindow) var dismissWindow
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:10){
                Picker("板型", selection: Binding(
                    get: { model.inspectingSmartLock ? nil : Optional(model.viewerBoardProfile) },
                    set: { (profile: BoardProfile?) in
                        model.inspectingSmartLock = profile == nil
                        if let profile { model.switchViewerBoard(profile) }
                    }
                )) {
                    Text("F407").tag(Optional(BoardProfile.xyd407))
                    Text("F103").tag(Optional(BoardProfile.mini103))
                    Text("XYD SmartLock V2.3").tag(BoardProfile?.none)
                }.labelsHidden().frame(width: model.inspectingSmartLock ? 180 : 90)
                if model.inspectingSmartLock {
                    Spacer()
                } else {
                    Menu {
                        ForEach(["立体", "正面", "背面", "俯视", "放大", "缩小"], id: \.self) { name in
                            Button(name) { model.cameraAction = name; model.cameraRevision += 1 }
                        }
                        Toggle("显示排针名称（悬停查看状态）", isOn: $model.showPins)
                        Toggle("高亮已接线引脚", isOn: $model.highlightPins)
                    } label: { Label("视角", systemImage: "cube") }.fixedSize()
                    if model.viewerBoardProfile == .xyd407 {
                        Toggle("杜邦线", isOn: $model.showJumpers)
                            .toggleStyle(.button).controlSize(.small)
                            .help("点模块名切换连线，点信号名查看寄存器")
                    }
                    TextField("搜引脚", text: $model.viewerPinSearch)
                        .textFieldStyle(.roundedBorder).frame(width: 78).controlSize(.small)
                        .help("按 GPIO 或引脚名高亮三维排针（如 PC13 / PA9）")
                    Spacer()
                    if model.viewerBoardProfile == .xyd407 {
                        Toggle(isOn: $model.boardProbeMode) {
                            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        }.toggleStyle(.button).help("点选板上 LED、按键或蜂鸣器添加探针")
                    }
                }
                Button{if detached{model.detached=false;dismissWindow(id:"board-window")}else{model.detached=true;openWindow(id:"board-window")}} label:{Label(detached ? "停靠":"独立窗口",systemImage:detached ? "rectangle.inset.filled":"macwindow.on.rectangle")}.buttonStyle(.plain).font(.caption.weight(.medium)).padding(7)
            }.padding(8).studioGlass().padding(8)
            if model.inspectingSmartLock {
                SmartLockScene().frame(maxWidth: .infinity, maxHeight: .infinity)
                Text("F401 · 实板 V2.51 / 图纸 V2.3 · 仅查看模型，固件目标不变")
                    .font(.caption).padding(8)
            } else {
                BoardSceneView(model:model,duration:model.duration).frame(maxWidth:.infinity,maxHeight:.infinity)
                if model.viewerBoardProfile == .xyd407 {
                    if model.showJumpers && model.jumperModule == nil {
                        Button("前往「我的模块」接入模块") {
                            model.select(.modules)
                            if detached { openWindow(id: "workbench") }
                        }.padding(.vertical, 6)
                    } else if model.modules.contains(where:{$0.enabled}) {
                        HStack(spacing: 8) {
                            Text(model.showJumpers ? "切换连线" : "已接入").font(.caption).foregroundStyle(.secondary)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 7) {
                                    ForEach(model.modules.filter(\.enabled)) { module in
                                        Button {
                                            model.selectedModule = module.id
                                            if !model.showJumpers {
                                                model.moduleFocus += 1
                                                if detached { openWindow(id: "workbench") }
                                            }
                                        } label: {
                                            Label(module.name, systemImage: model.jumperModule?.id == module.id
                                                  ? "checkmark.circle.fill" : module.kind.icon).font(.caption)
                                        }
                                        .buttonStyle(.bordered).controlSize(.small)
                                        .help(module.wiring)
                                    }
                                }
                            }
                        }.padding(.horizontal, 12).padding(.vertical, 6)
                    }
                }
                ViewThatFits(in:.horizontal){
                    HStack(spacing:10){signals;Spacer();if model.viewerBoardProfile == .xyd407 { sound;duration }}
                    VStack(alignment:.leading,spacing:8){signals;if model.viewerBoardProfile == .xyd407 { HStack{sound;duration} }}
                }.font(.caption.monospaced()).padding(10).background(Studio.surface)
            }
        }.background { StudioBackdrop() }
    }
    @ViewBuilder var signals:some View{
        if model.viewerBoardProfile == .xyd407 {
            HStack(spacing:8){ForEach(Board.leds.indices,id:\.self){i in indicator("L\(i+1)",model.snapshot?.leds[i] == true,color:.blue)};indicator("BEEP",model.snapshot?.buzzer == true,color:.orange)}
        } else {
            HStack(spacing:8){
                indicator("PC13", model.boardViewerState.ledStates.first == true, color: .blue)
                indicator("PWR", model.powered, color: .green)
                Text("Blue Pill 近似三维 · 22.86×53.34 mm").foregroundStyle(.secondary)
            }
        }
    }
    func indicator(_ label:String,_ on:Bool,color:Color)->some View{HStack(spacing:3){Circle().fill(on ? color : Color.gray.opacity(0.35)).frame(width:7,height:7);Text(label).foregroundStyle(.secondary)}}
    var sound:some View{Button{model.mute.toggle()}label:{Image(systemName:model.mute ? "speaker.slash":"speaker.wave.2")}.help("蜂鸣器声音开关")}
    var duration:some View{Picker("按键时长",selection:$model.duration){Text("短按 60 ms").tag(60);Text("长按 500 ms").tag(500)}.labelsHidden().fixedSize()}
}
enum WorkspaceTab: String, CaseIterable, Identifiable, Codable {
    case board = "开发板", modules = "我的模块", instruments = "虚拟仪器", serial = "串口助手"
    case debug = "寄存器调试", circuits = "板载电路", pins = "引脚资源", project = "实验工程"
    var id: Self { self }
    var icon: String {
        switch self {
        case .board: return "cpu"
        case .modules: return "puzzlepiece.extension"
        case .instruments: return "waveform"
        case .serial: return "terminal"
        case .debug: return "memorychip"
        case .circuits: return "point.3.connected.trianglepath.dotted"
        case .pins: return "cable.connector"
        case .project: return "folder"
        }
    }
}

extension LabModel {
    var page: WorkspaceTab { WorkspaceTab(rawValue: workspace.page) ?? .modules }
    func select(_ tab: WorkspaceTab) {
        if tab == .serial && page != .serial {
            lastWorkspaceTab = page
            lastWorkspaceLayout = workspace.layout
        }
        if workspace.layout == .focus && tab != .instruments { workspace.layout = .standard }
        workspace.page = tab.rawValue
    }
    func closeSerial() {
        if lastWorkspaceLayout == .focus && lastWorkspaceTab == .instruments {
            layout(.focus)
        } else {
            select(lastWorkspaceTab)
        }
    }
    func layout(_ value: WorkspaceLayout) {
        workspace.layout = value
        if value == .focus { select(.instruments) }
        if value == .linked && page == .board { select(.modules) }
    }
}
