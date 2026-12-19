using System;
using System.IO;
using System.Collections.Generic;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32DMA does not model CHSEL. Forward each ADC conversion once, only
    // to an enabled peripheral-to-memory stream pointing at ADC1_DR.
    public sealed class XYDADCRequest : IPeripheral, IGPIOReceiver
    {
        public XYDADCRequest(IMachine machine) { this.machine = machine; }
        private readonly IMachine machine;
        public GPIO Stream0 { get; } = new GPIO();
        public GPIO Stream4 { get; } = new GPIO();
        public void Reset() { Stream0.Unset(); Stream4.Unset(); }
        private bool Ready(uint address)
        {
            var bus = machine.SystemBus;
            return (bus.ReadDoubleWord(address) & 0xc1) == 1
                && bus.ReadDoubleWord(address + 8) == 0x4001204c
                && (bus.ReadDoubleWord(address + 4) & 0xffff) != 0;
        }
        public void OnGPIO(int number, bool value)
        {
            if(!value) return;
            if(Ready(0x40026410)) Stream0.Blink();
            else if(Ready(0x40026470)) Stream4.Blink();
        }
    }

    // STM32F407 SYSCFG external interrupt port multiplexer.
    public sealed class XYDSyscfg : IDoubleWordPeripheral, IKnownSize, IGPIOReceiver, INumberedGPIOOutput
    {
        public XYDSyscfg()
        {
            var lines = new Dictionary<int, IGPIO>();
            for(var pin = 0; pin < Pins; pin++)
            {
                lines.Add(pin, new GPIO());
            }
            Connections = lines;
        }

        public IReadOnlyDictionary<int, IGPIO> Connections { get; }
        public long Size => 0x400;

        public void OnGPIO(int number, bool value)
        {
            if(number < 0 || number >= levels.Length)
            {
                return;
            }
            levels[number] = value;
            var pin = number % Pins;
            if(Port(pin) == number / Pins)
            {
                Connections[pin].Set(value);
            }
        }

        public uint ReadDoubleWord(long offset)
        {
            var index = Index(offset);
            return index >= 0 ? configuration[index] : 0u;
        }

        public void WriteDoubleWord(long offset, uint value)
        {
            var index = Index(offset);
            if(index < 0)
            {
                return;
            }
            var previous = configuration[index];
            configuration[index] = value & 0xFFFF;
            for(var field = 0; field < 4; field++)
            {
                if(((previous ^ value) & (0xFu << (field * 4))) == 0)
                {
                    continue;
                }
                var pin = index * 4 + field;
                var port = Port(pin);
                Connections[pin].Set(port < Ports && levels[port * Pins + pin]);
            }
        }

        public void Reset()
        {
            Array.Clear(configuration, 0, configuration.Length);
            Array.Clear(levels, 0, levels.Length);
            foreach(var output in Connections.Values)
            {
                output.Unset();
            }
        }

        private int Port(int pin) => (int)((configuration[pin / 4] >> ((pin % 4) * 4)) & 0xF);
        private static int Index(long offset) => offset >= 8 && offset <= 20 && offset % 4 == 0 ? (int)((offset - 8) / 4) : -1;

        private const int Pins = 16;
        private const int Ports = 11;
        private readonly bool[] levels = new bool[Ports * Pins];
        private readonly uint[] configuration = new uint[4];
    }
}

namespace Antmicro.Renode.Peripherals.Lab
{
    using Antmicro.Renode.Peripherals.UART;

    // Host-side endpoint for an actual Renode UART, accessed through the private Monitor.
    public sealed class UARTCapture : IPeripheral
    {
        public UARTCapture(IMachine machine, IUART uart, XYDTrace trace, int txSource)
        {
            this.machine = machine;
            this.uart = uart;
            this.trace = trace;
            this.txSource = txSource;
            uart.CharReceived += Record;
        }

        // 方向脚编号 = 端口序号 × 16 + 位号。只在接入模块时采样 GPIO，
        // 不读取有副作用的 USART SR/DR，也不占用 GPIO 或 DMA 的监视点。
        public void Connect485(int driver, int receiver)
        {
            if(driver < 0 || driver >= 80 || receiver < 0 || receiver >= 80)
                throw new ArgumentOutOfRangeException();
            de = driver;
            nre = receiver;
        }

