import AppKit
import LabCore
import SwiftUI

enum Circuit: String, CaseIterable, Identifiable {
    case keys="按键与指示灯", memory="EEPROM / NOR / TF", lcd="TFT 显示与触摸", usb="USB FS 设备", bridge="串口与 Wi-Fi 接口", power="供电、启动与复位", headers="扩展排针", debug="JTAG / SWD"
    var id:Self{self}
    var icon:String{
        switch self{case .keys:return "switch.2";case .memory:return "sdcard";case .lcd:return "display";case .usb:return "cable.connector";case .bridge:return "arrow.left.arrow.right";case .power:return "power";case .headers:return "square.grid.3x3";case .debug:return "cpu"}
    }
    var subtitle:String {
        switch self{case .keys:return "K1–K5 · L1–L4 · BEEP";case .memory:return "U5 · U7 · U12";case .lcd:return "U3 · FSMC / 触摸 SPI";case .usb:return "J7 · PA11 / PA12";case .bridge:return "U9 · J8 / J9 / J10";case .power:return "J3 / J4 · U6 / U8 · BOOT";case .headers:return "P1 / P2 · J1 / J2 / J11 / J12";case .debug:return "J6 · Cortex-M4"}
    }
}
struct CircuitsPane:View {
    @StudioState private var rtc="—"
    @ObservedObject var model:LabModel
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14){
                HStack {
                    Text("板载电路").font(.title2.bold());Spacer()
                    Button{if let u=Board.asset("Schematic","png"){NSWorkspace.shared.open(u)}}label:{Label("查看原理图",systemImage:"doc.richtext")}
                }
                if let c=model.circuit {
                    Button{model.circuit=nil}label:{Label("全部电路",systemImage:"chevron.left")}.buttonStyle(.borderless)
                    VStack(alignment:.leading,spacing:13){
                        Label(c.rawValue,systemImage:c.icon).font(.title3.bold())
                        Text(c.subtitle).font(.caption.monospaced()).foregroundStyle(.secondary)
                        Divider()
                        switch c{
                        case .keys:keys
                        case .memory:StoragePanel(model:model)
                        case .lcd:LCDPanel(model:model)
                        case .usb:USBPanel(model:model)
                        case .bridge:bridge
                        case .power:power
                        case .headers:HeaderPins(model:model)
                        case .debug:DebugPanel(model:model)
                        }
                    }.panelCard()
                }else{
                    VStack(spacing:0){
                        ForEach(Circuit.allCases){c in
                            Button {model.circuit=c} label:{
                                HStack(spacing:13){Image(systemName:c.icon).font(.title3).foregroundStyle(Studio.accent).frame(width:36,height:36).background(Studio.accent.opacity(0.10),in:RoundedRectangle(cornerRadius:8))
                                    VStack(alignment:.leading,spacing:4){Text(c.rawValue).font(.headline);Text(c.subtitle).font(.caption.monospaced()).foregroundStyle(.secondary)};Spacer();Image(systemName:"chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)}
                                .contentShape(Rectangle()).padding(.vertical,10)
                            }.buttonStyle(.plain)
                            if c != Circuit.allCases.last{Divider()}
                        }
                    }.panelCard()
                }
            }.padding(18).frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    var keys:some View {
        VStack(alignment:.leading,spacing:10){
            ForEach(Board.keys.indices,id:\.self){i in
                HStack{Text("K\(i+1)  \(Board.keys[i].pin.description)").monospaced();Spacer();Text(i==0 ? "高有效":"低有效").foregroundStyle(.secondary);Button("按下"){model.pulse(Board.keys[i],milliseconds:model.duration)}.disabled(!model.available || model.busy)}
            }
            Divider()
            ForEach(Board.leds.indices,id:\.self){i in HStack{Text("LED\(i+1)  PC\(i+4)").monospaced();Spacer();Text((model.snapshot?.leds[i] ?? nil).map{$0 ? "亮":"灭"} ?? "未驱动").foregroundStyle(.secondary)}}
            Divider()
            Toggle("蜂鸣器声音 · PE0",isOn:Binding(get:{!model.mute},set:{model.mute = !$0}))
            Text("PE0 高电平经 S8050 驱动蜂鸣器。K5 连接 NRST。").font(.caption).foregroundStyle(.secondary)
            Button("按 K5 复位"){model.load(start:model.isRunning,fresh:true)}.disabled(!model.available || model.busy)
        }
    }
    var bridge:some View {
        VStack(alignment:.leading,spacing:12){
            Text("CH340C · J8").font(.headline)
            Toggle("CH340 TX → PA10 / USART1_RX",isOn:$model.bridgeTX)
            Toggle("PA9 / USART1_TX → CH340 RX",isOn:$model.bridgeRX)
            Text("串口桥已收 \(model.received[0]) B，已发 \(model.sent[0]) B。").font(.caption.monospaced())
            Divider();Text("J10 · USART2").font(.headline);Text("1  PA3 / RX     2  PA2 / TX     3  GND").font(.caption.monospaced())
            Text("J9 · Wi-Fi 插座").font(.headline)
            Text("1  PA3 / RX     2  GND     3  PA1     4  PC0\n5  PE1            6  PC1     7  3V3     8  PA2 / TX").font(.caption.monospaced())
            Text("J9 与 J10 共用 USART2。在模块页添加 UART 终端即可手动收发 Wi-Fi 模组的串口字节。").font(.callout).foregroundStyle(.secondary)
            SerialPane(model:model,uart:2,fields:model.terminals[2 - 1]).frame(height:170)
        }
    }
    var power:some View {
        VStack(alignment:.leading,spacing:12){
            Toggle("J3 主电源 · L6 绿灯",isOn:Binding(get:{model.powered},set:{on in model.powered=on;if !on && model.available{ model.stop() }})).disabled(model.busy)
            Text("J4 VBUS → F1 → J3 → +5 V → U8 稳压 → +3.3 V").font(.caption.monospaced())
            Divider()
            Picker("BOOT 跳线",selection:$model.boot){ForEach(BoardBoot.allCases){b in Text(b.rawValue).tag(b)}}.pickerStyle(.segmented).disabled(model.available || model.busy)
            Text(model.boot.straps).monospaced()
            if model.boot == .rom{Button(model.romURL?.lastPathComponent ?? "选择引导 ROM…"){model.chooseROM()}.disabled(model.available || model.busy)}
            Text("Flash 和 SRAM 模式需要相应链接地址的固件。系统 ROM 模式从所选镜像启动。").font(.caption).foregroundStyle(.secondary)
            Divider()
            Toggle("U6 · 安装备份电池",isOn:Binding(get:{model.battery},set:{v in model.battery=v;if !v{try? FileManager.default.removeItem(at:model.mediaFolder.appendingPathComponent("backup.json"))}})).disabled(model.available || model.busy)
            HStack{Button("读取 RTC"){model.boardAction({try $0.rtcStatus()}){rtc=$0}}.disabled(!model.available || model.busy);Text(rtc).font(.caption.monospaced())}
            Text("安装时，停止仿真保存 RTC 日历和备份寄存器；移除后清空备份。外部高速晶振接 PH0/PH1，低速晶振接 PC14/PC15。").font(.caption).foregroundStyle(.secondary)
        }
    }
}
struct StoragePanel:View {
    @ObservedObject var model:LabModel
    var chip: MediaChip { model.storageChip }
    @StudioState var offset="00"
    @StudioState var dump=""
    @StudioState var sdioSnap: SDIOSnapshot?
    @StudioState var fatReport: FatFsReport?
    var body:some View{VStack(alignment:.leading,spacing:12){
        Picker("器件",selection:$model.storageChip){ForEach(MediaChip.allCases){Text($0.rawValue).tag($0)}}.pickerStyle(.segmented).onChange(of:chip){_,_ in dump="";offset="00"}
        if chip == .eeprom{Text("256 B · I²C1 · SCL PB6 / SDA PB7").monospaced()}
        if chip == .nor{Text("\(model.norModel.capacityMB) MiB · SPI1 · /CS PB14 · SCK PA5 / MISO PA6 / MOSI PA7").monospaced()}
        if chip == .card{
            Text("SDIO · CMD PD2 / CLK PC12 / D0–D3 PC8–PC11 · DMA2 Stream3/6 Ch4").font(.caption.monospaced())
            Picker("固件驱动接口",selection:$model.cardSPI){Text("SDIO (含 DMA)").tag(false);Text("GPIO 模拟 SPI").tag(true)}.pickerStyle(.segmented).disabled(model.available || model.busy)
            if model.cardSPI{Text("CS PC11 · SCK PC12 · DI PD2 · DO PC8").font(.caption.monospaced())}
            Picker("容量与镜像",selection:$model.sdCapacity){
                ForEach(MicroSDCapacity.allCases){ cap in Text(cap.title).tag(cap) }
            }.disabled(model.available || model.busy).onChange(of: model.sdCapacity){_,_ in fatReport = nil; sdioSnap = nil}
            Text("\(model.sdCapacity.cardTypeLabel) · 镜像 \(model.sdCapacity.imageFilename)").font(.caption.monospaced()).foregroundStyle(.secondary)
            Toggle("插入 microSD / TF 卡",isOn:$model.cardInserted).disabled(model.available || model.busy)
            HStack{
                Button("导入卡镜像…"){model.cardFile(export:false)}
                Button("导出卡镜像…"){model.cardFile(export:true)}
                Button("重新格式化"){model.reformatSDCard(); fatReport = try? model.inspectLocalFatFs()}
            }.disabled(model.available || model.busy)
            Text("大容量镜像采用稀疏文件存储，支持 32 MiB FAT16 及 128 MiB–16 GiB FAT32（SDHC）。更换介质请先停止仿真。").font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack{
                Text("SDIO DMA 实时状态").font(.headline)
                Spacer()
                Button("刷新状态"){
                    model.boardAction({ try $0.sdioSnapshot() }){ sdioSnap = $0 }
                }.disabled(!model.available || model.busy || model.cardSPI)
            }
            if let s = sdioSnap {
                VStack(alignment:.leading,spacing:4){
                    Text("状态 \(s.cardState.label) · \(s.highCapacity ? "SDHC" : "SDSC") \(s.capacityText) · 总线 \(s.busWidth.label) · 最近 CMD\(s.lastCommand)").font(.caption.monospaced())
                    Text("块读 \(s.readBlocks) / 块写 \(s.writeBlocks) · DMA RX \(s.dmaRxBlocks) 块 (\(s.dmaRxBytes) B) · DMA TX \(s.dmaTxBlocks) 块 (\(s.dmaTxBytes) B)").font(.caption.monospaced())
                    Text("最近 LBA \(s.lastLBA) · DCTRL 0x\(String(format:"%08X",s.dctrl)) · STA 0x\(String(format:"%08X",s.sta)) · 错误 \(s.errorCount)").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            } else {
                Text("运行 SDIO 固件后点击「刷新状态」可观察 DMA2 传输计数、总线位宽与 LBA。").font(.caption).foregroundStyle(.secondary)
            }
            Divider()
            HStack{
                Text("FatFs 文件系统验证").font(.headline)
                Spacer()
                Button("验证 FatFs"){
                    do {
                        if model.available {
                            model.boardAction({ try $0.inspectFatFs() }){ fatReport = $0 }
                        } else {
                            fatReport = try model.inspectLocalFatFs()
                        }
                    } catch { model.report(error) }
                }.disabled(model.busy || !model.cardInserted)
                Button("写入 HELLO.TXT"){
                    do {
                        let sample = Data("STM32F407 Studio FatFs SDIO DMA Test\r\n".utf8)
                        fatReport = try model.writeSDTestFile(name: "HELLO.TXT", content: sample)
                    } catch { model.report(error) }
                }.disabled(model.available || model.busy || !model.cardInserted)
            }
            if let r = fatReport {
                VStack(alignment:.leading,spacing:4){
                    Text(r.summaryLine).font(.caption.monospaced()).foregroundStyle(r.isValid ? .green : .orange)
                    Text("卷标「\(r.volumeLabel)」· FAT\(r.fatCount) 副本\(r.fatCopiesConsistent ? "一致" : "不一致") · FSInfo \(r.fsInfoValid ? "有效" : "异常") · 总簇数 \(r.totalClusters)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    if !r.rootEntries.isEmpty {
                        ForEach(r.rootEntries.prefix(8)){ entry in
                            Text("  \(entry.isDirectory ? "[DIR]" : "[FILE]") \(entry.name)  (\(entry.sizeBytes) B, 起始簇 \(entry.firstCluster))").font(.caption.monospaced())
                        }
                    } else {
                        Text("  根目录当前无文件，可点击「写入 HELLO.TXT」或由固件经 FatFs 创建。").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(r.issues, id: \.self){ issue in
                        Text("  ⚠ \(issue)").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        }
        if chip != .card { StorageInspector(model: model, chip: chip).id(chip).id(model.mediaFolder) } else {
        Divider();HStack{Text("偏移  0x");TextField("00",text:$offset).frame(width:85);Button("读取 16 字节"){
            guard let n=Int(offset,radix:16) else{model.report(LabFailure("请输入十六进制偏移。"));return}
            model.boardAction({try $0.inspectMedia(chip,offset:n,count:16)}){d in dump=d.map{String(format:"%02X",$0)}.joined(separator:" ")}
        }.disabled(!model.available || model.busy)}
        Text(dump.isEmpty ? "载入固件后可读取介质内容。":dump).font(.callout.monospaced()).textSelection(.enabled)
        }
    }}
}
struct LCDPanel:View {
    @ObservedObject var model:LabModel
    @StudioState private var last=Date.distantPast
    var body:some View {VStack(alignment:.leading,spacing:10){
        Text("虚拟屏 ILI9341 · 240 × 320").font(.headline)
        GeometryReader{g in
            ZStack{Color.black;if let image=model.panelImage{Image(nsImage:image).resizable().interpolation(.none)}}
                .contentShape(Rectangle()).gesture(DragGesture(minimumDistance:0).onChanged{v in
                    if Date().timeIntervalSince(last)>0.04{last=Date();model.touchPanel(x:Int(v.location.x/g.size.width*4095),y:Int(v.location.y/g.size.height*4095),down:true)}
                }.onEnded{_ in last = .distantPast;model.touchPanel(x:0,y:0,down:false)})
        }.aspectRatio(0.75,contentMode:.fit).frame(maxHeight:320)
        Text("固件通过 FSMC 写屏。拖动屏幕可输入 XPT2046 触点。").font(.callout)
        Text("NE1 PD7 · A16 PD11 · WR PD5 · RD PD4 · BL PB15\nT_CS PC13 · SCK PB0 · MOSI PE6 · MISO PE5 · PEN PB1").font(.caption.monospaced()).textSelection(.enabled)
    }.task{while !Task.isCancelled{await model.refreshDisplay();try? await Task.sleep(for:.milliseconds(450))}}}
}
struct USBPanel:View {
    @ObservedObject var model:LabModel
    @StudioState var status="等待连接"
    @StudioState var packet="41"
    @StudioState var endpoint=1
    var body:some View{VStack(alignment:.leading,spacing:11){
        Text("虚拟 USB 主机 · OTG FS").font(.headline)
        Text("J7 连接 PA11/D− 和 PA12/D+。运行具有 USB 设备栈的固件后，依次请求描述符、分配地址并选择配置。").font(.callout)
        HStack{Button("连接"){send(.attach)};Button("设备描述符"){send(.deviceDescriptor)};Button("配置描述符"){send(.configurationDescriptor)}}
        HStack{Button("设地址 1"){send(.address)};Button("设配置 1"){send(.configuration)};Button("查询响应"){send(.status)}}
        Divider();Stepper("端点 \(endpoint)",value:$endpoint,in:1...15)
        HStack{TextField("HEX，例如 41 42",text:$packet);Button("发 OUT"){do{send(.write(endpoint,try LineEnding.none.encode(packet,hexMode:true)))}catch{model.report(error)}};Button("读 IN"){send(.read(endpoint))}}
        Text(status).font(.caption.monospaced()).textSelection(.enabled)
    }.disabled(!model.available || model.busy).task{
        while !Task.isCancelled {
            try? await Task.sleep(for:.milliseconds(550))
            if model.available && !model.busy {
                do{let v=try await model.worker.run{s in try s?.usb(.status)};if let v{status=v}}catch{if model.available{model.report(error)}}
            }
        }
    }}
    func send(_ action:USBAction){model.boardAction({try $0.usb(action)}){status=$0}}
}
struct DebugPanel:View {
    @ObservedObject var model:LabModel
    @StudioState var registers:[String:UInt32]=[:]
    var body:some View {VStack(alignment:.leading,spacing:11){
        Text("J6 · 20 针调试口").font(.headline);Text("SWDIO PA13 · SWCLK PA14 · TDI PA15 · TDO PB3 · nTRST PB4 · NRST").font(.caption.monospaced())
        Text("通过 Renode 调试内核，暂停后可单步执行并查看寄存器。").font(.callout)
        HStack{Button("暂停"){model.pause()}.disabled(!model.isRunning);Button("单步"){model.step()}.disabled(model.isRunning);Button("读取内核寄存器"){model.boardAction({try $0.debugRegisters()}){registers=$0}}}.disabled(!model.available || model.busy)
        ForEach(["PC","SP","LR","R0","R1","R2","R3"],id:\.self){k in HStack{Text(k);Spacer();Text(registers[k].map(hex) ?? "—")}.font(.callout.monospaced())}
    }}
}
struct HeaderPins:View {
    @ObservedObject var model:LabModel
    @StudioState var group="P1"
    @StudioState var filter=""
    @StudioState var levels:[String:Bool]=[:]
    static let wiring=[
        "P1":"PE1 PE0 PB9 PB8 PB7 PB6 PB5 PB4 PB3 PD7 PD6 PD5 PD4 PD3 PD2 PD1 PD0 PC12 PC11 PC10 PA15 PA14 PA13 PA12 PA11 PA10 PA9 PA8 PC9 PC8 PC7 PC6 PD15 PD14 PD13 PD12 PD11 PD10 PD9 PD8 PB15 PB14 PB13 PB12",
        "P2":"PE3 PE2 PE5 PE4 PC13 PE6 GND GND 3V3 3V3 PC1 PC0 PC3 PC2 PA1 PA0 PA3 PA2 PA5 PA4 PA7 PA6 PC5 PC4 PB1 PB0 PE7 PB2 PE9 PE8 PE11 PE10 PE13 PE12 PE15 PE14 PB11 PB10 5V 5V GND GND 3V3 3V3",
        "J11":"PB10 PB11 GND","J12":"PC2 PC3 PB13 PB12 GND",
        "U3":"PD7 PD11 PD5 PD4 NRST PD14 PD15 PD0 PD1 PE7 PE8 PE9 PE10 PE11 PE12 PE13 PE14 PE15 PD8 PD9 PD10 GND PB15 3V3 3V3 GND GND 5V PE5 PE6 PB1 NC PC13 PB0"
    ]
    var pins:[String]{(Self.wiring[group] ?? "").split(separator:" ").map(String.init)}
    var body:some View{VStack(alignment:.leading,spacing:10){
        Text("J1 / J2 电源排针提供 3.3 V、5 V 和 GND。").font(.callout)
        Picker("插座",selection:$group){ForEach(["P1","P2","J11","J12","U3"],id:\.self){Text($0).tag($0)}}.pickerStyle(.segmented)
        if group=="J11" {Text("1 SCL · 2 SDA · 3 GND").font(.caption.monospaced())}
        if group=="J12" {Text("1 MISO · 2 MOSI · 3 SCK · 4 CS · 5 GND").font(.caption.monospaced())}
        HStack{TextField("查找引脚，例如 PC4",text:$filter);Button("采样"){let list=pins.compactMap(Pin.init);model.boardAction({try $0.pins(list)}){levels=$0}}.disabled(!model.available || model.busy)}
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],alignment:.leading){
            ForEach(pins.indices.filter{filter.isEmpty || pins[$0].localizedCaseInsensitiveContains(filter)},id:\.self){i in HStack{Text(String(format:"%02d",i+1)).foregroundStyle(.secondary);Text(pins[i]);Spacer();if let pin=Pin(pins[i]) {
                    Button { model.probe(pin) } label: { Image(systemName: "plus.circle") }
                        .buttonStyle(.borderless).help("将 \(pin.description) 添加到仪器")
                };Text(levels[pins[i]].map{$0 ? "H":"L"} ?? "").foregroundStyle(Studio.accent)}.font(.caption.monospaced()).padding(4)}
        }
    }}
}

