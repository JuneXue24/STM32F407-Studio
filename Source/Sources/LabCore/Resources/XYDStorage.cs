using System;
using System.IO;
using System.Collections.Generic;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Timers;
using Antmicro.Renode.Time;
using Antmicro.Renode.Peripherals.I2C;
using Antmicro.Renode.Peripherals.SPI;

namespace Antmicro.Renode.Peripherals.Lab
{
    public abstract class XYDMedia
    {
        protected readonly byte[] cells;
        private string path;
        public XYDTrace Trace { get; set; }
        protected long Clock => Trace == null ? 0 : Trace.MediaTime();
        private readonly Queue<string> journal = new Queue<string>();
        protected void Record(string detail, long stamp=-1)
        {
            if(journal.Count == 32) journal.Dequeue();
            journal.Enqueue((stamp<0 ? Clock : stamp) + ":" + detail);
        }
        protected string History(string state) => "MEDIA_" + state + "|" + string.Join("|", journal);
        protected static string Hex(byte[] data) => Convert.ToHexString(data,0,Math.Min(12,data.Length)) + (data.Length>12 ? "..." : "");
        protected void ClearHistory() { journal.Clear(); }

        protected XYDMedia(int size) { cells = new byte[size]; Array.Fill(cells,(byte)0xff); }
        public void UseFile(string file)
        {
            var data = File.ReadAllBytes(file);
            if(data.Length != cells.Length) throw new ArgumentException("Unexpected media length.");
            Array.Copy(data,cells,data.Length);
            path = file;
        }
        protected void Commit(int start, int count)
        {
            if(path == null) return;
            using(var stream = new FileStream(path,FileMode.Open,FileAccess.Write,FileShare.ReadWrite))
            {
                stream.Seek(start,SeekOrigin.Begin);
                stream.Write(cells,start,count);
                stream.Flush();
            }
        }
        public string Inspect(int start, int count)
        {
            if(start<0 || count<1 || count>256 || start>cells.Length-count) return "OUT_OF_RANGE";
            return "HEX_" + Convert.ToHexString(cells,start,count);
        }
    }

    public sealed class XYDEeprom : XYDMedia, II2CPeripheral
    {
        public XYDEeprom() : base(256) {}
        public int DeviceAddress { get; set; } = 0x50;
        public bool WriteDelay { get; set; }
        public bool WPHigh { get; set; }
        private long readyAt;
        private readonly Queue<string> wire = new Queue<string>();
        public long WireTime() => Trace == null ? 0 : Trace.WireTime();
        public int Pointer => pointer;
        public string ByteReport() => "WIRE_" + (wire.Count==0 ? "EMPTY" : string.Join("|", wire));
        public void Wire(string record)
        {
            if(wire.Count>=128) wire.Dequeue();
            wire.Enqueue(record);
        }
        public string AddressState(int target) => target!=DeviceAddress ? "MISS" : Clock < readyAt ? "BUSY" : "ACK";
        private void HardwareByte(string phase, int data, int offset, string status="UNKNOWN")
        {
            Wire(Clock + " I2C1 " + phase + " " + data + " " + offset + " " + status);
        }
        public bool AcceptAddress(int address)
        {
            bool ok = AddressState(address)=="ACK";
            Record("GPIO " + address.ToString("X2") + (ok ? " ACK" : " NACK"));
            return ok;
        }
        public void MasterReply(bool nack) { Record(nack ? "GPIO MASTER NACK" : "GPIO MASTER ACK"); }
        public string MediaReport() => History(pointer.ToString("X2") + (Clock < readyAt ? " BUSY" : " READY"));

