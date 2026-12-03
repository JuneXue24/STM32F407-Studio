using System;
using Antmicro.Renode.Core.USB;
namespace Antmicro.Renode.Peripherals.Lab
{
    // Application-local USB host. No TCP server, macOS driver or USB/IP setup is required.
    public sealed class XYDUSBHost : IPeripheral
    {
        public XYDUSBHost(IUSBDevice device){ this.device=device; }
        private readonly IUSBDevice device;
        private IUSBConnection link;
        private IUSBPipeSetup control;
        private int gen;
        private volatile int remainingConfig;
        private volatile string status="未连接";
        public void Reset(){remainingConfig=0;gen++;link=null;control=null;status="未连接";}
        public void Attach(){remainingConfig=0;gen++;link=device.ConnectUSB();control=link.ConnectEndpointSetup(0);status="已连接设备端点 0";}
        private void Reply(int id,string value){if(id==gen)status=value;}
        public void Descriptor(byte type,byte index,ushort count)
        {
            if(control==null)return;
            int id=++gen;status="等待固件返回描述符";
            var pkt=new SetupPacket{Recipient=(PacketRecipient)0,Type=(PacketType)0,Direction=Direction.DeviceToHost,Request=6,Value=(ushort)((type<<8)|index),Index=0,Count=count};
            control.SetupRead(pkt,b=>{
                if(type==2 && count==9 && b.Length>=4 && id==gen){
                    int total=b[2]|(b[3]<<8);
                    if(total>9 && total<=16384){remainingConfig=total;Reply(id,"已读取配置长度 "+total+" B");return;}
                }
                Reply(id,"HEX_"+Convert.ToHexString(b));
            });
        }
        public void Address(byte address){if(control!=null){int id=++gen;status="等待 SET_ADDRESS";control.SetAddress(address,()=>Reply(id,"设备地址 "+address));}}
        public void Configuration(byte number){if(control!=null){int id=++gen;status="等待 SET_CONFIGURATION";control.SetConfiguration(number,()=>Reply(id,"已设置配置 "+number));}}
        public void ReadEndpoint(byte endpoint){
            if(link==null)return;int id=++gen;status="等待 IN 端点";link.ConnectEndpointRead(endpoint).ReadPacket(b=>Reply(id,"HEX_"+Convert.ToHexString(b)));
        }
        public void WriteEndpoint(byte endpoint,string hex){
            if(link==null)return;link.ConnectEndpointWrite(endpoint).Write(Convert.FromHexString(hex));status="已发送 OUT 数据包";
        }
        public string Status(){
            int count=System.Threading.Interlocked.Exchange(ref remainingConfig,0);
            if(count>0)Descriptor(2,0,(ushort)count);
            return "USB_"+status;
        }
    }
}
