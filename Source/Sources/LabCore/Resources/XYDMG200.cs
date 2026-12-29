using System;
using System.Collections.Generic;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Peripherals.UART;
using Antmicro.Renode.Time;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Teaching model for the course's seven-byte requests and eight-byte replies.
    // A single synthetic finger, no biometric data, no persistence outside this machine.
    public sealed class XYDMG200 : IPeripheral, IGPIOReceiver
    {
        public XYDMG200(IMachine machine, IUART uart, string scenario)
        {
            this.machine = machine;
            this.uart = uart;
            this.scenario = scenario;
            serial = new LimitTimer(machine.ClockSource, 1000000, this, "mg-rx",
                workMode: WorkMode.OneShot, eventEnabled: true);
            touch = new LimitTimer(machine.ClockSource, 1000000, this, "mg-touch",
                workMode: WorkMode.OneShot, eventEnabled: true);
            serial.LimitReached += SendByte;
            touch.LimitReached += () => SetTouch(power && scenario != "absent");
            uart.CharReceived += Receive;
        }

        public GPIO Detect { get; } = new GPIO();

        public void Reset()
        {
            serial.Enabled = touch.Enabled = false;
            power = pressed = overflow = manual = false;
            Detect.Unset();
            used = pending = captures = rejected = 0;
            history.Clear();
            ids.Clear();
        }

        public void OnGPIO(int number, bool value)
        {
            if(number != 0 || power == value) return;
            power = value;
            Log(2, value ? 1 : 0);
            serial.Enabled = touch.Enabled = false;
            // Template IDs survive a power cycle. Incomplete packets and captures do not.
            used = pending = captures = 0;
            SetTouch(false);
            if(power && !manual && scenario != "absent") Arm(touch, 3000);
        }

        private bool manual;

        public void BeginLesson()
        {
            manual = true;
            touch.Enabled = false;
        }

        public void LessonTouch(bool value)
        {
            if(manual && power) SetTouch(value);
        }

        public void EndLesson()
        {
            manual = false;
        }

        private void SetTouch(bool value)
        {
            if(pressed == value) return;
            pressed = value;
            Detect.Set(value);
            Log(3, value ? 1 : 0);
        }

        private static void Arm(LimitTimer timer, ulong us)
        {
            timer.Enabled = false;
            timer.Limit = us;
            timer.ResetValue();
            timer.Enabled = true;
        }

        private void Reject()
        {
            rejected = Math.Min(65535, rejected + 1);
            Log(5, 0);
        }

        private void Receive(byte value)
        {
            Log(6, value);
            if(!power) return;
            if(used == 0 && value != 0x6c) return;
            packet[used++] = value;
            if(used < 7) return;
            used = 0;
            var cmd = packet[3];
            var arg = packet[4];
            if(packet[1] != 0x63 || packet[2] != 0x62 || packet[5] != 0 ||
                packet[6] != ((0x63 + 0x62 + cmd + arg) & 255))
            {
                Reject();
                // Retain a possible header after a truncated frame.
                var next = Array.IndexOf(packet, (byte)0x6c, 1);
                if(next > 0)
                {
                    used = packet.Length - next;
                    Array.Copy(packet, next, packet, 0, used);
                }
                return;
            }
            if(pending != 0) { Reject(); return; }
            Log(0, cmd);
            byte status = 0, result = 0;
            switch(cmd)
            {
                case 0x51:
                    if(!pressed) status = 0xb2;
                    else if(arg > 2) status = 0xc0;
                    else
                    {
                        if(arg == 0) captures = 0;
                        captures |= 1 << arg;
                    }
                    break;
                case 0x7f:
                    if(ids.Contains(arg)) status = 0x93;
                    else if(captures != 7) status = 0x94;
                    else
                    {
                        ids.Add(arg);
                        captures = 0;
                    }
                    break;
                case 0x71:
                    if(!pressed || ids.Count == 0) status = 0x92;
                    else result = ids.Min;
                    break;
                case 0x73:
                    if(!ids.Remove(arg)) status = 0x90;
                    break;
                case 0x54:
                    if(ids.Count == 0) status = 0x90;
                    ids.Clear();
                    captures = 0;
                    break;
                default: Reject(); return;
            }
            // Faults affect the response channel only. A lost reply does not roll back an enrollment.
            if(cmd == 0x7f && scenario == "timeout") { Log(4, 0); return; }
            var echo = cmd == 0x7f && scenario == "stale" ? (byte)0x51 : cmd;
            var sum = (byte)((0x62 + 0x63 + echo + status + result) & 255);
            if(cmd == 0x7f && scenario == "checksum") sum ^= 1;
            reply = new byte[] { 0x6c, 0x62, 0x63, echo, status, result, 0, sum };
            releaseAfterReply = cmd == 0x51;
            pending = reply.Length;
            Arm(serial, 1000);
        }

        private void SendByte()
        {
            if(!power || pending == 0) return;
            var value = reply[reply.Length - pending];
            pending--;
            if(pending != 0) Arm(serial, 87); // 115200 8N1, rounded to microseconds.
            else if(!manual && releaseAfterReply && pressed)
            {
                SetTouch(false);
                Arm(touch, 3000);
            }
            uart.WriteChar(value);
            Log(1, value);
        }

        private void Log(int kind, int value)
        {
            if(history.Count >= 6 * 65536) { overflow = true; return; }
            var us = (uint)machine.ClockSource.CurrentValue.TotalMicroseconds;
            for(int i = 0; i < 4; ++i) history.Add((byte)(us >> (i * 8)));
            history.Add((byte)kind);
            history.Add((byte)value);
        }

        public void Snapshot()
        {
            var path = Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT"), "mg200.bin");
            using(var output = new BinaryWriter(File.Create(path)))
            {
                output.Write((byte)2);
                output.Write(power);
                output.Write(pressed);
                output.Write((ushort)ids.Count);
                output.Write((byte)pending);
                output.Write(overflow);
                output.Write((ushort)rejected);
                output.Write(history.ToArray());
            }
        }

        private readonly IMachine machine;
        private readonly IUART uart;
        private readonly string scenario;
        private readonly LimitTimer serial, touch;
        private readonly SortedSet<byte> ids = new SortedSet<byte>();
        private readonly List<byte> history = new List<byte>();
        private readonly byte[] packet = new byte[7];
        private byte[] reply;
        private bool power, pressed, overflow, releaseAfterReply;
        private int used, pending, captures, rejected;
    }
}