        public void Write(byte[] data)
        {
            Trace?.Bus(260, 0x100 | (DeviceAddress << 1));
            foreach(var value in data) Trace?.Bus(260, value);
            HardwareByte("ADDR",DeviceAddress << 1,-1);
            if(data.Length>0) HardwareByte("PTR",data[0],data[0]);
            for(int i=Math.Max(1,data.Length-128);i<data.Length;i++)
            {
                int offset=(data[0]&248)|((data[0]+i-1)&7);
                HardwareByte("WRITE",data[i],offset,WPHigh ? "WP" : i+ (data[0]&7)>8 ? "WRAP" : "UNKNOWN");
            }
            WriteCells(data, false);
        }
        public void WriteCells(byte[] data, bool gpio=true)
        {
            if(data.Length==0) return;
            pointer=data[0];
            if(WPHigh && data.Length>1)
            {
                Record((gpio?"GPIO ":"I2C1 ") + "WRITE " + Hex(data) + " WP_HIGH");
                return;
            }
            int page=pointer&0xf8;
            for(int i=1;i<data.Length;i++)
            {
                cells[pointer]=data[i];
                pointer=page | ((pointer+1)&7);
            }
            if(data.Length>1)
            {
                Commit(page,8);
                if(gpio && WriteDelay) readyAt=Clock+5000000;
            }
            Record((gpio?"GPIO ":"I2C1 ") + (data.Length==1?"PTR ":"WRITE ") + Hex(data)
                + (data.Length-1 > 8-(data[0]&7) ? " WRAP" : ""));
        }
        public byte[] Read(int count=1)
        {
            int start=pointer;
            var result = ReadCells(count,false);
            HardwareByte("ADDR",(DeviceAddress << 1)|1,-1);
            for(int i=Math.Max(0,count-128);i<count;i++) HardwareByte("READ",result[i],(start+i)&255);
            Trace?.Bus(260, 0x100 | (DeviceAddress << 1) | 1);
            foreach(var value in result) Trace?.Bus(260, 0x200 | value);
            return result;
        }
        public byte[] ReadCells(int count, bool gpio=true)
        {
            var start=pointer; var result=new byte[count];
            for(int i=0;i<count;i++){ result[i]=cells[pointer]; pointer=(pointer+1)&255; }
            Record((gpio?"GPIO ":"I2C1 ") + "READ " + start.ToString("X2") + " " + Hex(result));
            return result;
        }
        public void FinishTransmission() {}
        public void Reset() { pointer=0; readyAt=0; wire.Clear(); ClearHistory(); }
        private int pointer;
    }

    // PB14 rising commits the complete SPI transaction, independently of SPE toggles.
    public sealed class XYDNor : XYDMedia, ISPIPeripheral, IGPIOReceiver
    {
        public XYDNor(IMachine machine, int capacityBytes = 8 * 1024 * 1024, byte jedecCapacityId = 0x17, byte deviceId = 0x16) : base(capacityBytes)
        {
            this.jedecCapacityId = jedecCapacityId;
            this.deviceId = deviceId;
            timer = new LimitTimer(machine.ClockSource, 1000000, this, "nor-write",
                                   workMode: WorkMode.Periodic, eventEnabled: true);
            timer.Enabled = false;
            timer.LimitReached += Complete;
        }

        private readonly byte jedecCapacityId;
        private readonly byte deviceId;
        private readonly LimitTimer timer;
        public string ChipInfo() => "NORINFO_" + cells.Length + " " + jedecCapacityId.ToString("X2") + " " + deviceId.ToString("X2");
        private Action pending;
        private bool selected, writeEnabled, asleep, rejectedBusy;
        public bool WPLow { get; set; }
        private byte protection, status2;
        private readonly byte[] tx = new byte[517], rx = new byte[517];
        private string lastProgram = "NONE", eraseReport = "NONE";
        public string EraseReport() => "ERASE_" + eraseReport;
        public GPIO Miso { get; } = new GPIO();
        private bool sck, mosi, software, idleHigh;
        private int bits, incoming;
        private byte outgoing = 255;
        private readonly Queue<string> changes = new Queue<string>();
        private void Remember(string kind, int start, int count, int changed)
        {
            if(changes.Count == 128) changes.Dequeue();
            changes.Enqueue(Clock + " " + kind + " " + start + " " + count + " " + changed);
        }
        public string ChangeReport() => "CHANGES_" + (changes.Count == 0 ? "EMPTY" : string.Join("|", changes));
        public string LastProgram() => "PROGRAM_" + lastProgram;
        private byte sr1 => (byte)(protection | (writeEnabled ? 2 : 0) | (pending != null ? 1 : 0));
        private int command, index, address;
        private readonly List<byte> page=new List<byte>();
        private int protectedStart, protectedEnd;
        private void UpdateRange()
        {
            int bp = (protection >> 2) & 7;
            int blockLen = cells.Length <= 2 * 1024 * 1024 ? Math.Min(cells.Length, 65536 << (bp - 1)) :
                Math.Min(cells.Length, Math.Max(65536, cells.Length >> (7 - bp)));
            int length = bp == 0 ? 0 : bp == 7 ? cells.Length :
                (protection & 64) == 0 ? blockLen : Math.Min(cells.Length, 4096 << Math.Min(3, bp - 1));
            bool bottom = (protection & 32) != 0;
            if((status2 & 0x40) != 0) { bottom = !bottom; length = cells.Length - length; }
            protectedStart = bottom ? 0 : cells.Length - length;
            protectedEnd = protectedStart + length;
        }
        public string MediaReport()
        {
            string range = protectedStart == protectedEnd ? "NONE" :
                protectedStart.ToString("X6") + "-" + (protectedEnd-1).ToString("X6");
            return History(sr1.ToString("X2") + " " + status2.ToString("X2") + " " +
                (asleep ? "SLEEP" : pending != null ? "BUSY" : "READY") + " " + range);
        }