        private int Level(int pin)
        {
            uint port = 0x40020000u + (uint)(pin / 16) * 0x400u;
            int bit = pin % 16;
            if(((machine.SystemBus.ReadDoubleWord(port) >> (2 * bit)) & 3) != 1) return -1;
            return (int)((machine.SystemBus.ReadDoubleWord(port + 0x14) >> bit) & 1);
        }

        // 只允许外部节点在本机释放总线且接收器打开时发送。
        public void Inject485(string hex)
        {
            if(de < 0) throw new InvalidOperationException();
            foreach(byte value in Convert.FromHexString(hex))
            {
                int drive = Level(de);
                if(drive == 1) { lock(line) conflicts++; continue; }
                if(drive < 0 || Level(nre) != 0) { lock(line) blockedRx++; continue; }
                Receive485(value);
                lock(line) delivered++;
            }
        }

        private void Receive485(byte value)
        {
            trace.Bus(txSource + 1, value);
            uart.WriteChar(value);
        }

        public string Status485()
        {
            if(de < 0) return "LINE485_OFF";
            int drive = Level(de), receiver = Level(nre);
            lock(line)
            {
                return "LINE485_" + drive + " " + receiver + " " + sent + " " + delivered
                    + " " + blockedTx + " " + blockedRx + " " + conflicts + " " + echoes
                    + " " + (line.Count == 0 ? "-" : Convert.ToHexString(line.ToArray()));
            }
        }

        private readonly IMachine machine;
        private int de = -1, nre = -1;
        private long sent, delivered, blockedTx, blockedRx, conflicts, echoes;
        private readonly Queue<byte> line = new Queue<byte>();

        public void Inject(string hex)
        {
            var bytes = Convert.FromHexString(hex);
            foreach(var value in bytes)
            {
                trace.Bus(txSource + 1, value);
                uart.WriteChar(value);
            }
        }

        // The monitor returns only metadata. Large binary bursts never pass through
        // the interactive console's line editor or the text decoder.
        public string DrainBuffer()
        {
            lock(received)
            {
                if(received.Count == 0) return "BUFFER_0 0";
                var root = Environment.GetEnvironmentVariable("XYD_SESSION_ROOT");
                var path = Path.Combine(root, txSource == 256 ? "rx1.bin" : "rx2.bin");
                File.WriteAllBytes(path, received.ToArray());
                var report = "BUFFER_" + received.Count + " " + lost;
                received.Clear();
                lost = 0;
                return report;
            }
        }

        public void Reset()
        {
            lock(received)
            {
                received.Clear();
                lost = 0;
            }
            lock(line)
            {
                line.Clear();
                sent = delivered = blockedTx = blockedRx = conflicts = echoes = 0;
            }
        }

        private long lost;
        private void Record(byte value)
        {
            trace.Bus(txSource, value);
            lock(received)
            {
                if(received.Count == 131072)
                {
                    received.Dequeue();
                    lost++;
                }
                received.Enqueue(value);
            }
            // 保留 MCU 侧原始字节。只把 DE 高时的字节计入 A/B 侧历史。
            if(de < 0) return;
            if(Level(de) != 1) { lock(line) blockedTx++; return; }
            bool echo = Level(nre) == 0;
            lock(line)
            {
                if(line.Count == 32) line.Dequeue();
                line.Enqueue(value);
                sent++;
                if(echo) echoes++;
            }
            if(echo) Receive485(value);
        }

        private readonly IUART uart;
        private readonly XYDTrace trace;
        private readonly int txSource;
        private readonly Queue<byte> received = new Queue<byte>();
    }
}

namespace Antmicro.Renode.Peripherals.Lab
{
    using Antmicro.Renode.Peripherals.DMA;
    using Antmicro.Renode.Peripherals.Timers;
    using Antmicro.Renode.Time;
    using Antmicro.Renode.Peripherals.UART;

