using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text;
using Antmicro.Renode.Core;
using Antmicro.Renode.Peripherals;

namespace Antmicro.Renode.Peripherals.Lab
{
    // Modbus TCP Server & Industrial Device Interop Lab for STM32F407 Studio (v0.18.2 Build 89).
    // Implements standard Modbus TCP MBAP (7-byte header: TID, PID=0x0000, Length, UnitID) + PDU
    // for function codes 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x0F, 0x10 with 32 coils,
    // 32 discrete inputs, 32 holding registers, 32 input registers, fault injection
    // (none / busy / drop / bad_protocol), and a 64-entry ring transaction log.
    public class XYDModbusTCPServer : IPeripheral
    {
        private readonly object sync = new object();
        private readonly bool[] coils = new bool[32];
        private readonly bool[] discreteInputs = new bool[32];
        private readonly ushort[] holdingRegisters = new ushort[32];
        private readonly ushort[] inputRegisters = new ushort[32];

        private readonly Dictionary<int, bool> initialCoils = new Dictionary<int, bool>();
        private readonly Dictionary<int, ushort> initialHolding = new Dictionary<int, ushort>();
        private readonly List<string> txLog = new List<string>();

        private string serverName = "PLC-ModbusTCP-0";
        private string listenIP = "192.168.1.60";
        private int listenPort = 502;
        private int unitId = 1;
        private bool autoStart = true;
        private bool running = true;
        private string faultMode = "none"; // none, busy, drop, bad_protocol

        private long logSeq = 0;
        private long requestCount = 0;
        private long successCount = 0;
        private long exceptionCount = 0;
        private long droppedCount = 0;

        public XYDModbusTCPServer()
        {
            Reset();
        }

        public void Reset()
        {
            lock(sync)
            {
                Array.Clear(coils, 0, coils.Length);
                Array.Clear(discreteInputs, 0, discreteInputs.Length);
                Array.Clear(holdingRegisters, 0, holdingRegisters.Length);
                Array.Clear(inputRegisters, 0, inputRegisters.Length);

                // Default industrial PLC process presets
                coils[0] = true;          // Run enable
                discreteInputs[0] = true; // Safety interlock closed
                discreteInputs[1] = true; // Power OK
                holdingRegisters[0] = 5000;  // Target frequency: 50.00 Hz
                holdingRegisters[1] = 250;   // Target temperature: 25.0 C
                holdingRegisters[2] = 1000;  // Max current limit: 1000 mA
                inputRegisters[0] = 4995;    // Actual frequency: 49.95 Hz
                inputRegisters[1] = 248;     // Actual temperature: 24.8 C
                inputRegisters[2] = 24000;   // DC bus voltage: 24.000 V
                inputRegisters[3] = 850;     // Motor current: 850 mA

                foreach(var kv in initialCoils)
                {
                    if(kv.Key >= 0 && kv.Key < coils.Length) coils[kv.Key] = kv.Value;
                }
                foreach(var kv in initialHolding)
                {
                    if(kv.Key >= 0 && kv.Key < holdingRegisters.Length) holdingRegisters[kv.Key] = kv.Value;
                }

                txLog.Clear();
                logSeq = 0;
                requestCount = 0;
                successCount = 0;
                exceptionCount = 0;
                droppedCount = 0;
                running = autoStart;
            }
        }

        public void ConfigureDefaults(string name, string ip, int port, int unit, bool autoRun, string fault)
        {
            lock(sync)
            {
                serverName = Sanitize(name, "PLC-ModbusTCP-0");
                listenIP = IsValidIPv4(ip) ? ip.Trim() : "192.168.1.60";
                listenPort = (port >= 1 && port <= 65535) ? port : 502;
                unitId = (unit >= 1 && unit <= 247) ? unit : 1;
                autoStart = autoRun;
                running = autoRun;
                faultMode = NormalizeFault(fault);
            }
        }

        public void ConfigureInitialCoil(int address, bool value)
        {
            if(address < 0 || address >= coils.Length) return;
            lock(sync)
            {
                initialCoils[address] = value;
                coils[address] = value;
            }
        }

        public void ConfigureInitialHoldingRegister(int address, int value)
        {
            if(address < 0 || address >= holdingRegisters.Length) return;
            lock(sync)
            {
                ushort v = (ushort)(value & 0xFFFF);
                initialHolding[address] = v;
                holdingRegisters[address] = v;
            }
        }

