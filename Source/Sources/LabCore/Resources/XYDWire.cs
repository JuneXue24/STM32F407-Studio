using System;
using System.Collections.Generic;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals.SD;
using Antmicro.Renode.Peripherals.Bus;
using Antmicro.Renode.Peripherals.GPIOPort;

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
    // Model the PB7 open-drain input buffer without feeding the EEPROM's SDA
    // back into the master's output path (which would generate false STARTs).
    [AllowedTranslations(AllowedTranslation.WordToDoubleWord)]
    public sealed class XYDPortB : STM32_GPIOPort, IDoubleWordPeripheral
    {
        public XYDPortB(IMachine machine, uint modeResetValue = 0, uint outputSpeedResetValue = 0,
            uint pullUpPullDownResetValue = 0, uint numberOfAFs = 16, List<List<int>> invertedAFPins = null)
            : base(machine, modeResetValue, outputSpeedResetValue, pullUpPullDownResetValue, numberOfAFs, invertedAFPins) {}

        private const uint SdaMask = 1u << 7;
        private bool slaveLow, openDrain;

        public override void Reset()
        {
            base.Reset();
            slaveLow = openDrain = false;
        }

        public override void OnGPIO(int number, bool value)
        {
            if(number == 7) slaveLow = !value;
            base.OnGPIO(number, value);
        }

        public new void WriteDoubleWord(long offset, uint value)
        {
            base.WriteDoubleWord(offset, value);
            if(offset == 4) openDrain = (value & SdaMask) != 0;
        }

        public new uint ReadDoubleWord(long offset)
        {
            uint value = base.ReadDoubleWord(offset);
            if(offset == 4) return (value & ~SdaMask) | (openDrain ? SdaMask : 0u);
            if(offset == 0x10 && slaveLow && openDrain && ((base.ReadDoubleWord(0) >> 14) & 3) == 1)
                return value & ~SdaMask;
            return value;
        }
    }

    // GPIO I2C and hardware I2C1 address the same on-board EEPROM and byte pointer.
    public sealed class XYDSoftI2C : IPeripheral, IGPIOReceiver
    {
        public XYDSoftI2C(XYDEeprom eeprom){ chip=eeprom;Reset(); }
        private readonly XYDEeprom chip;
        public GPIO SDA {get;}=new GPIO();
        private bool clock, data, active, addressed, reading, ack, ackSeen, expectAddress, sendDone;
        private int bits, value, outbound;
        private bool frameOpen;
        private int offset, pendingByte;
        private string phase, status;
        private readonly List<long> edges=new List<long>(9);
        private void Marker(string name)
        {
            chip.Wire(chip.WireTime()+" GPIO "+name+" -1 -1 NONE");
            edges.Clear();
        }
        private void Emit(int b, string kind, int cell, string reply)
        {
            if(edges.Count==9)
                chip.Wire(edges[0]+" GPIO "+kind+" "+b+" "+cell+" "+reply+" "+string.Join(",", edges));
            edges.Clear();
        }
        private void ReadNext()
        {
            offset=chip.Pointer;
            outbound=chip.ReadCells(1)[0];
        }
        private readonly List<byte> packet=new List<byte>();
        private void Commit(){if(addressed && !reading && packet.Count>0)chip.WriteCells(packet.ToArray());packet.Clear();}
        private void Start(){Commit();Marker(frameOpen?"RESTART":"START");frameOpen=true;active=true;expectAddress=true;addressed=reading=ack=ackSeen=sendDone=false;bits=value=0;SDA.Set(true);}
        public void Reset(){clock=data=true;frameOpen=active=addressed=reading=ack=false;edges.Clear();packet.Clear();SDA.Set(true);}
        public void OnGPIO(int pin,bool high){
            if(pin==1){
                if(clock && high!=data){
                    if(!high)Start();
                    else if(frameOpen){Commit();Marker("STOP");frameOpen=active=false;SDA.Set(true);}
                }
                data=high;return;
            }
            if(pin!=0 || clock==high)return;
            clock=high;
            if(!active)return;
            if(high){
                edges.Add(chip.WireTime());
                if(ack){ackSeen=true;Emit(pendingByte,phase,offset,status);return;}
                if(reading && addressed){
                    if(sendDone){
                        Emit(outbound,"READ",offset,data?"END":"ACK");
                        chip.MasterReply(data);
                        if(data){active=false;SDA.Set(true);}else{sendDone=false;bits=0;ReadNext();}
                    }
                    else bits++;
                    return;
                }
                value=(value<<1)|(data?1:0);
                if(++bits==8){
                    pendingByte=value;
                    if(expectAddress){
                        phase="ADDR";offset=-1;status=chip.AddressState(value>>1);
                        addressed=chip.AcceptAddress(value>>1);reading=addressed && (value&1)!=0;expectAddress=false;
                    }else if(addressed){
                        int n=packet.Count;
                        phase=n==0?"PTR":"WRITE";
                        offset=n==0 ? value : (packet[0]&248)|((packet[0]+n-1)&7);
                        status=n>0 && chip.WPHigh?"WP":n>0 && (packet[0]&7)+n>8?"WRAP":"ACK";
                        packet.Add((byte)value);
                    }else{
                        phase="IGNORED";offset=-1;status="NACK";
                    }
                    bits=value=0;ack=true;ackSeen=false;
                }
            }else if(ack){
                if(!ackSeen){SDA.Set(!addressed);return;}
                ack=false;SDA.Set(true);if(reading && addressed){ReadNext();SDA.Set((outbound&128)!=0);}
            }else if(reading && addressed){
                if(bits==8){sendDone=true;SDA.Set(true);}
                else SDA.Set((outbound&(128>>bits))!=0);
            }
        }
    }
}