        // Fixed teaching delays in virtual microseconds. No wall-clock task touches the image.
        private void Begin(ulong delay, Action operation)
        {
            pending = operation;
            timer.Limit = delay;
            timer.ResetValue();
            timer.Enabled = true;
        }
        private void Complete()
        {
            timer.Enabled = false;
            var operation = pending;
            pending = null;
            writeEnabled = false;
            operation?.Invoke();
        }
        private string FinishCommand()
        {
            if(rejectedBusy) return " BUSY";
            if(asleep) return " SLEEP";
            if(command == 6 || command == 4 || command == 0xb9)
            {
                if(index != 1) return " INCOMPLETE";
                if(command == 0xb9) asleep = true;
                else writeEnabled = command == 6;
                return "";
            }
            bool status = command == 1 || command == 0x31;
            int size = command==0x20 ? 4096 : command==0x52 ? 32768 : command==0xd8 ? 65536 :
                command==0xc7 || command==0x60 ? cells.Length : 0;
            if(!status && command != 2 && size == 0) return "";
            if(!writeEnabled) return " NO_WEL";
            if(status)
            {
                if(index != 2 && !(command == 1 && index == 3)) return " INCOMPLETE";
                // Evaluate the existing lock before accepting either status byte.
                if((status2 & 1) != 0) { writeEnabled=false; return " SRL_LOCK"; }
                if(WPLow && (protection & 0x80) != 0 && (status2 & 2) == 0)
                {
                    writeEnabled=false;
                    return " SRP_LOCK";
                }
                byte next1 = command == 1 ? (byte)(tx[1] & 0xfc) : protection;
                byte next2 = command == 0x31 ? (byte)(tx[1] & 0x43) :
                    index == 3 ? (byte)(tx[2] & 0x43) : status2;
                Begin(2000, () => { protection = next1; status2 = next2; UpdateRange(); });
                return " ACCEPT";
            }
            if(command == 2 ? page.Count == 0 : index != (size == cells.Length ? 1 : 4)) return " INCOMPLETE";
            int start = command == 2 ? address & ~255 : address & ~(size-1);
            if(start < protectedEnd && start + Math.Max(256,size) > protectedStart)
            {
                writeEnabled = false;
                return " PROTECTED";
            }
            if(command == 2)
            {
                var payload = page.ToArray();
                int offset = address & 255;
                // Capture the request now. Status polling can overwrite index and address.
                int requested = index - 4;
                Begin(2000, () => {
                    string before = Convert.ToHexString(cells,start,256);
                    int changed = 0;
                    for(int i=0;i<payload.Length;i++)
                    {
                        int cell = start | ((offset+i)&255);
                        byte old = cells[cell];
                        cells[cell] &= payload[i];
                        if(old != cells[cell]) changed++;
                    }
                    Commit(start,256);
                    Remember("PROGRAM",start + offset,requested,changed);
                    lastProgram = (start + offset).ToString("X6") + " " + requested + " " +
                        before + " " + Convert.ToHexString(cells,start,256) +
                        (requested <= 256 ? " " + Convert.ToHexString(payload) : "");
                });
                return offset + index - 4 > 256 ? " ACCEPT WRAP" : " ACCEPT";
            }
            ulong delay = size == 4096 ? 20000UL : size == cells.Length ? 200000UL : 60000UL;
            string details = command.ToString("X2") + " " + address.ToString("X6") + " " + delay;
            eraseReport = "BUSY " + details;
            Begin(delay, () => {
                int changed = 0;
                for(int i=start; i<start+size; i++) if(cells[i]!=255) changed++;
                Array.Fill(cells,(byte)255,start,size);
                Commit(start,size);
                Remember("ERASE",start,size,changed);
                eraseReport = "DONE " + details + " " + changed;
            });
            return " ACCEPT";
        }

        // GPIO input changes are not necessarily echoed by the port output lines.
        private void DriveMiso(bool high)
        {
            Miso.Set(high);
            Trace?.OnGPIO(6, high);
        }

