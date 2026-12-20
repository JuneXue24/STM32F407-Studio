using System;
using System.Collections.Generic;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.SD;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.GPIOPort;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Active-low CS and mode-0 GPIO clock used by the TF socket's alternate SPI wiring.
    public sealed class XYDSdSpi : IPeripheral, IGPIOReceiver, IDisposable
    {
        public XYDSdSpi(){Reset();}
        public void UseFile(string imageFile, long capacity) {
            card=new SDCard(imageFile,capacity,persistent:true,spiMode:true); Reset();
        }
        private SDCard card;
        public GPIO Miso {get;}=new GPIO();
        private int bits, incoming, outgoing;
        private bool selected, clock, data;
        public void Reset(){card?.Reset();selected=false;clock=data=false;bits=incoming=0;outgoing=255;Miso.Set(true);}
        public void OnGPIO(int pin,bool value) {
            if(pin==0){
                if(selected && value)card?.FinishTransmission();
                selected=!value;bits=incoming=0;outgoing=255;Miso.Set(true);return;
            }
            if(pin==1){data=value;return;}
            if(pin!=2)return;
            if(selected && !clock && value) {
                incoming=(incoming<<1)|(data?1:0);
                if(++bits==8){outgoing=card?.Transmit((byte)incoming)??255;bits=incoming=0;}
            }
            if(selected && clock && !value)Miso.Set((outgoing&(128>>bits))!=0);
            clock=value;
        }
        public void Dispose(){card?.Dispose();}
    }
    // 精确建模 GPIOB（含 PB6/PB7 软 I²C）的推挽/开漏、内部/外部上下拉、外部驱动与推挽冲突解析，
    // 同时避免把从机 SDA 拉低回灌到主机输出路径而误触发虚假 START。
    [AllowedTranslations(AllowedTranslation.WordToDoubleWord)]
    public sealed class XYDPortB : STM32_GPIOPort, IDoubleWordPeripheral
    {
        public XYDPortB(IMachine machine, uint modeResetValue = 0, uint outputSpeedResetValue = 0,
            uint pullUpPullDownResetValue = 0, uint numberOfAFs = 16, List<List<int>> invertedAFPins = null)
            : base(machine, modeResetValue, outputSpeedResetValue, pullUpPullDownResetValue, numberOfAFs, invertedAFPins)
        {
            InitBoardPulls();
        }

        private uint otyper;
        private uint pupdr;
        // 外部强驱动：-1 = 拉低，0 = 高阻释放，+1 = 强驱高
        private readonly int[] extDrive = new int[16];
        // 来自 OnGPIO（例如 softEEPROM.SDA）的开漏从机拉低标志
        private readonly bool[] slaveLow = new bool[16];
        // 板上/外部上下拉：-1 = 下拉，0 = 悬空无上下拉，+1 = 上拉（PB6/PB7 默认 4.7k 上拉）
        private readonly int[] extPull = new int[16];
        private readonly int[] conflictCounts = new int[16];
        private readonly bool[] lastResolvedLevel = new bool[16];

        private void InitBoardPulls()
        {
            for(int i = 0; i < 16; i++)
            {
                extDrive[i] = 0;
                slaveLow[i] = false;
                extPull[i] = (i == 6 || i == 7) ? 1 : 0;
                conflictCounts[i] = 0;
                lastResolvedLevel[i] = (i == 6 || i == 7);
            }
        }

        public override void Reset()
        {
            base.Reset();
            otyper = 0;
            pupdr = 0;
            InitBoardPulls();
        }

        public void SetExternalPull(int pin, int pull)
        {
            if(pin < 0 || pin >= 16) return;
            extPull[pin] = pull > 0 ? 1 : (pull < 0 ? -1 : 0);
            EvaluatePin(pin, recordConflict: false, propagate: true);
        }

        public void SetExternalDrive(int pin, int drive)
        {
            if(pin < 0 || pin >= 16) return;
            extDrive[pin] = drive > 0 ? 1 : (drive < 0 ? -1 : 0);
            EvaluatePin(pin, recordConflict: true, propagate: true);
        }

        public override void OnGPIO(int number, bool value)
        {
            if(number >= 0 && number < 16)
            {
                // softEEPROM.SDA 为开漏从机输出：false 表示拉低，true 表示释放
                slaveLow[number] = !value;
                EvaluatePin(number, recordConflict: true, propagate: false);
            }
            base.OnGPIO(number, value);
        }

        public new void WriteDoubleWord(long offset, uint value)
        {
            base.WriteDoubleWord(offset, value);
            if(offset == 0x04) otyper = value & 0xFFFFu;
            else if(offset == 0x0C) pupdr = value;

            if(offset == 0x00 || offset == 0x04 || offset == 0x0C || offset == 0x14 || offset == 0x18)
            {
                // 对 PB6/PB7 及存在外部驱动/冲突的引脚即时评估总线状态
                for(int pin = 0; pin < 16; pin++)
                {
                    if(pin == 6 || pin == 7 || extDrive[pin] != 0 || slaveLow[pin])
                    {
                        EvaluatePin(pin, recordConflict: true, propagate: (offset == 0x04 || offset == 0x0C));
                    }
                }
            }
        }

        public new uint ReadDoubleWord(long offset)
        {
            uint value = base.ReadDoubleWord(offset);
            if(offset == 0x04) return otyper;
            if(offset == 0x0C) return pupdr;
            if(offset == 0x10)
            {
                // 逐位按真实电气模型修正 IDR（开漏释放看上拉/从机，浮空读 0，推挽冲突读 0）
                uint result = value;
                for(int pin = 0; pin < 16; pin++)
                {
                    bool managed = (pin == 6 || pin == 7 || extDrive[pin] != 0 || slaveLow[pin]
                        || ((otyper >> pin) & 1u) != 0);
                    if(!managed) continue;
                    var res = ComputeResolution(pin);
                    uint mask = 1u << pin;
                    if(res.effectiveHigh) result |= mask;
                    else result &= ~mask;
                }
                return result;
            }
            return value;
        }

        private struct Resolution
        {
            public int mode;
            public int otype;
            public int pupd;
            public bool odrHigh;
            public int mcuDrive;
            public int combinedExtDrive;
            public int extPullVal;
            public string state;
            public bool effectiveHigh;
        }

        private Resolution ComputeResolution(int pin)
        {
            uint moder = base.ReadDoubleWord(0x00);
            uint odr = base.ReadDoubleWord(0x14);
            int mode = (int)((moder >> (pin * 2)) & 3u);
            int otype = (int)((otyper >> pin) & 1u);
            int pupd = (int)((pupdr >> (pin * 2)) & 3u);
            bool odrHigh = ((odr >> pin) & 1u) != 0;

            int combinedExt = extDrive[pin];
            if(slaveLow[pin])
            {
                combinedExt = -1;
            }

            if(mode == 3)
            {
                return new Resolution {
                    mode = mode, otype = otype, pupd = pupd, odrHigh = odrHigh,
                    mcuDrive = 0, combinedExtDrive = combinedExt, extPullVal = extPull[pin],
                    state = "analog", effectiveHigh = false
                };
            }

            int mcuDrv = 0;
            if(mode == 1 || mode == 2)
            {
                if(otype == 1) mcuDrv = odrHigh ? 0 : -1;
                else mcuDrv = odrHigh ? 1 : -1;
            }

            string state;
            bool high;
            if((mcuDrv == 1 && combinedExt == -1) || (mcuDrv == -1 && combinedExt == 1))
            {
                state = "conflict";
                high = false;
            }
            else if(mcuDrv == -1 || combinedExt == -1)
            {
                state = "low";
                high = false;
            }
            else if(mcuDrv == 1 || combinedExt == 1)
            {
                state = "high";
                high = true;
            }
            else
            {
                bool hasUp = extPull[pin] > 0 || pupd == 1;
                bool hasDown = extPull[pin] < 0 || pupd == 2;
                if(hasUp && !hasDown) { state = "high"; high = true; }
                else if(hasDown && !hasUp) { state = "low"; high = false; }
                else { state = "floating"; high = false; }
            }

            return new Resolution {
                mode = mode, otype = otype, pupd = pupd, odrHigh = odrHigh,
                mcuDrive = mcuDrv, combinedExtDrive = combinedExt, extPullVal = extPull[pin],
                state = state, effectiveHigh = high
            };
        }

        private void EvaluatePin(int pin, bool recordConflict, bool propagate)
        {
            var res = ComputeResolution(pin);
            if(recordConflict && res.state == "conflict")
            {
                conflictCounts[pin]++;
            }
            if(propagate && lastResolvedLevel[pin] != res.effectiveHigh)
            {
                lastResolvedLevel[pin] = res.effectiveHigh;
                if(Connections.TryGetValue(pin, out var conn))
                {
                    conn.Set(res.effectiveHigh);
                }
            }
            else
            {
                lastResolvedLevel[pin] = res.effectiveHigh;
            }
        }

        public string PinWireSnapshot(int pin)
        {
            if(pin < 0 || pin >= 16) return "WIRE_ERR";
            var res = ComputeResolution(pin);
            uint afr = base.ReadDoubleWord(pin < 8 ? 0x20 : 0x24);
            int af = (int)((afr >> ((pin % 8) * 4)) & 0xFu);
            return $"WIRE_{pin} {res.mode} {res.otype} {res.pupd} {(res.odrHigh ? 1 : 0)} {(res.effectiveHigh ? 1 : 0)} {af} {res.mcuDrive} {res.combinedExtDrive} {res.extPullVal} {res.state} {conflictCounts[pin]}";
        }
    }

    // GPIO I2C and hardware I2C1 address the same on-board EEPROM and byte pointer.
    public sealed class XYDSoftI2C : IPeripheral, IGPIOReceiver
    {
        public XYDSoftI2C(XYDEeprom eeprom){ chip=eeprom;Reset(); }
        private readonly XYDEeprom chip;
        public GPIO SDA {get;}=new GPIO();
        private bool clock, data, active, addressed, reading, ack, ackSeen, expectAddress, sendDone;
        private int bits, value, outbound;
        private bool frameOpen;
        private int offset, pendingByte;
        private string phase, status;
        private readonly List<long> edges=new List<long>(9);
        private void Marker(string name)
        {
            chip.Wire(chip.WireTime()+" GPIO "+name+" -1 -1 NONE");
            edges.Clear();
        }
        private void Emit(int b, string kind, int cell, string reply)
        {
            if(edges.Count==9)
                chip.Wire(edges[0]+" GPIO "+kind+" "+b+" "+cell+" "+reply+" "+string.Join(",", edges));
            edges.Clear();
        }
        private void ReadNext()
        {
            offset=chip.Pointer;
            outbound=chip.ReadCells(1)[0];
        }
        private readonly List<byte> packet=new List<byte>();
        private void Commit(){if(addressed && !reading && packet.Count>0)chip.WriteCells(packet.ToArray());packet.Clear();}
        private void Start(){Commit();Marker(frameOpen?"RESTART":"START");frameOpen=true;active=true;expectAddress=true;addressed=reading=ack=ackSeen=sendDone=false;bits=value=0;SDA.Set(true);}
        public void Reset(){clock=data=true;frameOpen=active=addressed=reading=ack=false;edges.Clear();packet.Clear();SDA.Set(true);}
        public void OnGPIO(int pin,bool high){
            if(pin==1){
                if(clock && high!=data){
                    if(!high)Start();
                    else if(frameOpen){Commit();Marker("STOP");frameOpen=active=false;SDA.Set(true);}
                }
                data=high;return;
            }
            if(pin!=0 || clock==high)return;
            clock=high;
            if(!active)return;
            if(high){
                edges.Add(chip.WireTime());
                if(ack){ackSeen=true;Emit(pendingByte,phase,offset,status);return;}
                if(reading && addressed){
                    if(sendDone){
                        Emit(outbound,"READ",offset,data?"END":"ACK");
                        chip.MasterReply(data);
                        if(data){active=false;SDA.Set(true);}else{sendDone=false;bits=0;ReadNext();}
                    }
                    else bits++;
                    return;
                }
                value=(value<<1)|(data?1:0);
                if(++bits==8){
                    pendingByte=value;
                    if(expectAddress){
                        phase="ADDR";offset=-1;status=chip.AddressState(value>>1);
                        addressed=chip.AcceptAddress(value>>1);reading=addressed && (value&1)!=0;expectAddress=false;
                    }else if(addressed){
                        int n=packet.Count;
                        phase=n==0?"PTR":"WRITE";
                        offset=n==0 ? value : (packet[0]&248)|((packet[0]+n-1)&7);
                        status=n>0 && chip.WPHigh?"WP":n>0 && (packet[0]&7)+n>8?"WRAP":"ACK";
                        packet.Add((byte)value);
                    }else{
                        phase="IGNORED";offset=-1;status="NACK";
                    }
                    bits=value=0;ack=true;ackSeen=false;
                }
            }else if(ack){
                if(!ackSeen){SDA.Set(!addressed);return;}
                ack=false;SDA.Set(true);if(reading && addressed){ReadNext();SDA.Set((outbound&128)!=0);}
            }else if(reading && addressed){
                if(bits==8){sendDone=true;SDA.Set(true);}
                else SDA.Set((outbound&(128>>bits))!=0);
            }
        }
    }
}

