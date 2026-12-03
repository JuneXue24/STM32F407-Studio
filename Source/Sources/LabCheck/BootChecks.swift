import Foundation
import LabCore

func checkBootModes(install:RenodeInstallation,firmware:Firmware,folder:URL)throws {
    func storeWord(_ word:UInt32,at i:Int,in d:inout Data){
        for n in 0..<4 {d[i+n]=UInt8(truncatingIfNeeded:word>>(8*n))}
    }
    func code(at base:UInt32)->Data{
        var d=Data(repeating:0,count:24)
        storeWord(0x20020000,at:0,in:&d);storeWord(base+9,at:4,in:&d)
        // movs r0,#0x42; ldr r1,[pc,#4]; str r0,[r1]; b .; .word result
        d.replaceSubrange(8..<16,with:[0x42,0x20,0x01,0x49,0x08,0x60,0xfe,0xe7])
        storeWord(0x20001000,at:16,in:&d);return d
    }
    for boot in [BoardBoot.sram,.rom]{
        let base:UInt32=boot == .sram ? 0x20000000:0x1fff0000
        var options=BoardOptions();options.boot=boot;options.inserted=false;options.battery=false
        let input:Firmware
        if boot == .sram{
            var bytes=Data(try Data(contentsOf:firmware.url).prefix(256))
            storeWord(base+9,at:24,in:&bytes);storeWord(base,at:60,in:&bytes);storeWord(base,at:64,in:&bytes)
            storeWord(24,at:68,in:&bytes);storeWord(24,at:72,in:&bytes);bytes.append(code(at:base))
            let f=folder.appendingPathComponent("sram.elf");try bytes.write(to:f);input=try Firmware(url:f)
        }else{
            let f=folder.appendingPathComponent("test-rom.bin");try code(at:base).write(to:f);options.rom=f;input=firmware
        }
        let s=try LabSession(install:install,firmware:input,options:options)
        try s.advance(milliseconds:1)
        guard try s.readRAMWord(0x20001000)==0x42 else{throw LabFailure("FAIL \(boot.rawValue) 启动")}
        print("PASS \(boot.rawValue) 模式按对应向量启动并执行机器指令")
    }
}