    // UART RX uses the native DMA copy and TC IRQ. Timed TX, SRAM copy and
    // supplemental flags share each stream's NVIC input with its native IRQ.
    public sealed class XYDSerialDMA : IPeripheral, IGPIOReceiver, INumberedGPIOOutput
    {
        public XYDSerialDMA(IMachine machine, STM32DMA dma, STM32_UART uart, XYDTrace trace, int port)
        {
            this.machine = machine;
            this.dma = dma;
            this.uart = uart;
            this.trace = trace;
            controller = 3-port;
            tx = port==1 ? 7 : 6;
            var lines = new Dictionary<int,IGPIO>();
            for(int i=0;i<8;i++) lines.Add(i,new GPIO());
            Connections=lines;
            streams = port == 1 ? new[] { 2, 5 } : new[] { 5 };
            dr = port == 1 ? 0x40011004u : 0x40004404u;
        }

        public void Attach()
        {
            machine.SystemBus.SetHookBeforePeripheralWrite<uint>(dma, BeforeWrite);
            machine.SystemBus.SetHookAfterPeripheralRead<uint>(dma, AfterRead);
            // STM32F4 SPL uses volatile uint16_t USART registers. Bus hooks
            // are width-specific, including reads used by the SR/DR sequence.
            machine.SystemBus.SetHookBeforePeripheralWrite<uint>(uart, ObserveWrite);
            machine.SystemBus.SetHookBeforePeripheralWrite<ushort>(uart,
                (value,offset) => (ushort)ObserveWrite(value,offset));
            machine.SystemBus.SetHookAfterPeripheralRead<uint>(uart, ObserveRead);
            machine.SystemBus.SetHookAfterPeripheralRead<ushort>(uart,
                (value,offset) => (ushort)ObserveRead(value,offset));
        }

        private uint ObserveWrite(uint value, long offset)
        {
            // DMAT is a tag in STM32_UART. DMAR and the other fields are native.
            if(offset!=20) return value;
            dmat=value & 128;
            return value & ~128u;
        }

        private static long Base(int id) => 16 + 24 * id;
        private const uint DBM = 1u<<18, CT = 1u<<19;
        private const uint Route = (7u<<25) | (3u<<16); // CHSEL, PL
        private const uint Extra = Route | DBM | CT | 0x10c;
        private readonly uint[] other = new uint[8], flags = new uint[8], managed = new uint[8];
        private readonly bool[] native = new bool[8];
        private readonly LimitTimer[] timers = new LimitTimer[8];
        private readonly int controller, tx;
        private uint dmat;
        public IReadOnlyDictionary<int, IGPIO> Connections { get; }
        private static int Shift(int id) => (id%4)*6 + ((id%4)>=2 ? 4 : 0);

        private void UpdateIRQ(int id)
        {
            uint cr = Control(id);
            Connections[id].Set(native[id] || (flags[id] & ((cr & 28) << 1)) != 0);
        }

        private uint BeforeWrite(uint value, long offset)
        {
            if(offset==8 || offset==12)
            {
                int start = offset==8 ? 0 : 4;
                for(int id=start; id<start+4; id++) {
                    flags[id] &= ~((value>>Shift(id)) & 0x38u);
                    UpdateIRQ(id);
                }
                return value;
            }
            if(offset<16 || offset>=16+8*24) return value;
            int s = (int)((offset-16)/24);
            long b = Base(s);
            if(offset==b+16) other[s]=value;
            if(offset==b+4) capacity[s]=value & 65535;
            if(offset!=b) return value;
            bool copy = (value & 0xc0)==0x80;
            bool send = (value & 0xc0)==0x40 && dma.ReadDoubleWord(b+8)==dr;
            bool rx = (value & 0xc0)==0 && Array.IndexOf(streams,s)>=0;
            if(timers[s]!=null) timers[s].Enabled=false;
            if(s==tx) lock(txPreview)
            {
                if(txState=="active") { txState="stopped"; txEnd=trace.MediaTime(); }
            }
            managed[s]=0;
            // DMA_Init writes CR before PAR. Retain the actual fields even
            // while the destination is unknown, for DMA_Cmd's read/modify/write.
            // Replace, never accumulate, so CH0 and low priority clear old bits.
            tags[s]=value & Route;
            if(!send && !copy && !rx) return value & ~Route;
            tags[s]=value & Extra;
            if(rx) {
                if((value & DBM)!=0) tags[s]|=256;
                return value & ~Extra;
            }
            // The native controller would perform the entire copy in the EN write.
            // Keep its EN clear for timed transfers and expose the model's EN to firmware.
            managed[s]=value;
            if((value & 1)!=0) StartTimed(s,send);
            UpdateIRQ(s);
            return value & ~(Extra | 1u);
        }