        public string StartServer()
        {
            lock(sync)
            {
                if(running) return "MBTCPACT_ALREADY_RUNNING";
                running = true;
                return "MBTCPACT_OK";
            }
        }

        public string StopServer()
        {
            lock(sync)
            {
                if(!running) return "MBTCPACT_ALREADY_STOPPED";
                running = false;
                return "MBTCPACT_OK";
            }
        }

        public string SetCoil(int address, bool value)
        {
            if(address < 0 || address >= coils.Length) return "MBTCPACT_INVALID_ADDR";
            lock(sync)
            {
                coils[address] = value;
                return "MBTCPACT_OK";
            }
        }

        public string SetDiscreteInput(int address, bool value)
        {
            if(address < 0 || address >= discreteInputs.Length) return "MBTCPACT_INVALID_ADDR";
            lock(sync)
            {
                discreteInputs[address] = value;
                return "MBTCPACT_OK";
            }
        }

        public string SetHoldingRegister(int address, int value)
        {
            if(address < 0 || address >= holdingRegisters.Length) return "MBTCPACT_INVALID_ADDR";
            lock(sync)
            {
                holdingRegisters[address] = (ushort)(value & 0xFFFF);
                return "MBTCPACT_OK";
            }
        }

        public string SetInputRegister(int address, int value)
        {
            if(address < 0 || address >= inputRegisters.Length) return "MBTCPACT_INVALID_ADDR";
            lock(sync)
            {
                inputRegisters[address] = (ushort)(value & 0xFFFF);
                return "MBTCPACT_OK";
            }
        }

        public string SetFaultMode(string mode)
        {
            lock(sync)
            {
                faultMode = NormalizeFault(mode);
                return "MBTCPACT_OK";
            }
        }

        public void ClearLog()
        {
            lock(sync)
            {
                txLog.Clear();
            }
        }

        public string ExecuteMBAPHex(string requestHex, string clientEndpoint)
        {
            var req = ParseHex(requestHex);
            if(req == null || req.Length < 8 || req.Length > 260)
            {
                return "MBTCP_RES_ERR_FRAME";
            }
            string client = Sanitize(clientEndpoint, "192.168.1.100:50200");

            lock(sync)
            {
                requestCount++;
                ushort tid = (ushort)((req[0] << 8) | req[1]);
                ushort pid = (ushort)((req[2] << 8) | req[3]);
                ushort len = (ushort)((req[4] << 8) | req[5]);
                byte uid = req[6];
                byte fc = req[7];

                if(!running)
                {
                    droppedCount++;
                    RecordLog(tid, client, uid, fc, true, 0xFF, req, Array.Empty<byte>());
                    return "MBTCP_RES_STOPPED";
                }

                if(faultMode == "drop")
                {
                    droppedCount++;
                    RecordLog(tid, client, uid, fc, true, 0xFE, req, Array.Empty<byte>());
                    return "MBTCP_RES_DROPPED";
                }

                if(pid != 0x0000 || len != req.Length - 6)
                {
                    droppedCount++;
                    RecordLog(tid, client, uid, fc, true, 0xFD, req, Array.Empty<byte>());
                    return "MBTCP_RES_BAD_MBAP";
                }

                // Unit ID 0 (broadcast/gateway) or matching configured unitId
                if(uid != 0 && uid != (byte)unitId)
                {
                    droppedCount++;
                    RecordLog(tid, client, uid, fc, true, 0xFC, req, Array.Empty<byte>());
                    return "MBTCP_RES_UNIT_MISMATCH";
                }

                byte[] pduResp;
                bool isExc = false;
                byte excCode = 0;

                if(faultMode == "busy")
                {
                    isExc = true;
                    excCode = 0x06; // Server Device Busy
                    pduResp = new byte[] { (byte)(fc | 0x80), excCode };
                }
                else
                {
                    pduResp = HandlePduLocked(req, out isExc, out excCode);
                }

                ushort respPid = (faultMode == "bad_protocol") ? (ushort)0x0001 : (ushort)0x0000;
                int mbapLen = 1 + pduResp.Length;
                var resp = new byte[7 + pduResp.Length];
                resp[0] = (byte)(tid >> 8);
                resp[1] = (byte)(tid & 0xFF);
                resp[2] = (byte)(respPid >> 8);
                resp[3] = (byte)(respPid & 0xFF);
                resp[4] = (byte)(mbapLen >> 8);
                resp[5] = (byte)(mbapLen & 0xFF);
                resp[6] = uid;
                Buffer.BlockCopy(pduResp, 0, resp, 7, pduResp.Length);

                if(isExc) exceptionCount++;
                else successCount++;

                RecordLog(tid, client, uid, fc, isExc, excCode, req, resp);
                return "MBTCP_RES_" + BytesToHex(resp);
            }
        }

