import AppKit
import LabCore
import SwiftUI

typealias StudioState<Value> = SwiftUI.State<Value>

enum Studio {
    static let ink=Color(red:0.08,green:0.15,blue:0.16)
    static let accent=Color(red:0.06,green:0.40,blue:0.35)
    static let paper=Color(red:0.96,green:0.96,blue:0.93)
    static let orange=Color(red:0.98,green:0.64,blue:0.32)
}
extension View {
    func panelCard()->some View {self.padding(15).frame(maxWidth:.infinity,alignment:.leading).background(.white.opacity(0.82),in:RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(Color.black.opacity(0.09),lineWidth:1))}
}
struct BoardDock: View {
    @ObservedObject var model:LabModel
    var detached=false
    @Environment(\.openWindow) var openWindow
    @Environment(\.dismissWindow) var dismissWindow
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:10){
                RoundedRectangle(cornerRadius:2).fill(Studio.orange).frame(width:4,height:31)
                VStack(alignment:.leading,spacing:3){Text("开发板").font(.title3.bold());Text("XYD-DEVB  /  STM32F407VGT6").font(.system(size:10,weight:.medium,design:.monospaced)).foregroundStyle(.white.opacity(0.65))}
                Spacer()
                Toggle(isOn: $model.boardProbeMode) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                }.toggleStyle(.button).help("点选板上 LED、按键或蜂鸣器添加探针")
                Button{if detached{model.detached=false;dismissWindow(id:"board-window")}else{model.detached=true;openWindow(id:"board-window")}}
                label:{Label(detached ? "停靠":"独立窗口",systemImage:detached ? "rectangle.inset.filled":"macwindow.on.rectangle")}.buttonStyle(.plain).font(.caption.weight(.medium)).padding(7)
            }.padding(.horizontal,16).padding(.vertical,13).foregroundStyle(.white).background(Studio.ink)
            BoardSceneView(model:model,duration:model.duration).frame(maxWidth:.infinity,maxHeight:.infinity)
            if model.modules.contains(where:{$0.enabled}) {
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:7){
                        Text("已接入").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ForEach(model.modules.filter(\.enabled)){m in Button{
                            model.moduleFocus+=1;if detached{openWindow(id:"workbench")}
                        }label:{Label(m.name,systemImage:m.kind.icon).font(.caption).foregroundStyle(Studio.accent)}
                            .buttonStyle(.bordered).controlSize(.small).help(m.wiring)}
                    }.padding(.horizontal,12).padding(.vertical,6)
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
            ViewThatFits(in:.horizontal){
                HStack(spacing:10){signals;Spacer();sound;duration}
                VStack(alignment:.leading,spacing:8){signals;HStack{sound;duration}}
            }.font(.caption.monospaced()).padding(10).background(Color.white)
        }.background(Studio.paper)
    }
    var signals:some View{HStack(spacing:8){ForEach(Board.leds.indices,id:\.self){i in indicator("L\(i+1)",model.snapshot?.leds[i] == true,color:.blue)};indicator("BEEP",model.snapshot?.buzzer == true,color:.orange)}}
    func indicator(_ label:String,_ on:Bool,color:Color)->some View{HStack(spacing:3){Circle().fill(on ? color : Color.gray.opacity(0.35)).frame(width:7,height:7);Text(label).foregroundStyle(.secondary)}}
    var sound:some View{Button{model.mute.toggle()}label:{Image(systemName:model.mute ? "speaker.slash":"speaker.wave.2")}.help("蜂鸣器声音开关")}
    var duration:some View{Picker("按键时长",selection:$model.duration){Text("短按 60 ms").tag(60);Text("长按 500 ms").tag(500)}.labelsHidden().fixedSize()}
}
enum WorkspaceTab:String,CaseIterable,Identifiable {
    case circuits="板载电路",modules="外接模块",serial="串口",debug="调试",instruments="仪器"
    var id:Self{self}
    var icon:String{switch self{case .circuits:return "cpu";case .modules:return "puzzlepiece.extension";case .serial:return "terminal";case .debug:return "waveform.path.ecg";case .instruments:return "waveform"}}
}

