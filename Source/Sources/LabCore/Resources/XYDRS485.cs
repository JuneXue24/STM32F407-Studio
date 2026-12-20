using System;
using System.Collections.Generic;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.CPU;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Peripherals.UART;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Half-duplex RS485 transceiver model (MAX3485 / SP3485) with DE and /RE
    // direction gating, early-DE-drop truncation detection, local echo, bus collision tracking,
    // attached virtual RS485 bus slaves and optional USB-RS485 virtual master / fault injector.
    public sealed class XYDRS485Transceiver : IPeripheral, IGPIOReceiver
    {
        public XYDRS485Transceiver(IMachine machine, STM32_UART uart, XYDTrace trace,
            int port, bool sharedRe, int turnaroundUS, string chip)
        {
            this.machine = machine;
            this.uart = uart;
            this.trace = trace;
            this.port = port;
            this.sharedRe = sharedRe;
            this.turnaroundUS = Math.Max(0, turnaroundUS);
            this.chip = string.IsNullOrWhiteSpace(chip) ? "MAX3485" : chip;
            shiftTimer = new LimitTimer(machine.ClockSource, 1000000, this, "rs485Shift",
                workMode: WorkMode.OneShot, eventEnabled: true);
            shiftTimer.LimitReached += OnShiftComplete;
            uart.CharReceived += OnUartTx;
            Reset();
        }

        private readonly IMachine machine;
        private readonly STM32_UART uart;
        private readonly XYDTrace trace;
        private readonly int port;
        private readonly bool sharedRe;
        private readonly int turnaroundUS;
        private readonly string chip;
        private readonly object gate = new object();
        private readonly Queue<byte> busPreview = new Queue<byte>();
        private readonly Queue<string> events = new Queue<string>();
        private readonly List<XYDModbusSlave> slaves = new List<XYDModbusSlave>();
        private XYDUSBRS485Master master;

        private bool deHigh;
        private bool reEnabled;
        private long txBytes, rxBytes, droppedNoDE, truncatedDE, echoBytes, collisions, maskedRx;
        private long txBusyUntilNS;
        private readonly LimitTimer shiftTimer;
        private readonly Queue<(byte Value, ulong Baud, ulong US)> shifting =
            new Queue<(byte Value, ulong Baud, ulong US)>();
        private long sequence;

        internal ulong CurrentBaudRate => uart.BaudRate > 0 ? uart.BaudRate : 115200UL;

        internal void RegisterSlave(XYDModbusSlave slave)
        {
            lock(gate)
            {
                if(!slaves.Contains(slave)) slaves.Add(slave);
            }
        }

        internal void RegisterMaster(XYDUSBRS485Master usbMaster)
        {
            lock(gate)
            {
                master = usbMaster;
            }
        }

        internal long NowNS()
        {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return (long)Math.Round(machine.ClockSource.CurrentValue.TotalMicroseconds * 1000.0);
        }

        private string DirectionCode()
        {
            if(deHigh && reEnabled) return "LOOPBACK";
            if(deHigh) return "TX";
            if(reEnabled) return "RX";
            return "HIGHZ";
        }

        private void Record(long stampNS, string kind, int payload)
        {
            if(events.Count == 64) events.Dequeue();
            events.Enqueue(FormattableString.Invariant($"{++sequence} {stampNS} {kind} {payload}"));
        }

        public void OnGPIO(int number, bool value)
        {
            lock(gate)
            {
                long now = NowNS();
                if(number == 0)
                {
                    if(deHigh == value) return;
                    if(deHigh && !value && (shifting.Count != 0 || now < txBusyUntilNS))
                    {
                        truncatedDE++;
                        shiftTimer.Enabled = false;
                        if(shifting.Count != 0) Record(now, "DROP_SHIFT", shifting.Count);
                        shifting.Clear();
                        int remUS = (int)Math.Min(int.MaxValue, Math.Max(0L, txBusyUntilNS - now + 999) / 1000);
                        txBusyUntilNS = 0;
                        Record(now, "TRUNCATE_DE", remUS);
                    }
                    deHigh = value;
                    if(sharedRe) reEnabled = !value;
                    Record(now, "DIR_" + DirectionCode(), value ? 1 : 0);
                }
                else if(number == 1 && !sharedRe)
                {
                    bool nextRe = !value;
                    if(reEnabled == nextRe) return;
                    reEnabled = nextRe;
                    Record(now, "DIR_" + DirectionCode(), value ? 1 : 0);
                }
            }
        }

        // USART 回调仅说明写入移位通道。每个 8N1 字符完成后才向观察端与从站交付。
        private void OnUartTx(byte value)
        {
            lock(gate)
            {
                long now = NowNS();
                if(!deHigh)
                {
                    droppedNoDE++;
                    Record(now, "DROP_NO_DE", value);
                    return;
                }
                if(shifting.Count == 256)
                {
                    Record(now, "DROP_OVERFLOW", value);
                    return;
                }
                ulong baud = CurrentBaudRate;
                ulong us = Math.Max(1UL, (10000000UL + baud - 1UL) / baud);
                shifting.Enqueue((value, baud, us));
                // 方向保护时间只加在整批字节末尾，不按字节累加。
                long guardNS = (long)turnaroundUS * 1000L;
                txBusyUntilNS = Math.Max(txBusyUntilNS - guardNS, now) + (long)us * 1000L + guardNS;
                if(shifting.Count == 1) StartShift();
            }
        }

        private void StartShift()
        {
            shiftTimer.Enabled = false;
            shiftTimer.Limit = shifting.Peek().US;
            shiftTimer.ResetValue();
            shiftTimer.Enabled = true;
        }

        private void OnShiftComplete()
        {
            byte value;
            ulong baud;
            bool echo;
            XYDModbusSlave[] targets;
            XYDUSBRS485Master activeMaster;
            lock(gate)
            {
                if(!deHigh || shifting.Count == 0) return;
                var item = shifting.Dequeue();
                value = item.Value;
                baud = item.Baud;
                long now = NowNS();
                txBytes++;
                if(busPreview.Count == 256) busPreview.Dequeue();
                busPreview.Enqueue(value);
                Record(now, "TX", value);
                targets = slaves.ToArray();
                activeMaster = master;
                echo = reEnabled;
                if(echo)
                {
                    echoBytes++;
                    Record(now, "ECHO", value);
                }
                if(shifting.Count != 0) StartShift();
                else txBusyUntilNS = now + (long)turnaroundUS * 1000L;
            }
            activeMaster?.ObserveMcuByte(value, baud);
            foreach(var slave in targets) slave.ReceiveBusByte(value, baud);
            if(echo) uart.WriteChar(value);
        }

        // Broadcast bytes from USB-RS485 virtual master onto A/B bus (both MCU RX and all virtual slaves).
        internal void BroadcastFromMaster(byte[] bytes, ulong baud)
        {
            if(bytes == null || bytes.Length == 0) return;
            XYDModbusSlave[] targets;
            lock(gate)
            {
                targets = slaves.Count > 0 ? slaves.ToArray() : null;
            }
            DeliverFromBus(bytes);
            if(targets != null)
            {
                ulong effectiveBaud = baud > 0 ? baud : CurrentBaudRate;
                foreach(var b in bytes)
                {
                    foreach(var slave in targets) slave.ReceiveBusByte(b, effectiveBaud);
                }
            }
        }

        // Called by attached virtual slaves when transmitting a response onto the A/B bus.
        internal void DeliverFromSlave(int slaveAddress, byte[] bytes)
        {
            if(bytes == null || bytes.Length == 0) return;
            XYDUSBRS485Master activeMaster;
            lock(gate) { activeMaster = master; }
            if(activeMaster != null)
            {
                activeMaster.HandleSlaveReply(slaveAddress, bytes);
                return;
            }
            DeliverFromBus(bytes);
        }

        internal void DeliverFromBus(byte[] bytes)
        {
            if(bytes == null || bytes.Length == 0) return;
            var deliverable = new List<byte>(bytes.Length);
            lock(gate)
            {
                long now = NowNS();
                foreach(var b in bytes)
                {
                    if(deHigh)
                    {
                        collisions++;
                        Record(now, "COLLISION", b);
                    }
                    else if(!reEnabled)
                    {
                        maskedRx++;
                        Record(now, "RX_MASKED", b);
                    }
                    else
                    {
                        rxBytes++;
                        Record(now, "RX", b);
                        deliverable.Add(b);
                    }
                }
            }
            int rxSource = port == 1 ? 257 : 259;
            foreach(var b in deliverable)
            {
                trace?.Bus(rxSource, b);
                uart.WriteChar(b);
            }
        }

        public void InjectBus(string hex)
        {
            DeliverFromBus(Convert.FromHexString(hex));
        }

        public string Snapshot()
        {
            lock(gate)
            {
                string busHex = busPreview.Count == 0 ? "-" : Convert.ToHexString(busPreview.ToArray());
                string header = FormattableString.Invariant(
                    $"RS485_{(deHigh ? 1 : 0)} {(reEnabled ? 1 : 0)} {txBytes} {rxBytes} {droppedNoDE} {truncatedDE} {echoBytes} {collisions} {maskedRx} {busHex}");
                return events.Count == 0 ? header : header + "|" + string.Join("|", events);
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                deHigh = false;
                reEnabled = true;
                txBytes = rxBytes = droppedNoDE = truncatedDE = echoBytes = collisions = maskedRx = 0;
                txBusyUntilNS = 0;
                shiftTimer.Enabled = false;
                shifting.Clear();
                sequence = 0;
                busPreview.Clear();
                events.Clear();
            }
        }
    }

    // Virtual RS485 temperature & humidity transmitter speaking Modbus RTU (FC 0x03/0x04/0x06/0x10).
    // Register map (0x0000..0x000F):
    //   0x0000: Humidity (0.1 %RH, uint16)
    //   0x0001: Temperature (0.1 C, int16 two's complement)
    //   0x0002: Slave address (1..247)
    //   0x0003: Baud code (0=2400..6=115200)
    //   0x0004: Temperature calibration offset (0.1 C, int16)
    //   0x0005: Humidity calibration offset (0.1 %RH, int16)
    //   0x0006..0x000F: User holding registers
    public sealed class XYDModbusSlave : IPeripheral
    {
        public XYDModbusSlave(IMachine machine, XYDRS485Transceiver bus, int slaveAddress,
            int temperatureDeciC, int humidityDeciRH, int responseDelayUS)
        {
            this.machine = machine;
            this.bus = bus;
            this.initialAddress = Math.Max(1, Math.Min(247, slaveAddress));
            this.initialTemp = Math.Max(-400, Math.Min(1250, temperatureDeciC));
            this.initialHum = Math.Max(0, Math.Min(1000, humidityDeciRH));
            this.responseDelayUS = Math.Max(100, Math.Min(50000, responseDelayUS));
            frameTimer = new LimitTimer(machine.ClockSource, 1000000, this, "modbusFrame",
                workMode: WorkMode.OneShot, eventEnabled: true);
            frameTimer.LimitReached += OnFrameTimeout;
            replyTimer = new LimitTimer(machine.ClockSource, 1000000, this, "modbusReply",
                workMode: WorkMode.OneShot, eventEnabled: true);
            replyTimer.LimitReached += OnReplyReady;
            Reset();
            bus.RegisterSlave(this);
        }

        private readonly IMachine machine;
        private readonly XYDRS485Transceiver bus;
        private readonly LimitTimer frameTimer;
        private readonly LimitTimer replyTimer;
        private readonly int initialAddress, initialTemp, initialHum, responseDelayUS;
        private readonly object gate = new object();
        private readonly ushort[] registers = new ushort[16];
        private readonly List<byte> rxFrame = new List<byte>();
        private readonly Queue<string> events = new Queue<string>();

        private byte[] pendingReply;
        private long lastByteNS, requestEndNS;
        private bool invalidFrame;
        private long requests, responses, crcErrors, exceptions, sequence;

        internal static ushort Crc16(byte[] data, int length)
        {
            ushort crc = 0xFFFF;
            for(int i = 0; i < length; i++)
            {
                crc ^= data[i];
                for(int bit = 0; bit < 8; bit++)
                {
                    if((crc & 1) != 0) crc = (ushort)((crc >> 1) ^ 0xA001);
                    else crc >>= 1;
                }
            }
            return crc;
        }

        private static byte[] AppendCrc(List<byte> body)
        {
            var raw = body.ToArray();
            ushort crc = Crc16(raw, raw.Length);
            var full = new byte[raw.Length + 2];
            Buffer.BlockCopy(raw, 0, full, 0, raw.Length);
            full[raw.Length] = (byte)(crc & 0xFF);
            full[raw.Length + 1] = (byte)(crc >> 8);
            return full;
        }

        private void Record(string kind, int detail)
        {
            long now = bus.NowNS();
            if(events.Count == 32) events.Dequeue();
            events.Enqueue(FormattableString.Invariant($"{++sequence} {now} {kind} {detail}"));
        }

        internal void ReceiveBusByte(byte value, ulong baud)
        {
            lock(gate)
            {
                long now = bus.NowNS();
                // 以每个字符完成的时间为界，减去下一个 8N1 字符的移位时间。
                ulong characterUS = (10000000UL + baud - 1UL) / baud;
                ulong t15 = baud > 19200UL ? 750UL : (16500000UL + baud - 1UL) / baud;
                if(rxFrame.Count != 0 && now - lastByteNS > (long)(t15 + characterUS) * 1000L)
                    invalidFrame = true;
                lastByteNS = now;
                if(rxFrame.Count < 256) rxFrame.Add(value);
                else invalidFrame = true;
                ulong t35 = baud > 19200UL ? 1750UL : Math.Max(1750UL, (38_500_000UL + baud - 1UL) / baud);
                frameTimer.Enabled = false;
                frameTimer.Limit = t35;
                frameTimer.ResetValue();
                frameTimer.Enabled = true;
            }
        }

        private void OnFrameTimeout()
        {
            byte[] frame;
            lock(gate)
            {
                if(rxFrame.Count == 0) return;
                frame = rxFrame.ToArray();
                rxFrame.Clear();
                if(invalidFrame)
                {
                    invalidFrame = false;
                    Record("RTU_FRAMING", frame.Length);
                    return;
                }
            }
            ProcessFrame(frame);
        }

        private void ProcessFrame(byte[] frame)
        {
            byte[] reply = null;
            lock(gate)
            {
                if(frame.Length < 4) return;
                byte addr = frame[0];
                int myAddr = registers[2] & 0xFF;
                bool broadcast = addr == 0;
                if(!broadcast && addr != myAddr) return;

                ushort expected = Crc16(frame, frame.Length - 2);
                ushort actual = (ushort)(frame[frame.Length - 2] | (frame[frame.Length - 1] << 8));
                string check = expected == actual ? "OK" : "BAD";
                Record(FormattableString.Invariant($"RTU_A{addr:X2}_F{frame[1]:X2}_{check}"), frame.Length);
                if(expected != actual)
                {
                    crcErrors++;
                    Record("CRC_ERR", actual);
                    return;
                }

                requests++;
                byte fc = frame[1];
                Record("REQ_FC", fc);
                if(fc == 0x03 || fc == 0x04)
                {
                    if(broadcast || frame.Length != 8)
                    {
                        if(!broadcast) reply = MakeException(addr, fc, 0x03);
                    }
                    else
                    {
                        int start = (frame[2] << 8) | frame[3];
                        int count = (frame[4] << 8) | frame[5];
                        if(count < 1 || count > registers.Length || start + count > registers.Length)
                        {
                            reply = MakeException(addr, fc, 0x02);
                        }
                        else
                        {
                            var body = new List<byte>(3 + count * 2) { addr, fc, (byte)(count * 2) };
                            for(int i = 0; i < count; i++)
                            {
                                ushort v = EffectiveRegister(start + i);
                                body.Add((byte)(v >> 8));
                                body.Add((byte)(v & 0xFF));
                            }
                            reply = AppendCrc(body);
                        }
                    }
                }
                else if(fc == 0x06)
                {
                    if(frame.Length != 8)
                    {
                        if(!broadcast) reply = MakeException(addr, fc, 0x03);
                    }
                    else
                    {
                        int reg = (frame[2] << 8) | frame[3];
                        ushort val = (ushort)((frame[4] << 8) | frame[5]);
                        if(reg < 0 || reg >= registers.Length)
                        {
                            if(!broadcast) reply = MakeException(addr, fc, 0x02);
                        }
                        else if(reg == 2 && (val < 1 || val > 247))
                        {
                            if(!broadcast) reply = MakeException(addr, fc, 0x03);
                        }
                        else
                        {
                            registers[reg] = val;
                            Record("WRITE_REG", (reg << 16) | val);
                            if(!broadcast) reply = AppendCrc(new List<byte> { addr, fc, frame[2], frame[3], frame[4], frame[5] });
                        }
                    }
                }
                else if(fc == 0x10)
                {
                    if(frame.Length < 9)
                    {
                        if(!broadcast) reply = MakeException(addr, fc, 0x03);
                    }
                    else
                    {
                        int start = (frame[2] << 8) | frame[3];
                        int count = (frame[4] << 8) | frame[5];
                        int byteCount = frame[6];
                        if(count < 1 || byteCount != count * 2 || frame.Length != 9 + byteCount)
                        {
                            if(!broadcast) reply = MakeException(addr, fc, 0x03);
                        }
                        else if(start + count > registers.Length)
                        {
                            if(!broadcast) reply = MakeException(addr, fc, 0x02);
                        }
                        else
                        {
                            bool valid = true;
                            for(int i = 0; i < count; i++)
                            {
                                ushort val = (ushort)((frame[7 + i * 2] << 8) | frame[8 + i * 2]);
                                if(start + i == 2 && (val < 1 || val > 247)) { valid = false; break; }
                            }
                            if(!valid)
                            {
                                if(!broadcast) reply = MakeException(addr, fc, 0x03);
                            }
                            else
                            {
                                for(int i = 0; i < count; i++)
                                {
                                    registers[start + i] = (ushort)((frame[7 + i * 2] << 8) | frame[8 + i * 2]);
                                }
                                Record("WRITE_MULTI", (start << 8) | count);
                                if(!broadcast) reply = AppendCrc(new List<byte> { addr, fc, frame[2], frame[3], frame[4], frame[5] });
                            }
                        }
                    }
                }
                else
                {
                    if(!broadcast) reply = MakeException(addr, fc, 0x01);
                }

                if(reply != null)
                {
                    requestEndNS = lastByteNS;
                    pendingReply = reply;
                    replyTimer.Enabled = false;
                    replyTimer.Limit = (ulong)responseDelayUS;
                    replyTimer.ResetValue();
                    replyTimer.Enabled = true;
                }
            }
        }

        private ushort EffectiveRegister(int index)
        {
            if(index == 0)
            {
                int hum = registers[0] + (short)registers[5];
                return (ushort)Math.Max(0, Math.Min(1000, hum));
            }
            if(index == 1)
            {
                int temp = (short)registers[1] + (short)registers[4];
                return unchecked((ushort)(short)Math.Max(-400, Math.Min(1250, temp)));
            }
            return registers[index];
        }

        private byte[] MakeException(byte addr, byte fc, byte code)
        {
            exceptions++;
            Record("EXC", (fc << 8) | code);
            return AppendCrc(new List<byte> { addr, (byte)(fc | 0x80), code });
        }

        private void OnReplyReady()
        {
            byte[] reply;
            int myAddr;
            lock(gate)
            {
                reply = pendingReply;
                pendingReply = null;
                myAddr = registers[2] & 0xFF;
                if(reply == null) return;
                responses++;
                Record("RESP", reply.Length);
                // 包括 t3.5 定界和虚拟从站处理延时，单位微秒。
                Record("LATENCY_US", (int)Math.Min(int.MaxValue, Math.Max(0L, bus.NowNS() - requestEndNS) / 1000L));
            }
            bus.DeliverFromSlave(myAddr, reply);
        }

        public void SetEnvironment(int temperatureDeciC, int humidityDeciRH)
        {
            lock(gate)
            {
                int clampedTemp = Math.Max(-400, Math.Min(1250, temperatureDeciC));
                int clampedHum = Math.Max(0, Math.Min(1000, humidityDeciRH));
                registers[0] = (ushort)clampedHum;
                registers[1] = unchecked((ushort)(short)clampedTemp);
            }
        }

        public void SetRegister(int address, int value)
        {
            lock(gate)
            {
                if(address < 0 || address >= registers.Length) return;
                if(address == 2 && (value < 1 || value > 247)) return;
                registers[address] = (ushort)(value & 0xFFFF);
            }
        }

        public string Snapshot()
        {
            lock(gate)
            {
                var regHex = new string[registers.Length];
                for(int i = 0; i < registers.Length; i++)
                {
                    regHex[i] = EffectiveRegister(i).ToString("X4", CultureInfo.InvariantCulture);
                }
                int temp = (short)EffectiveRegister(1);
                int hum = EffectiveRegister(0);
                string header = FormattableString.Invariant(
                    $"MODBUS_{registers[2]} {temp} {hum} {requests} {responses} {crcErrors} {exceptions} {string.Join(",", regHex)}");
                return events.Count == 0 ? header : header + "|" + string.Join("|", events);
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                frameTimer.Enabled = false;
                replyTimer.Enabled = false;
                pendingReply = null;
                lastByteNS = requestEndNS = 0;
                invalidFrame = false;
                rxFrame.Clear();
                events.Clear();
                Array.Clear(registers, 0, registers.Length);
                registers[0] = (ushort)initialHum;
                registers[1] = unchecked((ushort)(short)initialTemp);
                registers[2] = (ushort)initialAddress;
                registers[3] = 6; // 115200 baud default
                requests = responses = crcErrors = exceptions = sequence = 0;
            }
        }
    }

    // Virtual USB-RS485 adapter acting as bus master, multi-device network monitor,
    // and configurable RS485 fault injector (CRC error, timeout drop, bus noise, collision, delay).
    public sealed class XYDUSBRS485Master : IPeripheral
    {
        public XYDUSBRS485Master(IMachine machine, XYDRS485Transceiver bus, int responseTimeoutUS)
        {
            this.machine = machine;
            this.bus = bus;
            this.responseTimeoutUS = Math.Max(1000, Math.Min(500000, responseTimeoutUS));
            mcuFrameTimer = new LimitTimer(machine.ClockSource, 1000000, this, "usbRs485McuFrame",
                workMode: WorkMode.OneShot, eventEnabled: true);
            mcuFrameTimer.LimitReached += OnMcuFrameComplete;
            timeoutTimer = new LimitTimer(machine.ClockSource, 1000000, this, "usbRs485Timeout",
                workMode: WorkMode.OneShot, eventEnabled: true);
            timeoutTimer.LimitReached += OnResponseTimeout;
            delayTimer = new LimitTimer(machine.ClockSource, 1000000, this, "usbRs485Delay",
                workMode: WorkMode.OneShot, eventEnabled: true);
            delayTimer.LimitReached += OnDelayedDeliver;
            Reset();
            bus.RegisterMaster(this);
        }

        private readonly IMachine machine;
        private readonly XYDRS485Transceiver bus;
        private readonly int responseTimeoutUS;
        private readonly LimitTimer mcuFrameTimer;
        private readonly LimitTimer timeoutTimer;
        private readonly LimitTimer delayTimer;
        private readonly object gate = new object();
        private readonly List<byte> mcuRx = new List<byte>();
        private readonly Queue<string> frames = new Queue<string>();
        private readonly SortedSet<int> activeNodes = new SortedSet<int>();

        private long txFrames, rxFrames, timeouts, crcErrors, injectedFaults, sequence;
        private string faultMode = "none";
        private bool faultOneShot = true;
        private int faultDelayUS = 5000;
        private int faultNoiseByte = 0xFF;
        private byte[] delayedPayload;
        private bool awaitingReply;
        private byte expectedAddress, expectedFunction;

        // 无关流量、CRC 错误和其他从站迟到的响应均不能结束当前等待。
        private void MatchResponse(byte[] frame, bool valid)
        {
            if(!awaitingReply || !valid || frame.Length < 5 || frame[0] != expectedAddress) return;
            if(frame[1] != expectedFunction && frame[1] != (expectedFunction | 0x80)) return;
            awaitingReply = false;
            timeoutTimer.Enabled = false;
        }

        private static bool VerifyCrc(byte[] data)
        {
            if(data == null || data.Length < 4) return false;
            ushort expected = XYDModbusSlave.Crc16(data, data.Length - 2);
            ushort actual = (ushort)(data[data.Length - 2] | (data[data.Length - 1] << 8));
            return expected == actual;
        }

        private void RecordFrame(string source, byte[] data, bool crcOk)
        {
            long now = bus.NowNS();
            if(frames.Count == 32) frames.Dequeue();
            string hex = data == null || data.Length == 0 ? "-" : Convert.ToHexString(data);
            frames.Enqueue(FormattableString.Invariant($"{++sequence} {now} {source} {(crcOk ? 1 : 0)} {hex}"));
        }

        private string ConsumeFaultModeLocked()
        {
            string active = faultMode;
            if(active != "none")
            {
                injectedFaults++;
                if(faultOneShot) faultMode = "none";
            }
            return active;
        }

        internal void ObserveMcuByte(byte value, ulong baud)
        {
            bool injectCollision = false;
            byte collisionByte = 0xFF;
            lock(gate)
            {
                if(mcuRx.Count == 0 && faultMode == "collision")
                {
                    ConsumeFaultModeLocked();
                    injectCollision = true;
                    collisionByte = (byte)(faultNoiseByte & 0xFF);
                    RecordFrame("FAULT", new[] { collisionByte }, false);
                }
                if(mcuRx.Count < 256) mcuRx.Add(value);
                ulong t35 = baud > 19200UL ? 1750UL : Math.Max(1750UL, (38_500_000UL + baud - 1UL) / baud);
                mcuFrameTimer.Enabled = false;
                mcuFrameTimer.Limit = t35;
                mcuFrameTimer.ResetValue();
                mcuFrameTimer.Enabled = true;
            }
            if(injectCollision)
            {
                bus.DeliverFromBus(new[] { collisionByte });
            }
        }

        private void OnMcuFrameComplete()
        {
            byte[] data;
            lock(gate)
            {
                if(mcuRx.Count == 0) return;
                data = mcuRx.ToArray();
                mcuRx.Clear();
                bool crcOk = VerifyCrc(data);
                rxFrames++;
                if(!crcOk && data.Length >= 4) crcErrors++;
                if(crcOk && data[0] >= 1 && data[0] <= 247) activeNodes.Add(data[0]);
                MatchResponse(data, crcOk);
                RecordFrame("MCU", data, crcOk);
            }
        }

        internal void HandleSlaveReply(int slaveAddress, byte[] reply)
        {
            byte[] forward = reply;
            bool scheduleDelay = false;
            int delay = 0;
            lock(gate)
            {
                if(slaveAddress >= 1 && slaveAddress <= 247) activeNodes.Add(slaveAddress);
                string activeFault = ConsumeFaultModeLocked();
                if(activeFault == "timeout")
                {
                    RecordFrame("FAULT", reply, false);
                    return;
                }
                if(activeFault == "crc" && reply.Length >= 2)
                {
                    forward = (byte[])reply.Clone();
                    forward[forward.Length - 1] ^= 0xFF;
                    crcErrors++;
                    RecordFrame("FAULT", forward, false);
                }
                else if(activeFault == "noise")
                {
                    forward = new byte[reply.Length + 1];
                    forward[0] = (byte)(faultNoiseByte & 0xFF);
                    Buffer.BlockCopy(reply, 0, forward, 1, reply.Length);
                    RecordFrame("FAULT", forward, false);
                }
                else if(activeFault == "delay")
                {
                    delayedPayload = reply;
                    delay = faultDelayUS;
                    scheduleDelay = true;
                    RecordFrame("FAULT", reply, true);
                }

                if(!scheduleDelay)
                {
                    bool crcOk = VerifyCrc(forward);
                    rxFrames++;
                    MatchResponse(forward, crcOk);
                    RecordFrame("SLAVE", forward, crcOk);
                }
            }
            if(scheduleDelay)
            {
                lock(gate)
                {
                    delayTimer.Enabled = false;
                    delayTimer.Limit = (ulong)delay;
                    delayTimer.ResetValue();
                    delayTimer.Enabled = true;
                }
                return;
            }
            bus.DeliverFromBus(forward);
        }

        private void OnDelayedDeliver()
        {
            byte[] payload;
            lock(gate)
            {
                payload = delayedPayload;
                delayedPayload = null;
                if(payload == null) return;
                bool crcOk = VerifyCrc(payload);
                rxFrames++;
                MatchResponse(payload, crcOk);
                RecordFrame("SLAVE", payload, crcOk);
            }
            bus.DeliverFromBus(payload);
        }

        private void OnResponseTimeout()
        {
            lock(gate)
            {
                if(!awaitingReply) return;
                awaitingReply = false;
                timeouts++;
                RecordFrame("TIMEOUT", Array.Empty<byte>(), false);
            }
        }

        public void SetFault(string mode, bool oneShot, int delayUS, int noiseByte)
        {
            lock(gate)
            {
                string normalized = (mode ?? "none").Trim().ToLowerInvariant();
                if(normalized != "none" && normalized != "crc" && normalized != "timeout"
                    && normalized != "noise" && normalized != "collision" && normalized != "delay")
                {
                    normalized = "none";
                }
                faultMode = normalized;
                faultOneShot = oneShot;
                faultDelayUS = Math.Max(100, Math.Min(500000, delayUS));
                faultNoiseByte = noiseByte & 0xFF;
            }
        }

        public void SendFrame(string hex)
        {
            var raw = Convert.FromHexString(hex);
            if(raw.Length == 0) return;
            byte[] payload = raw;
            bool drop = false;
            lock(gate)
            {
                if(faultMode == "timeout")
                {
                    ConsumeFaultModeLocked();
                    drop = true;
                    RecordFrame("FAULT", raw, false);
                }
                else if(faultMode == "crc" && raw.Length >= 2)
                {
                    ConsumeFaultModeLocked();
                    payload = (byte[])raw.Clone();
                    payload[payload.Length - 1] ^= 0xFF;
                    RecordFrame("FAULT", payload, false);
                }
                else if(faultMode == "noise")
                {
                    ConsumeFaultModeLocked();
                    payload = new byte[raw.Length + 1];
                    payload[0] = (byte)(faultNoiseByte & 0xFF);
                    Buffer.BlockCopy(raw, 0, payload, 1, raw.Length);
                    RecordFrame("FAULT", payload, false);
                }
                txFrames++;
                RecordFrame("MASTER", payload, VerifyCrc(payload));
                if(raw[0] != 0)
                {
                    expectedAddress = raw[0];
                    expectedFunction = raw.Length > 1 ? raw[1] : (byte)0;
                    awaitingReply = true;
                    timeoutTimer.Enabled = false;
                    timeoutTimer.Limit = (ulong)responseTimeoutUS;
                    timeoutTimer.ResetValue();
                    timeoutTimer.Enabled = true;
                }
            }
            if(!drop)
            {
                bus.BroadcastFromMaster(payload, bus.CurrentBaudRate);
            }
        }

        public void InjectNoise(string hex)
        {
            var raw = Convert.FromHexString(hex);
            if(raw.Length == 0) return;
            lock(gate)
            {
                injectedFaults++;
                RecordFrame("FAULT", raw, false);
            }
            bus.BroadcastFromMaster(raw, bus.CurrentBaudRate);
        }

        public string Snapshot()
        {
            lock(gate)
            {
                string nodes = activeNodes.Count == 0 ? "-" : string.Join(",", activeNodes);
                string header = FormattableString.Invariant(
                    $"USBRS485_{txFrames} {rxFrames} {timeouts} {crcErrors} {injectedFaults} {faultMode} {(faultOneShot ? 1 : 0)} {faultDelayUS} {faultNoiseByte} {nodes}");
                return frames.Count == 0 ? header : header + "|" + string.Join("|", frames);
            }
        }

        public void Reset()
        {
            lock(gate)
            {
                mcuFrameTimer.Enabled = false;
                timeoutTimer.Enabled = false;
                delayTimer.Enabled = false;
                delayedPayload = null;
                awaitingReply = false;
                mcuRx.Clear();
                frames.Clear();
                activeNodes.Clear();
                txFrames = rxFrames = timeouts = crcErrors = injectedFaults = sequence = 0;
                faultMode = "none";
                faultOneShot = true;
                faultDelayUS = 5000;
                faultNoiseByte = 0xFF;
            }
        }
    }
}
