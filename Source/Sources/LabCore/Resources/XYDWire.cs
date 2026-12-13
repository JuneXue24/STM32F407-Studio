using System;
using System.Collections.Generic;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.SD;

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
    // GPIO I2C and hardware I2C1 address the same on-board EEPROM and byte pointer.
    public sealed class XYDSoftI2C : IPeripheral, IGPIOReceiver
    {
        public XYDSoftI2C(XYDEeprom eeprom){ chip=eeprom;Reset(); }
        private readonly XYDEeprom chip;
        public GPIO SDA {get;}=new GPIO();
        private bool clock, data, active, addressed, reading, ack, ackSeen, expectAddress, sendDone;
        private int bits, value, outbound;
        private readonly List<byte> packet=new List<byte>();
        private void Commit(){if(addressed && !reading && packet.Count>0)chip.WriteCells(packet.ToArray());packet.Clear();}
        private void Start(){Commit();active=true;expectAddress=true;addressed=reading=ack=ackSeen=sendDone=false;bits=value=0;SDA.Set(true);}
        public void Reset(){clock=data=true;active=addressed=reading=ack=false;packet.Clear();SDA.Set(true);}
        public void OnGPIO(int pin,bool high){
            if(pin==1){
                if(clock && high!=data){
                    if(!high)Start();
                    else if(active){Commit();active=false;SDA.Set(true);}
                }
                data=high;return;
            }
            if(pin!=0 || clock==high)return;
            clock=high;
            if(!active)return;
            if(high){
                if(ack){ackSeen=true;return;}
                if(reading && addressed){
                    if(sendDone){chip.MasterReply(data);if(data){active=false;SDA.Set(true);}else{sendDone=false;bits=0;outbound=chip.ReadCells(1)[0];}}
                    else bits++;
                    return;
                }
                value=(value<<1)|(data?1:0);
                if(++bits==8){
                    if(expectAddress){addressed=chip.AcceptAddress(value>>1);reading=addressed && (value&1)!=0;expectAddress=false;}
                    else if(addressed)packet.Add((byte)value);
                    bits=value=0;ack=true;ackSeen=false;
                }
            }else if(ack){
                if(!ackSeen){SDA.Set(!addressed);return;}
                ack=false;SDA.Set(true);if(reading && addressed){outbound=chip.ReadCells(1)[0];SDA.Set((outbound&128)!=0);}
            }else if(reading && addressed){
                if(bits==8){sendDone=true;SDA.Set(true);}
                else SDA.Set((outbound&(128>>bits))!=0);
            }
        }
    }
}