        public void OnGPIO(int number,bool level)
        {
            if(number==2) { mosi=level; return; }
            if(number==1)
            {
                if(sck==level) return;
                sck=level;
                if(!selected) return;
                // Modes 0 and 3: sample MSB first on rising edges, drive on falling edges.
                if(!level)
                {
                    if(bits==0) outgoing=Reply(index);
                    DriveMiso((outgoing & (128 >> bits))!=0);
                    return;
                }
                if(!software && bits==0 && index==0) DriveMiso(true);
                software=true;
                incoming=(incoming<<1)|(mosi ? 1 : 0);
                if(++bits==8)
                {
                    AcceptByte((byte)incoming, outgoing);
                    bits=0; incoming=0;
                }
                return;
            }
            if(number!=0 || selected==!level) return;
            Trace?.Bus(261, level ? 0x201 : 0x200);
            if(selected && index>0)
            {
                int capacity = command == 0x0b ? 517 : command == 3 ? 516 : command == 2 ? 260 : 12;
                int count=Math.Min(index,capacity);
                var note = bits==0 ? FinishCommand() : " INCOMPLETE BITS" + bits;
                var path = software ? (idleHigh ? " GPIO3" : " GPIO0") : "";
                Record(Convert.ToHexString(tx,0,count) + " " + Convert.ToHexString(rx,0,count) + " " + index + note + path, Trace?.LastSpiTime ?? -1);
            }
            selected=!level; index=0; address=0; command=-1; rejectedBusy=false; page.Clear();
            bits=incoming=0; outgoing=255; idleHigh=sck; software=false;
        }

        public byte Transmit(byte value)
        {
            if(!selected) return 0xff;
            byte result=Reply(index);
            AcceptByte(value, result);
            return result;
        }

        // Preparing MISO must not advance the address or alter status.
        private byte Reply(int n)
        {
            if(n==0 || asleep || rejectedBusy) return 0xff;
            switch(command)
            {
                case 0x9f: return n==1?(byte)0xef:n==2?(byte)0x40:n==3?jedecCapacityId:(byte)0xff;
                case 0x05: return sr1;
                case 0x35: return status2;
                case 0x15: return 0;
                case 0xab: return n>=4?deviceId:(byte)0xff;
                case 0x90: return n<4?(byte)0xff:((n-4)%2==0?(byte)0xef:deviceId);
                case 3: return n>=4 ? cells[address] : (byte)255;
                case 0x0b: return n>=5 ? cells[address] : (byte)255;
                default: return 0xff;
            }
        }

        private void AcceptByte(byte value, byte result)
        {
            int n=index++;
            if(n<tx.Length) { tx[n]=value; rx[n]=result; }
            Trace?.Bus(261, (value << 12) | 0x400 | result);
            if(n==0)
            {
                command=value;
                rejectedBusy = pending != null && command != 5 && command != 0x35 && command != 0x15;
                if(!rejectedBusy && command==0xab) asleep=false;
                return;
            }
            if(asleep || rejectedBusy) return;
            if(n<=3){ address=((address<<8)|value)&(cells.Length-1); return; }
            if(command==3 || (command==0x0b && n>4)) address=(address+1)&(cells.Length-1);
            if(command==2 && writeEnabled && page.Count<256) page.Add(value);
            else if(command==2 && writeEnabled) page[(n-4)&255]=value;
        }
        public void FinishTransmission() {}
        public void Reset(){ changes.Clear(); lastProgram=eraseReport="NONE"; sck=mosi=software=idleHigh=false; bits=incoming=0; outgoing=255; Miso.Set(false); timer.Enabled=false; pending=null; rejectedBusy=false; ClearHistory(); selected=false; writeEnabled=false; asleep=false; command=-1; index=0; page.Clear(); }
    }

    // A pluggable 256-register teaching peripheral for the extension headers.
    public sealed class XYDI2CRegisters : II2CPeripheral
    {
        public void Write(byte[] data){ if(data.Length==0)return; pointer=data[0]; for(int i=1;i<data.Length;i++) bank[pointer++]=data[i]; }
        public byte[] Read(int n=1){ var b=new byte[n]; for(int i=0;i<n;i++) b[i]=bank[pointer++]; return b; }
        public void FinishTransmission() {}
        public void Reset(){ pointer=0; Array.Clear(bank,0,256); }
        public void SetRegister(byte address,byte value){ bank[address]=value; }
        public byte GetRegister(byte address){ return bank[address]; }
        private byte pointer;
        private readonly byte[] bank=new byte[256];
    }
    public sealed class XYDSpiRegisters : ISPIPeripheral, IGPIOReceiver
    {
        public void OnGPIO(int number,bool level){ selected=!level; first=true; }
        public byte Transmit(byte value)
        {
            if(!selected)return 0xff;
            if(first){ first=false; read=(value&128)!=0; pointer=(byte)(value&127); return 0; }
            if(read)return bank[pointer++&127];
            bank[pointer++&127]=value; return 0;
        }
        public void FinishTransmission(){}
        public void Reset(){ selected=false; first=true; Array.Clear(bank,0,128); }
        public void SetRegister(byte n,byte b){ bank[n&127]=b; }
        public byte GetRegister(byte n){ return bank[n&127]; }
        private readonly byte[] bank=new byte[128];
        private bool selected,first,read;
        private byte pointer;
    }
}