        private byte[] HandlePduLocked(byte[] req, out bool isException, out byte excCode)
        {
            isException = false;
            excCode = 0;
            byte fc = req[7];

            switch(fc)
            {
                case 0x01: // Read Coils
                case 0x02: // Read Discrete Inputs
                {
                    if(req.Length < 12) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    int start = (req[8] << 8) | req[9];
                    int count = (req[10] << 8) | req[11];
                    if(count < 1 || count > 32) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    var src = (fc == 0x01) ? coils : discreteInputs;
                    if(start + count > src.Length) return ExceptionPdu(fc, 0x02, out isException, out excCode);
                    int byteCount = (count + 7) / 8;
                    var pdu = new byte[2 + byteCount];
                    pdu[0] = fc;
                    pdu[1] = (byte)byteCount;
                    for(int i = 0; i < count; i++)
                    {
                        if(src[start + i]) pdu[2 + (i / 8)] |= (byte)(1 << (i % 8));
                    }
                    return pdu;
                }
                case 0x03: // Read Holding Registers
                case 0x04: // Read Input Registers
                {
                    if(req.Length < 12) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    int start = (req[8] << 8) | req[9];
                    int count = (req[10] << 8) | req[11];
                    if(count < 1 || count > 32) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    var src = (fc == 0x03) ? holdingRegisters : inputRegisters;
                    if(start + count > src.Length) return ExceptionPdu(fc, 0x02, out isException, out excCode);
                    var pdu = new byte[2 + count * 2];
                    pdu[0] = fc;
                    pdu[1] = (byte)(count * 2);
                    for(int i = 0; i < count; i++)
                    {
                        ushort v = src[start + i];
                        pdu[2 + i * 2] = (byte)(v >> 8);
                        pdu[3 + i * 2] = (byte)(v & 0xFF);
                    }
                    return pdu;
                }
                case 0x05: // Write Single Coil
                {
                    if(req.Length < 12) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    int addr = (req[8] << 8) | req[9];
                    int val = (req[10] << 8) | req[11];
                    if(val != 0x0000 && val != 0xFF00) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    if(addr >= coils.Length) return ExceptionPdu(fc, 0x02, out isException, out excCode);
                    coils[addr] = (val == 0xFF00);
                    return new byte[] { fc, req[8], req[9], req[10], req[11] };
                }
                case 0x06: // Write Single Holding Register
                {
                    if(req.Length < 12) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    int addr = (req[8] << 8) | req[9];
                    ushort val = (ushort)((req[10] << 8) | req[11]);
                    if(addr >= holdingRegisters.Length) return ExceptionPdu(fc, 0x02, out isException, out excCode);
                    holdingRegisters[addr] = val;
                    return new byte[] { fc, req[8], req[9], req[10], req[11] };
                }
                case 0x0F: // Write Multiple Coils
                {
                    if(req.Length < 14) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    int start = (req[8] << 8) | req[9];
                    int count = (req[10] << 8) | req[11];
                    int byteCount = req[12];
                    if(count < 1 || count > 32 || byteCount != (count + 7) / 8 || req.Length < 13 + byteCount)
                    {
                        return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    }
                    if(start + count > coils.Length) return ExceptionPdu(fc, 0x02, out isException, out excCode);
                    for(int i = 0; i < count; i++)
                    {
                        coils[start + i] = ((req[13 + (i / 8)] >> (i % 8)) & 1) != 0;
                    }
                    return new byte[] { fc, req[8], req[9], req[10], req[11] };
                }
                case 0x10: // Write Multiple Registers
                {
                    if(req.Length < 15) return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    int start = (req[8] << 8) | req[9];
                    int count = (req[10] << 8) | req[11];
                    int byteCount = req[12];
                    if(count < 1 || count > 32 || byteCount != count * 2 || req.Length < 13 + byteCount)
                    {
                        return ExceptionPdu(fc, 0x03, out isException, out excCode);
                    }
                    if(start + count > holdingRegisters.Length) return ExceptionPdu(fc, 0x02, out isException, out excCode);
                    for(int i = 0; i < count; i++)
                    {
                        holdingRegisters[start + i] = (ushort)((req[13 + i * 2] << 8) | req[14 + i * 2]);
                    }
                    return new byte[] { fc, req[8], req[9], req[10], req[11] };
                }
                default:
                    return ExceptionPdu(fc, 0x01, out isException, out excCode); // Illegal Function
            }
        }

