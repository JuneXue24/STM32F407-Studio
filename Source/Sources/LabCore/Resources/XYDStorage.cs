using System;
using System.IO;
using System.Collections.Generic;
using Antmicro.Renode.Core;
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
        private long readyAt;
        public bool AcceptAddress(int address)
        {
            bool ok = address == DeviceAddress && Clock >= readyAt;
            Record("GPIO " + address.ToString("X2") + (ok ? " ACK" : " NACK"));
            return ok;
        }
        public void MasterReply(bool nack) { Record(nack ? "GPIO MASTER NACK" : "GPIO MASTER ACK"); }
        public string MediaReport() => History(pointer.ToString("X2") + (Clock < readyAt ? " BUSY" : " READY"));

        public void Write(byte[] data)
        {
            Trace?.Bus(260, 0x100 | (DeviceAddress << 1));
            foreach(var value in data) Trace?.Bus(260, value);
            WriteCells(data, false);
        }
        public void WriteCells(byte[] data, bool gpio=true)
        {
            if(data.Length==0) return;
            pointer=data[0];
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
            var result = ReadCells(count,false);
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
        public void Reset() { pointer=0; readyAt=0; ClearHistory(); }
        private int pointer;
    }

    // PB14 rising commits the complete SPI transaction, independently of SPE toggles.
    public sealed class XYDNor : XYDMedia, ISPIPeripheral, IGPIOReceiver
    {
        public XYDNor() : base(8*1024*1024) {}
        private bool selected, writeEnabled, asleep;
        private readonly byte[] tx = new byte[12], rx = new byte[12];
        private byte sr1 => (byte)(writeEnabled ? 2 : 0);
        public string MediaReport() => History(sr1.ToString("X2") + " 00 " + (asleep?"SLEEP":"READY"));
        private int command, index, address;
        private readonly List<byte> page=new List<byte>();
        public void OnGPIO(int number,bool level)
        {
            if(number!=0 || selected==!level) return;
            bool canWrite = writeEnabled && !asleep;
            if(selected && !asleep && writeEnabled)
            {
                if(command==2 && index>=4 && page.Count>0)
                {
                    int start=address&~255;
                    for(int i=0;i<page.Count;i++) cells[start|((address+i)&255)] &= page[i];
                    Commit(start,256); writeEnabled=false;
                }
                int size=command==0x20?4096:command==0x52?32768:command==0xd8?65536:0;
                if(size>0 && index>=4) { int start=address&~(size-1); Array.Fill(cells,(byte)255,start,size); Commit(start,size); writeEnabled=false; }
                if(command==0x60 || command==0xc7) { Array.Fill(cells,(byte)255); Commit(0,cells.Length); writeEnabled=false; }
            }
            Trace?.Bus(261, level ? 0x201 : 0x200);
            if(selected && index>0)
            {
                int count=Math.Min(index,tx.Length);
                string note=asleep?" SLEEP":"";
                if(command==2 || command==0x20 || command==0x52 || command==0xd8 || command==0x60 || command==0xc7)
                {
                    if(!canWrite) note+=" BLOCKED";
                    else if(writeEnabled) note+=" INCOMPLETE";
                    else if(command==2 && (address&255)+index-4>256) note+=" WRAP";
                }
                Record(Convert.ToHexString(tx,0,count) + " " + Convert.ToHexString(rx,0,count) + " " + index + note, Trace?.LastSpiTime ?? -1);
            }
            if(selected && command==0xb9) asleep=true;
            selected=!level; index=0; address=0; command=-1; page.Clear();
        }
        public byte Transmit(byte value)
        {
            var result = Exchange(value);
            if(selected && index>0 && index<=tx.Length) { tx[index-1]=value; rx[index-1]=result; }
            if(selected) Trace?.Bus(261, (value << 12) | 0x400 | result);
            return result;
        }
        private byte Exchange(byte value)
        {
            if(!selected) return 0xff;
            int n=index++;
            if(n==0)
            {
                command=value;
                if(command==0xab) asleep=false;
                if(!asleep && command==6) writeEnabled=true;
                if(!asleep && command==4) writeEnabled=false;
                return 0xff;
            }
            if(asleep) return 0xff;
            switch(command)
            {
                case 0x9f: return n==1?(byte)0xef:n==2?(byte)0x40:n==3?(byte)0x17:(byte)0xff;
                case 0x05: return sr1;
                case 0x35: case 0x15: return 0;
                case 0xab: return n>=4?(byte)0x16:(byte)0xff;
                case 0x90: return n<4?(byte)0xff:((n-4)%2==0?(byte)0xef:(byte)0x16);
            }
            if(n<=3){ address=((address<<8)|value)&(cells.Length-1); return 0xff; }
            if(command==3 || (command==0x0b && n>4))
            {
                byte v=cells[address]; address=(address+1)&(cells.Length-1); return v;
            }
            if(command==2 && writeEnabled && page.Count<256) page.Add(value);
            else if(command==2 && writeEnabled) page[(n-4)&255]=value;
            return 0xff;
        }
        public void FinishTransmission() {}
        public void Reset(){ ClearHistory(); selected=false; writeEnabled=false; asleep=false; command=-1; index=0; page.Clear(); }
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
