using System;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    public sealed class XYDDisplay : IWordPeripheral, IDoubleWordPeripheral, IBytePeripheral, IKnownSize, IGPIOReceiver
    {
        public XYDDisplay(){ Reset(); }
        public long Size => 0x40000;
        private readonly ushort[] frame = new ushort[240*320];
        private readonly int[] args = new int[4];
        private int cmd,arg,x0,x1,y0,y1,x,y,direction,format,readIndex,red,green;
        private int revision;
        private bool enabled,sleeping,backlight;
        public void Reset()
        {
            x0=y0=x=y=direction=cmd=arg=0; x1=239; y1=319; format=0x55;
            sleeping=true; enabled=false; backlight=false; Array.Clear(frame,0,frame.Length); revision++;
            Pen.Set(true); Miso.Set(false); cs=true; clk=false; bits=0; sample=0; pressed=false;
        }
        private int PixelIndex()
        {
            int xx=(direction&32)!=0?y:x, yy=(direction&32)!=0?x:y;
            if((direction&64)!=0) xx=239-xx;
            if((direction&128)!=0) yy=319-yy;
            return xx>=0 && xx<240 && yy>=0 && yy<320?yy*240+xx:-1;
        }
        private void Next(){ if(++x>x1){x=x0;if(++y>y1)y=y0;} }
        public void WriteWord(long offset,ushort value)
        {
            if((offset&0x20000)==0)
            {
                cmd=value&255; arg=readIndex=0;
                if(cmd==1) Reset();
                if(cmd==0x2c || cmd==0x2e){x=x0; y=y0;}
                if(cmd==0x10 || cmd==0x11){sleeping=cmd==0x10; revision++;}
                if(cmd==0x28 || cmd==0x29){enabled=cmd==0x29; revision++;}
                return;
            }
            if(cmd==0x2a || cmd==0x2b){
                args[arg++%4]=value&255;
                if(arg==4){int start=args[0]*256+args[1],end=args[2]*256+args[3];if(cmd==0x2a){x0=start;x1=end;}else{y0=start;y1=end;}}
            }else if(cmd==0x36){direction=value&255;}
            else if(cmd==0x3a){format=value&255;}
            else if(cmd==0x2c || cmd==0x3c){
                int color=value;
                if((format&7)==6){int c=value&255;switch((arg++)%3){case 0:red=c;return;case 1:green=c;return;}color=((red&248)<<8)|((green&252)<<3)|(c>>3);}
                int idx=PixelIndex();
                if(idx>=0){frame[idx]=(ushort)color;revision++;}
                Next();
            }
        }
        public ushort ReadWord(long offset)
        {
            if((offset&0x20000)==0)return 0;
            int i=readIndex++;
            if(cmd==0xd3 || cmd==4) return i==2?(ushort)0x93:i==3?(ushort)0x41:(ushort)0;
            if(cmd==0x0b)return (ushort)direction;
            if(cmd==0x2e && i>0){int idx=PixelIndex();Next();return idx<0?(ushort)0:frame[idx];}
            return 0;
        }
        public byte ReadByte(long offset)=> (byte)ReadWord(offset);
        public uint ReadDoubleWord(long offset)=>ReadWord(offset);
        public void WriteByte(long offset,byte v)=>WriteWord(offset,v);
        public void WriteDoubleWord(long offset,uint v)=>WriteWord(offset,(ushort)v);
        private string frameFile;
        public void SetFrameFile(string path){frameFile=Path.Combine(Environment.GetEnvironmentVariable("XYD_SESSION_ROOT")??Path.GetDirectoryName(Path.GetFullPath(path)),"panel.rgb");}
        public string Capture(int previous)
        {
            if(previous!=revision){
                byte[] raw=new byte[frame.Length*2];
                if(enabled && !sleeping && backlight) Buffer.BlockCopy(frame,0,raw,0,raw.Length);
                if(frameFile!=null) File.WriteAllBytes(frameFile,raw);
            }
            return "FRAME_"+revision;
        }
        public ushort PeekPixel(int px,int py)=>frame[py*240+px];

        // XPT2046-compatible GPIO touch interface, MSB first and active-low PENIRQ.
        public GPIO Pen { get; }=new GPIO();
        public GPIO Miso { get; }=new GPIO();
        private bool cs,clk,mosi,pressed;
        private int bits,input,sample,px,py;
        public void Touch(int x,int y,bool down)
        {
            px=Math.Clamp(x,0,4095); py=Math.Clamp(y,0,4095); pressed=down; Pen.Set(!down);
        }
        public void OnGPIO(int n,bool level)
        {
            if(n==3){if(backlight!=level){backlight=level;revision++;}return;}
            if(n==0){cs=level;if(cs){bits=input=sample=0;Miso.Unset();}return;}
            if(n==1){mosi=level;return;}
            if(n!=2)return;
            if(!cs && !clk && level){
                if(bits>0 || mosi){input=(input<<1)|(mosi?1:0); if(++bits==8){
                    int channel=(input>>4)&7;
                    sample=(channel==5?px:channel==1?py:channel==3 && pressed?1000:0)<<3;
                    bits=input=0;
                }}
            }
            if(!cs && clk && !level){Miso.Set((sample&0x8000)!=0);sample=(sample<<1)&65535;}
            clk=level;
        }
    }
}