        private uint AfterRead(uint value, long offset)
        {
            if(offset==0 || offset==4)
            {
                int start = offset==0 ? 0 : 4;
                for(int id=start; id<start+4; id++) value |= flags[id]<<Shift(id);
                return value;
            }
            if(offset<16 || offset>=16+8*24) return value;
            int s=(int)((offset-16)/24);
            if(offset==Base(s)) return managed[s]!=0 ? managed[s] : value | tags[s];
            if(offset==Base(s)+16 && Array.IndexOf(streams,s)>=0) return other[s];
            return value;
        }
        private uint Control(int id) => managed[id]!=0 ? managed[id] : (dma.ReadDoubleWord(Base(id)) | tags[id]);

        private void Log(int id, string mode, string action, uint left, uint source, uint target)
        {
            trace.DMAEvent(controller,id,mode,action,left,(tags[id] & CT)!=0 ? 1 : 0,source,target);
        }
        private void Flag(int id, uint flag)
        {
            flags[id]|=flag;
            UpdateIRQ(id);
        }
        private void Fail(int id, string mode, uint source, uint target)
        {
            managed[id] &= ~1u;
            if(timers[id]!=null) timers[id].Enabled=false;
            if(id==tx && mode=="TX") lock(txPreview)
            {
                txState="error";
                txEnd=trace.MediaTime();
            }
            Log(id,mode,"ERROR",dma.ReadDoubleWord(Base(id)+4),source,target);
            Flag(id,8);
        }

        private void StartTimed(int id, bool send)
        {
            long b=Base(id);
            uint cr=managed[id], count=dma.ReadDoubleWord(b+4), par=dma.ReadDoubleWord(b+8), m0=dma.ReadDoubleWord(b+12);
            uint width=1u<<(int)((cr>>13)&3);
            uint src=send ? m0 : par, dst=send ? dr : m0;
            string mode=send ? "TX" : "COPY";
            capacity[id]=count;
            if(send && id==tx)
            {
                lock(txPreview)
                {
                    if(txState!="none")
                    {
                        if(txHistory.Count==31) txHistory.Dequeue();
                        txHistory.Enqueue(Attempt());
                    }
                    txSequence++;
                    txBegin=trace.MediaTime();
                    txFirst=txEnd=-1;
                    txPreview.Clear();
                    txState="active";
                    txTotal=count;
                    txMoved=0;
                    txOrigin=m0;
                    txControl=cr;
                }
            }
            bool ok = count!=0 && (cr & (DBM|256))==0 && width<=4 && ((cr>>11)&3)==((cr>>13)&3)
                && Valid(m0,(cr&1024)!=0 ? width*count : width) && m0%width==0;
            if(send) ok &= id==tx && ((cr>>25)&7)==4 && width==1 && (cr&512)==0;
            else ok &= controller==2 && Valid(par,(cr&512)!=0 ? width*count : width) && par%width==0;
            if(!ok) { Fail(id,mode,src,dst); return; }
            if(timers[id]==null)
            {
                var timer = new LimitTimer(machine.ClockSource,1000000,this,"stream"+id,
                    workMode: WorkMode.Periodic,eventEnabled: true);
                timer.Enabled=false;
                timer.LimitReached += () => Tick(id);
                timers[id]=timer;
            }
            var clock=timers[id];
            clock.Limit=send ? CharacterTime() : 2UL;
            clock.ResetValue();
            Log(id,mode,"ARM",count,src,dst);
            clock.Enabled=true;
        }

        private ulong CharacterTime()
        {
            ulong baud=uart.BaudRate;
            return baud==0 ? 100UL : (10000000UL+baud-1)/baud;
        }

