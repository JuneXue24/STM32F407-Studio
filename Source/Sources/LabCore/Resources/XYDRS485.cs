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
    // direction gating, early-DE-drop truncation detection, local echo, bus collision tracking
    // and attached virtual RS485 bus slaves.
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

        private bool deHigh;
        private bool reEnabled;
        private long txBytes, rxBytes, droppedNoDE, truncatedDE, echoBytes, collisions, maskedRx;
        private long txBusyUntilNS;
        private long sequence;

        internal ulong CurrentBaudRate => uart.BaudRate > 0 ? uart.BaudRate : 115200UL;

        internal void RegisterSlave(XYDModbusSlave slave)
        {
            lock(gate)
            {
                if(!slaves.Contains(slave)) slaves.Add(slave);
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
                    if(deHigh && !value && now < txBusyUntilNS)
                    {
                        truncatedDE++;
                        int remUS = (int)Math.Min(int.MaxValue, (txBusyUntilNS - now + 999) / 1000);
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

        private void OnUartTx(byte value)
        {
            bool echo = false;
            XYDModbusSlave[] targets = null;
            ulong baud = 115200UL;
            lock(gate)
            {
                long now = NowNS();
                baud = uart.BaudRate > 0 ? uart.BaudRate : 115200UL;
                long charNS = (long)((10_000_000_000UL + baud - 1UL) / baud);
                if(!deHigh)
                {
                    droppedNoDE++;
                    Record(now, "DROP_NO_DE", value);
                    return;
                }
                txBytes++;
                if(busPreview.Count == 256) busPreview.Dequeue();
                busPreview.Enqueue(value);
                txBusyUntilNS = Math.Max(txBusyUntilNS, now) + charNS + (long)turnaroundUS * 1000L;
                Record(now, "TX", value);
                if(slaves.Count > 0) targets = slaves.ToArray();
                if(reEnabled)
                {
                    echoBytes++;
                    Record(now, "ECHO", value);
                    echo = true;
                }
            }
            if(targets != null)
            {
                foreach(var slave in targets) slave.ReceiveBusByte(value, baud);
            }
            if(echo)
            {
                uart.WriteChar(value);
            }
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
        private long requests, responses, crcErrors, exceptions, sequence;

        private static ushort Crc16(byte[] data, int length)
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
                if(rxFrame.Count < 256) rxFrame.Add(value);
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
            lock(gate)
            {
                reply = pendingReply;
                pendingReply = null;
                if(reply == null) return;
                responses++;
                Record("RESP", reply.Length);
            }
            bus.DeliverFromBus(reply);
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
}
