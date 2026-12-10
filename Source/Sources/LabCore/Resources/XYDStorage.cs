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
        public XYDTrace Trace { get; set; }
        public void Write(byte[] data)
        {
            Trace?.Bus(260, 0x100 | (0x50 << 1));
            foreach(var value in data) Trace?.Bus(260, value);
            WriteCells(data);
        }
        public void WriteCells(byte[] data)
        {
            if(data.Length==0) return;
            pointer=data[0];
            int page=pointer&0xf8;
            for(int i=1;i<data.Length;i++)
            {
                cells[pointer]=data[i];
                pointer=page | ((pointer+1)&7);
            }
            if(data.Length>1) Commit(page,8);
        }
        public byte[] Read(int count=1)
        {
            var result = ReadCells(count);
            Trace?.Bus(260, 0x100 | (0x50 << 1) | 1);
            foreach(var value in result) Trace?.Bus(260, 0x200 | value);
            return result;
        }
        public byte[] ReadCells(int count)
        {
            var result=new byte[count];
            for(int i=0;i<count;i++){ result[i]=cells[pointer]; pointer=(pointer+1)&255; }
            return result;
        }
        public void FinishTransmission() {}
        public void Reset() { pointer=0; }
        private int pointer;
    }

    // PB14 rising commits the complete SPI transaction, independently of SPE toggles.
    public sealed class XYDNor : XYDMedia, ISPIPeripheral, IGPIOReceiver
    {
        public XYDNor() : base(8*1024*1024) {}
        public XYDTrace Trace { get; set; }
        private bool selected, writeEnabled, asleep;
        private int command, index, address;
        private readonly List<byte> page=new List<byte>();
        public void OnGPIO(int number,bool level)
        {
            if(number!=0 || selected==!level) return;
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
            if(selected && command==0xb9) asleep=true;
            Trace?.Bus(261, level ? 0x201 : 0x200);
            selected=!level; index=0; address=0; command=-1; page.Clear();
        }
        public byte Transmit(byte value)
        {
            var result = Exchange(value);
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
                case 0x05: return writeEnabled?(byte)2:(byte)0;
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
        public void Reset(){ selected=false; writeEnabled=false; asleep=false; command=-1; index=0; page.Clear(); }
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