        private void Tick(int id)
        {
            uint cr=managed[id];
            if((cr&1)==0) return;
            bool send=(cr&0xc0)==0x40;
            if(send)
            {
                ulong delay=CharacterTime();
                if(timers[id].Limit!=delay) timers[id].Limit=delay;
                if(dmat==0 || uart.BaudRate==0 || (uart.ReadDoubleWord(12)&0x2008)!=0x2008) return;
            }
            long b=Base(id);
            uint left=dma.ReadDoubleWord(b+4), width=1u<<(int)((cr>>13)&3);
            uint source=dma.ReadDoubleWord(b+(send ? 12 : 8)), target=send ? dr : dma.ReadDoubleWord(b+12);
            uint step=(capacity[id]-left)*width;
            if((cr & (send ? 1024u : 512u))!=0) source+=step;
            if(!send && (cr&1024)!=0) target+=step;
            string mode=send ? "TX" : "COPY";
            if(left==0 || left>capacity[id] || !Valid(source,width) || (!send && !Valid(target,width)))
            { Fail(id,mode,source,target); return; }
            if(left==capacity[id]) Log(id,mode,"REQUEST",left,source,target);
            var bus=machine.SystemBus;
            if(send)
            {
                byte value=bus.ReadByte(source);
                uart.WriteDoubleWord(4,value);
                lock(txPreview)
                {
                    if(txPreview.Count<256) txPreview.Add(value);
                    if(txMoved==0) txFirst=trace.MediaTime();
                    txMoved++;
                    if(left==1) { txState="done"; txEnd=trace.MediaTime(); }
                }
            }
            else if(width==1) bus.WriteByte(target,bus.ReadByte(source));
            else if(width==2) bus.WriteWord(target,bus.ReadWord(source));
            else bus.WriteDoubleWord(target,bus.ReadDoubleWord(source));
            dma.WriteDoubleWord(b+4,--left);
            if(left==0)
            {
                timers[id].Enabled=false;
                managed[id] &= ~1u;
                Log(id,mode,"TC",0,source,target);
                Flag(id,32);
            }
            else if(left==capacity[id]/2)
            {
                Log(id,mode,"HT",left,source,target);
                Flag(id,16);
            }
        }

        private int Selected()
        {
            int selected = streams[0];
            foreach(int id in streams)
            {
                if(dma.ReadDoubleWord(Base(id)+8) != dr) continue;
                selected = id;
                if((Control(id) & 1) != 0) break;
            }
            return selected;
        }
        private bool Valid(uint memory, uint length) =>
            length > 0 && memory >= 0x20000000u && (ulong)memory + length <= 0x20020000u;

        // Validate each successful move, including the tail beyond the preview.
        // Store one compact descriptor only if it explains the entire burst.
        private void ObserveDestination(uint m0, uint m1, uint length, bool second, uint index)
        {
            if(pending==0)
            {
                origin0=m0;
                origin1=m1;
                span=length;
                initial=index + (second ? length : 0);
                contiguous=m1==0 || Math.Abs((long)m1-m0)>=length;
                return;
            }
            if(!contiguous) return;
            long position=(pending+initial) % (span*(origin1==0 ? 1u : 2u));
            contiguous=m0==origin0 && m1==origin1 && length==span
                && second==(position>=span) && index==position%span;
        }

        private uint origin0, origin1, span, initial;
        private bool contiguous;

        private uint ObserveRead(uint value, long offset)
        {
            if(offset==20) return value | dmat;
            if(offset == 4 || (offset == 0 && (value & 16)==0)) idleSeen = false;
            if(offset != 0 || (value & 16)==0 || idleSeen) return value;
            idleSeen = true;
            lock(gate)
            {
                // CPU-only RX also clears IDLE via SR/DR. Keep genuine pending
                // DMA bytes even if a handler has turned DMAR off already.
                if(pending==0 && rejected==rejectedAtIdle && (uart.ReadDoubleWord(20)&64)==0) return value;
                int id = Selected();
                long stamp = trace.MediaTime();
                if(frames.Count == 32) frames.Dequeue();
                uint left = dma.ReadDoubleWord(Base(id)+4);
                // Observe the firmware's SR read, never poll SR or DR from the inspector.
                long end = pending>0 ? trace.RecordIdle(stamp,controller,id,left,(tags[id] & CT)!=0 ? 1 : 0) : -1;
                // Do not assign a mixed-stream burst to the stream selected at SR read.
                bool linked = end>=0 && burstStream==id && firstEvent>=0;
                string layout = linked && contiguous && rejected==rejectedAtIdle
                    ? FormattableString.Invariant($"{origin0},{origin1},{span},{initial}") : "-";
                frames.Enqueue((++sequence)+" "+stamp+" "+id+" "+left
                    +" "+pending+" "+((uart.ReadDoubleWord(12)>>4)&1)+" "+
                    (preview.Count==0 ? "-" : Convert.ToHexString(preview.ToArray()))+" "+(pending>0 ? lastByteTime : -1)
                    +" "+(rejected-rejectedAtIdle)+" "+(linked ? firstEvent : -1)+" "+(linked ? end : -1)+" "+layout);
                firstEvent = -1;
                rejectedAtIdle = rejected;
                pending = 0;
                preview.Clear();
            }
            return value;
        }

