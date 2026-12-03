using System;
using System.IO;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.Bus;

namespace Antmicro.Renode.Peripherals.Lab
{
    // STM32F407 SDIO register window. Data travels through the 32-bit FIFO.
    public sealed class XYDSdio : IDoubleWordPeripheral, IKnownSize, IDisposable
    {
        public long Size => 0x400;
        public GPIO IRQ {get;}=new GPIO();
        public GPIO DMAReceive {get;}=new GPIO();
        private readonly uint[] reg=new uint[17], response=new uint[4];
        private uint flags,mask,arg,cmd,lastCommand,length,dataCtrl,remaining,blockSize;
        private long offset;
        private bool app,selected,reading,writing,multi;
        private int state;
        private FileStream file;
        private byte[] special;
        private int specialPos;
        public XYDSdio(){Reset();}
        public void UseFile(string path){
            file?.Dispose();file=new FileStream(path,FileMode.Open,FileAccess.ReadWrite,FileShare.ReadWrite);
        }
        public void Reset(){
            Array.Clear(reg,0,reg.Length); Array.Clear(response,0,response.Length);
            flags=mask=arg=cmd=lastCommand=length=dataCtrl=remaining=0;
            blockSize=512;state=0;app=selected=reading=writing=multi=false;special=null;
            IRQ.Set(false);DMAReceive.Set(false);
        }
        public void Dispose(){file?.Dispose();}
        private bool HighCapacity => file!=null && file.Length>=2147483648L;
        private uint Status => (uint)(state<<9)|256;
        private uint DynamicFlags(){
            uint value=1u<<18;
            if(reading && remaining>0){value|=(1u<<13)|(1u<<21);if(remaining>=32)value|=1u<<15; if(remaining>=128)value|=1u<<17;}
            else value|=1u<<19;
            if(writing && remaining>0)value|=(1u<<12)|(1u<<14);
            return value;
        }
        private void Update(){IRQ.Set(((flags|DynamicFlags())&mask)!=0);}
        private void Complete(){flags|=(1u<<8)|(1u<<10);reading=writing=false;state=4;file?.Flush();Update();}
        private void StartData(bool read,long position,byte[] fixedData=null){
            offset=position;reading=read;writing=!read;special=fixedData;specialPos=0;
            remaining=fixedData!=null ? (uint)fixedData.Length : (length==0 ? blockSize:length);
            if(fixedData==null && (offset<0 || offset+remaining>file.Length)){flags|=1u<<3;reading=writing=false;}
            else state=read ? 5:6;
        }
        private void StartCommand(uint value){
            cmd=value;lastCommand=value&63;
            if((value&1024)==0)return;
            bool ac=app;app=false;Array.Clear(response,0,4);
            if(file==null){if((value&0xc0)!=0)flags|=1u<<2;else flags|=1u<<7;Update();return;}
            uint c=lastCommand;response[0]=Status;
            switch(c){
            case 0:state=0;selected=false;reading=writing=false;break;
            case 2:case 10:
                response[0]=0x03585958;response[1]=0x59445344;response[2]=0x10140732;response[3]=0x012701ff;state=c==2?2:state;break;
            case 3:state=3;response[0]=(1u<<16)|Status;break;
            case 6:
                if(!ac)StartData(true,0,new byte[64]);break;
            case 7:selected=(arg>>16)==1;state=selected?4:3;response[0]=Status;break;
            case 8:response[0]=arg&0xfff;break;
            case 9:
                // CSD v1 derives capacity from C_SIZE, C_SIZE_MULT and READ_BL_LEN.
                if(HighCapacity){uint cap=(uint)(file.Length/524288-1);response[0]=0x400e0032;response[1]=0x5b590000|(cap>>16);response[2]=cap<<16|0x7f80;response[3]=0x0a4000ff;}
                else {
                    int exp=0;long units=file.Length/512/4;
                    while(units>4096 && exp<7){units/=2;exp++;}
                    uint cap=(uint)Math.Max(0,units-1);
                    response[0]=0x000e0032;response[1]=0x5b590000|(cap>>10);response[2]=(cap&1023)<<22 | (uint)exp<<15 | 0x7f80;response[3]=0x0a4000ff;
                }break;
            case 12:reading=writing=false;state=4;break;
            case 13:if(ac)StartData(true,0,new byte[64]);break;
            case 16:if(arg>0 && arg<=2048)blockSize=arg;break;
            case 17:case 18:case 24:case 25:
                multi=c==18 || c==25;
                if(!selected){response[0]|=1u<<22;break;}
                StartData(c<24,HighCapacity?(long)arg*512:arg);break;
            case 41:if(ac){state=1;response[0]=0x80ff8000u|(HighCapacity?1u<<30:0);}else response[0]|=1u<<22;break;
            case 51:if(ac)StartData(true,0,new byte[]{2,5,0,0,0,0,0,0});break;
            case 55:app=true;response[0]=Status|32;break;
            default:response[0]|=1u<<22;break;
            }
            flags|=(value&0xc0)!=0 ? 1u<<6:1u<<7;Update();
            if(reading && (dataCtrl&8)!=0){DMAReceive.Blink();}
        }
        private uint FifoRead(){
            if(!reading || remaining==0)return 0;
            uint word=0;int n=(int)Math.Min(4,remaining);if(special==null)file.Position=offset;
            for(int i=0;i<n;i++){int b=special==null?file.ReadByte():special[specialPos++];word|=(uint)Math.Max(0,b)<<(8*i);}
            offset+=n;remaining-=(uint)n;if(remaining==0)Complete();else Update();return word;
        }
        private void FifoWrite(uint word){
            if(!writing || remaining==0)return;
            int n=(int)Math.Min(4,remaining);file.Position=offset;
            for(int i=0;i<n;i++)file.WriteByte((byte)(word>>(8*i)));
            offset+=n;remaining-=(uint)n;if(remaining==0)Complete();else Update();
        }
        public uint ReadDoubleWord(long o){
            if(o>=0x80 && o<=0xbc)return FifoRead();
            if(o>=0x14 && o<=0x20)return response[(o-0x14)/4];
            switch(o){case 8:return arg;case 12:return cmd&~1024u;case 16:return lastCommand;case 0x28:return length;case 0x2c:return dataCtrl;
                case 0x30:return remaining;case 0x34:return flags|DynamicFlags();case 0x3c:return mask;case 0x48:return (remaining+3)/4;default:return o<reg.Length*4?reg[o/4]:0;}
        }
        public void WriteDoubleWord(long o,uint v){
            if(o>=0x80 && o<=0xbc){FifoWrite(v);return;}
            switch(o){
                case 8:arg=v;return;case 12:StartCommand(v);return;
                case 0x28:length=v&0x01ffffff;if((reading||writing)&&special==null&&length!=0)remaining=length;return;
                case 0x2c:dataCtrl=v;if(reading&&(v&8)!=0)DMAReceive.Blink();return;
                case 0x38:flags&=~v;Update();return;case 0x3c:mask=v;Update();return;
                default:if(o<reg.Length*4)reg[o/4]=v;return;
            }
        }
    }
}

