using System;
using System.Globalization;
using Antmicro.Renode.Core;
using Antmicro.Renode.Time;
using Antmicro.Renode.Peripherals.CPU;
using Antmicro.Renode.Peripherals.Timers;

namespace Antmicro.Renode.Peripherals.Lab
{
    internal static class LessonTime
    {
        public static double Now(IMachine machine) {
            if(machine.SystemBus.TryGetCurrentCPU(out ICPU cpu)) cpu.SyncTime();
            return machine.ClockSource.CurrentValue.TotalMicroseconds;
        }
    }

    public sealed class XYDRange : IPeripheral, IGPIOReceiver
    {
        public XYDRange(IMachine machine, int minTrigger, int responseDelay, int speed, int distance, bool target)
        {
            this.machine=machine;this.minTrigger=minTrigger;this.responseDelay=responseDelay;this.speed=speed;
            Distance=distance;Target=target;
            timer=new LimitTimer(machine.ClockSource,1000000,this,"echo",workMode:WorkMode.OneShot,eventEnabled:true);
            timer.LimitReached+=Advance;
        }
        private readonly IMachine machine;
        private readonly LimitTimer timer;
        private readonly int minTrigger,responseDelay,speed;
        public int Distance {get;set;}
        public bool Target {get;set;}
        public GPIO Echo {get;}=new GPIO();
        private int phase,width,triggers;
        private bool previous;
        private double start;
        public void Reset(){timer.Enabled=false;phase=width=triggers=0;previous=false;Echo.Unset();}
        public void OnGPIO(int number,bool high) {
            if(number!=0 || previous==high)return;
            previous=high;
            var now=LessonTime.Now(machine);
            if(high){start=now;return;}
            if(phase!=0 || now-start+0.001<minTrigger)return;
            triggers++;
            width=Target?(int)Math.Round(20000.0*Distance/speed):0;
            if(width>0){phase=1;Arm(responseDelay);}
        }
        private void Arm(int delay){timer.Enabled=false;timer.Limit=(ulong)Math.Max(1,delay);timer.ResetValue();timer.Enabled=true;}
        private void Advance(){
            if(phase==1){phase=2;Echo.Set();Arm(width);}
            else {phase=0;Echo.Unset();}
        }
        public string Sample(){return "RANGE_"+triggers+","+width;}
    }

    // GPIO pulse widths are measured in virtual time. AF PWM is decoded from the
    // selected timer's live registers and the session timer input clock.
    public sealed class XYDSignal : IPeripheral, IGPIOReceiver
    {
        public XYDSignal(IMachine machine,int port,int pin,int apb1MHz,int apb2MHz){this.machine=machine;this.port=port;this.pin=pin;this.apb1MHz=apb1MHz;this.apb2MHz=apb2MHz;}
        private readonly IMachine machine;
        private readonly int port,pin,apb1MHz,apb2MHz;
        private bool level,sawRise,hasFall;
        private double rise,highTime,period,completedHigh,edge;
        public void Reset(){level=sawRise=hasFall=false;rise=highTime=period=completedHigh=edge=0;}
        public void OnGPIO(int n,bool value){
            if(n!=0 || value==level)return;
            double now=LessonTime.Now(machine);level=value;edge=now;
            if(value){
                if(sawRise && hasFall && now>rise){period=now-rise;completedHigh=highTime;}
                rise=now;sawRise=true;hasFall=false;
            }else if(sawRise){highTime=now-rise;hasFall=true;}
        }
        private uint Read(uint address){return machine.SystemBus.ReadDoubleWord(address);}
        private static string Format(string mode,double duty,double pulse,double cycle){
            return String.Format(CultureInfo.InvariantCulture,"SIGNAL_{0},{1:F6},{2:F3},{3:F3}",mode,duty,pulse,cycle);
        }
        private int Channel(int af,out int tim){
            // Entries are keyed by port (A=0) and pin. Values are timer*10+channel.
            int key=port*16+pin,route=0;
            if(af==1){
                switch(key){case 0:case 5:case 15:route=21;break;case 1:case 19:route=22;break;case 2:case 26:route=23;break;case 3:case 27:route=24;break;
                case 8:case 73:route=11;break;case 9:case 75:route=12;break;case 10:case 77:route=13;break;case 11:case 78:route=14;break;}
            }else if(af==2){
                switch(key){case 0:case 1:case 2:case 3:route=51+key;break;
                case 6:case 20:case 38:route=31;break;case 7:case 21:case 39:route=32;break;
                case 16:case 40:route=33;break;case 17:case 41:route=34;break;
                case 22:case 23:case 24:case 25:route=41+key-22;break;
                case 60:case 61:case 62:case 63:route=41+key-60;break;}
            }else if(af==3 && key>=38 && key<=41)route=81+key-38;
            tim=route/10;return route%10;
        }
        private string Hardware(int tim,int ch) {
            bool advanced=tim==1||tim==8;
            uint baseAddr=tim==1?0x40010000u:tim==8?0x40010400u:0x40000000u+(uint)(tim-2)*0x400u;
            uint cr=Read(baseAddr),ccer=(Read(baseAddr+0x20)>>(4*(ch-1)))&15;
            uint ctrl=(Read(baseAddr+(ch<=2?0x18u:0x1cu))>>(8*((ch-1)%2)))&255;
            if((cr&1)==0 || (ccer&1)==0 || (ctrl&3)!=0 || (advanced && (Read(baseAddr+0x44)&0x8000)==0))return Format("OFF",0,0,0);
            uint mode=(ctrl>>4)&7;
            if(mode!=6 && mode!=7)return Format("OFF",0,0,0);
            double arr=Read(baseAddr+0x2c),compare=Read(baseAddr+0x34u+(uint)(ch-1)*4u);
            bool center=(cr&0x60)!=0,down=(cr&0x10)!=0;
            double counts=center?2*arr:arr+1,clock=(advanced?apb2MHz:apb1MHz)*1000000.0;
            if(arr==0 || clock<=0)return Format("OFF",0,0,0);
            double cycle=counts*(Read(baseAddr+0x28)+1.0)*1000000.0/clock;
            double duty=Math.Min(1,Math.Max(0,center?compare/arr:(compare+(down?1:0))/(arr+1)));
            if((mode==7)^((ccer&2)!=0))duty=1-duty;
            return Format("TIM",duty,cycle*duty,cycle);
        }
        public string Sample(){
            uint gpio=0x40020000u+(uint)port*0x400u;
            uint mode=(Read(gpio)>>(2*pin))&3;
            if(mode==2){
                int af=(int)(Read(gpio+(pin<8?32u:36u))>>(4*(pin%8)))&15;
                int ch=Channel(af,out int tim);
                return ch!=0?Hardware(tim,ch):Format("OFF",0,0,0);
            }
            if(mode!=1)return Format("OFF",0,0,0);
            double age=LessonTime.Now(machine)-edge;
            if(period>0 && age<Math.Max(3*period,1000))return Format("GPIO",completedHigh/period,completedHigh,period);
            return Format("DC",(Read(gpio+20)&(1u<<pin))!=0?1:0,0,0);
        }
    }
}