        public void OnGPIO(int number, bool high)
        {
            if(number>=0 && number<8)
            {
                native[number]=high;
                UpdateIRQ(number);
                return;
            }
            if(!high || number!=8) return;
            lock(gate)
            {
                int id = Selected();
                long b = Base(id);
                uint cr = Control(id), left = dma.ReadDoubleWord(b+4), mem = dma.ReadDoubleWord(b+12);
                uint count = capacity[id];
                bool dbm=(cr&DBM)!=0, second=dbm && (cr&CT)!=0;
                uint target = second ? other[id] : mem;
                if(firstEvent<0)
                {
                    firstEvent = trace.NextFlowSequence();
                    burstStream = id;
                }
                else if(burstStream!=id) burstStream = -1;
                if((cr & 1)==0 || ((cr>>25)&7)!=4 || (cr & 0x7ec0)!=0x400
                    || (dma.ReadDoubleWord(b+20)&4)!=0 || dma.ReadDoubleWord(b+8)!=dr
                    || !Valid(mem,count) || (dbm && !Valid(other[id],count)) || left==0 || left>count)
                {
                    rejected++;
                    Log(id,"RX","ERROR",left,dr,target);
                    return;
                }
                // Renode retains its internal offset if firmware stops mid-transfer
                // and reprograms NDTR. Point the next copy at the new buffer cursor.
                uint index = count-left;
                if(index==0) Log(id,"RX","REQUEST",left,dr,target);
                uint corrected = target + index - nativeOffset[id];
                if(corrected!=mem) dma.WriteDoubleWord(b+12,corrected);
                try { dma.OnGPIO(id,true); }
                finally { if(corrected!=mem) dma.WriteDoubleWord(b+12,mem); }
                if(dma.ReadDoubleWord(b+4)!=left-1)
                {
                    rejected++;
                    Log(id,"RX","ERROR",left,dr,target+index);
                    return;
                }
                nativeOffset[id] = left==1 ? 0u : nativeOffset[id]+1;
                idleSeen = false;
                ObserveDestination(mem,dbm ? other[id] : 0u,count,second,index);
                moved[id]++;
                lastByteTime = trace.MediaTime();
                pending++;
                if(preview.Count<256) preview.Add(machine.SystemBus.ReadByte(target+index));
                if(left>1 && left-1==count/2)
                {
                    Log(id,"RX","HT",left-1,dr,target+index);
                    Flag(id,16);
                }
                if(left!=1) return;
                Log(id,"RX","TC",0,dr,target+index);
                if(dbm)
                {
                    tags[id]^=CT;
                    Log(id,"RX","SWITCH",count,dr,second ? mem : other[id]);
                }
                if((cr & 256)!=0)
                {
                    dma.WriteDoubleWord(b+4,count);
                    wraps[id]++;
                }
                else dma.WriteDoubleWord(b,cr & ~(Extra | 1u));
            }
        }

        // Keep the last actual DR writes separate from live configuration. A
        // firmware ISR may already have repurposed M0 or cleared the TC flag.
        private readonly List<byte> txPreview = new List<byte>();
        private string txState = "none";
        private uint txTotal, txMoved, txOrigin, txControl;

        private readonly Queue<string> txHistory = new Queue<string>();
        private long txSequence, txBegin, txFirst, txEnd;

        private string Attempt()
        {
            string data = txPreview.Count==0 ? "-" : Convert.ToHexString(txPreview.ToArray());
            return FormattableString.Invariant($"{txSequence} {txState} {txTotal} {txMoved} {txOrigin} {txControl} {txBegin} {txFirst} {txEnd} {data}");
        }

        // History is requested on demand. The regular refresh only returns one preview.
        public string TransmitHistory()
        {
            lock(txPreview)
            {
                if(txState=="none") return "TXLOG_-";
                return "TXLOG_"+(txHistory.Count==0 ? "" : string.Join("|",txHistory)+"|")+Attempt();
            }
        }