        private static byte[] ExceptionPdu(byte fc, byte code, out bool isException, out byte excCode)
        {
            isException = true;
            excCode = code;
            return new byte[] { (byte)(fc | 0x80), code };
        }

        private void RecordLog(ushort tid, string client, byte uid, byte fc, bool isExc, byte excCode, byte[] req, byte[] resp)
        {
            logSeq++;
            txLog.Add(string.Format("{0},{1},{2},{3},{4},{5},{6},{7},{8}",
                logSeq, tid, client, uid, fc, isExc ? 1 : 0, excCode,
                BytesToHex(req), BytesToHex(resp)));
            if(txLog.Count > 64) txLog.RemoveAt(0);
        }

        public string Snapshot()
        {
            lock(sync)
            {
                string header = string.Join(",",
                    serverName,
                    listenIP,
                    listenPort,
                    unitId,
                    running ? 1 : 0,
                    faultMode,
                    requestCount,
                    successCount,
                    exceptionCount,
                    droppedCount
                );

                var coilBits = new char[coils.Length];
                for(int i = 0; i < coils.Length; i++) coilBits[i] = coils[i] ? '1' : '0';

                var diBits = new char[discreteInputs.Length];
                for(int i = 0; i < discreteInputs.Length; i++) diBits[i] = discreteInputs[i] ? '1' : '0';

                var hrHex = new string[holdingRegisters.Length];
                for(int i = 0; i < holdingRegisters.Length; i++) hrHex[i] = holdingRegisters[i].ToString("X4");

                var irHex = new string[inputRegisters.Length];
                for(int i = 0; i < inputRegisters.Length; i++) irHex[i] = inputRegisters[i].ToString("X4");

                string logStr = txLog.Count == 0 ? "-" : string.Join(";", txLog);

                return "MBTCP_" + header + "|" + new string(coilBits) + "|" + new string(diBits) + "|"
                    + string.Join(",", hrHex) + "|" + string.Join(",", irHex) + "|" + logStr;
            }
        }

        private static string NormalizeFault(string mode)
        {
            if(string.IsNullOrWhiteSpace(mode)) return "none";
            var m = mode.Trim().ToLowerInvariant();
            if(m == "busy" || m == "drop" || m == "bad_protocol") return m;
            return "none";
        }

        private static string Sanitize(string input, string fallback)
        {
            if(string.IsNullOrWhiteSpace(input)) return fallback;
            return input.Trim().Replace(",", "_").Replace(";", "_").Replace("|", "_");
        }

        private static bool IsValidIPv4(string text)
        {
            if(string.IsNullOrWhiteSpace(text)) return false;
            var parts = text.Trim().Split('.');
            if(parts.Length != 4) return false;
            for(int i = 0; i < 4; i++)
            {
                if(!byte.TryParse(parts[i], out _)) return false;
            }
            return true;
        }

        private static byte[] ParseHex(string hex)
        {
            if(string.IsNullOrWhiteSpace(hex)) return null;
            var clean = hex.Replace(" ", "").Replace("-", "").Trim();
            if(clean.Length == 0 || (clean.Length % 2) != 0) return null;
            var bytes = new byte[clean.Length / 2];
            for(int i = 0; i < bytes.Length; i++)
            {
                if(!byte.TryParse(clean.Substring(i * 2, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out bytes[i])) return null;
            }
            return bytes;
        }

        private static string BytesToHex(byte[] data)
        {
            if(data == null || data.Length == 0) return "-";
            var sb = new StringBuilder(data.Length * 2);
            for(int i = 0; i < data.Length; i++) sb.Append(data[i].ToString("X2"));
            return sb.ToString();
        }
    }
}
