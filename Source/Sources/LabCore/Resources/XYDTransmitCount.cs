using System.Globalization;
using System.Threading;
using Antmicro.Renode.Peripherals.UART;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Passive F401 lab observation only. Never store payloads or drive RX.
    public sealed class XYDTransmitCount : IPeripheral
    {
        public XYDTransmitCount(IUART uart)
        {
            uart.CharReceived += Record;
        }

        public void Reset()
        {
            Interlocked.Exchange(ref count, 0);
        }

        public string Snapshot()
        {
            return "TXCOUNT_" + Interlocked.Read(ref count).ToString(CultureInfo.InvariantCulture);
        }

        private void Record(byte value)
        {
            Interlocked.Increment(ref count);
        }

        private long count;
    }
}