        public string TransmitSnapshot()
        {
            long b = Base(tx);
            uint cr = Control(tx), left = dma.ReadDoubleWord(b+4), par = dma.ReadDoubleWord(b+8);
            uint m0 = dma.ReadDoubleWord(b+12), cr1 = uart.ReadDoubleWord(12);
            uint status = (AfterRead(dma.ReadDoubleWord(4),4)>>Shift(tx)) & 0x3du;
            lock(txPreview)
            {
                string data = txPreview.Count==0 ? "-" : Convert.ToHexString(txPreview.ToArray());
                return FormattableString.Invariant($"TXDMA_{cr} {left} {par} {m0} {cr1} {dmat} {status} {txState} {txTotal} {txMoved} {txOrigin} {txControl} {data}");
            }
        }

        // The inspector must not consume DR or participate in the SR/DR clear sequence.
        public string LineSettings()
        {
            uint brr = uart.ReadDoubleWord(8) & 65535u;
            uint cr1 = uart.ReadDoubleWord(12);
            uint cr2 = uart.ReadDoubleWord(16);
            ulong baud = (brr & 0xfff0u)==0 ? 0UL : uart.BaudRate;
            return FormattableString.Invariant($"LINE_{brr} {cr1} {cr2} {baud}");
        }

        public string Snapshot()
        {
            lock(gate)
            {
                int id = Selected();
                long b = Base(id);
                uint left = dma.ReadDoubleWord(b+4), mem = dma.ReadDoubleWord(b+12), count = capacity[id];
                uint first = count>=left && count-left>=64 ? Math.Min((count-left)/64*64,(count-1)/64*64) : 0;
                string data = "-";
                if(Valid(mem,count) && dma.ReadDoubleWord(b+8)==dr)
                    data = Convert.ToHexString(machine.SystemBus.ReadBytes(mem+first,(int)Math.Min(64u,count-first)));
                string data1 = "-";
                if((Control(id)&DBM)!=0 && Valid(other[id],count) && dma.ReadDoubleWord(b+8)==dr)
                    data1 = Convert.ToHexString(machine.SystemBus.ReadBytes(other[id]+first,(int)Math.Min(64u,count-first)));
                return "RXDMA_"+id+" "+Control(id)+" "+count+" "+left+" "+dma.ReadDoubleWord(b+8)+" "+mem
                    +" "+dma.ReadDoubleWord(b+20)+" "+uart.ReadDoubleWord(12)+" "+(uart.ReadDoubleWord(20) | dmat)
                    +" "+moved[id]+" "+wraps[id]+" "+rejected+" "+pending+" "+first+" "+data+" "+other[id]+" "+data1
                    +(frames.Count==0 ? "" : "|"+string.Join("|",frames));
            }
        }
        public void Reset()
        {
            lock(gate)
            {
                dmat=0;
                lock(txPreview)
                {
                    txState="none";
                    txHistory.Clear();
                    txSequence=0;
                    txTotal=txMoved=txOrigin=txControl=0;
                    txPreview.Clear();
                }
                for(int id=0;id<8;id++)
                {
                    if(timers[id]!=null) timers[id].Enabled=false;
                    native[id]=false;
                    Connections[id].Unset();
                    other[id]=flags[id]=managed[id]=0;
                    tags[id]=capacity[id]=nativeOffset[id]=0;
                    moved[id]=wraps[id]=0;
                }
                pending=rejected=rejectedAtIdle=sequence=0;
                firstEvent = -1;
                idleSeen=false;
                frames.Clear();
                preview.Clear();
            }
        }
        private readonly IMachine machine;
        private readonly STM32DMA dma;
        private readonly STM32_UART uart;
        private readonly XYDTrace trace;
        private readonly object gate = new object();
        private readonly int[] streams;
        private readonly uint dr;
        private readonly uint[] tags=new uint[8], capacity=new uint[8], nativeOffset=new uint[8];
        private readonly long[] moved=new long[8], wraps=new long[8];
        private long firstEvent = -1;
        private int burstStream;
        private long pending, rejected, rejectedAtIdle, sequence, lastByteTime;
        private bool idleSeen;
        private readonly Queue<string> frames = new Queue<string>();
        private readonly List<byte> preview = new List<byte>();
    }
}
