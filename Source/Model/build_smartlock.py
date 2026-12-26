"""Build the XYD inspection board. Coordinates are estimates from DSC04421.
Run from Source with Python 3.10+, Pillow, NumPy and macOS fonts.
"""
import base64
import csv
import json
import math
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageFilter
from mesh import Model, rounded, circular

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT.parent / 'docs/smartlock'
OUT.mkdir(parents=True, exist_ok=True)
W,H,T,S = 145,95,1.6,20
ID = 'xyd-smartlock-v2.3'
holes = [(3.6,43.4,1.52),(4.6,90.6,1.52),(140.6,4.5,1.52),(140.6,90.6,1.52)]
m = Model(W,H,T,holes,'Estimated 145 × 95 × 1.6 mm / photograph V2.51, schematic V2.3')
for name,color,metal,rough in [
    ('Laminate','284d68',.1,.5),('Bore','725948',.6,.45),('Tin','c9c9bb',.77,.25),
    ('Gold','deaa51',.8,.24),('IC','292a2d',.06,.63),('Black','101216',.1,.5),
    ('White','e7e6dd',0,.37),('Glass','17191d',.33,.13),('Shell','aaa38f',.8,.32),
    ('Flex','b96119',.38,.41),('Yellow','ffd433',0,.42),('Holder','853944',0,.5),
    ('Blue','147cad',.17,.46),('Coil','103e74',.36,.51),('Ceramic','ad8962',0,.6),
    ('Lens','c5d9c8',0,.2),('Pad','194f88',.1,.53),('Red','ec3864',0,.5),
    ('Green','229c76',0,.5),('WireBlue','294388',0,.5)]:
    m.material(name,color,metal,rough)
m.materials[m.material_ids['Lens']]['emissiveFactor']=[0,0,0]
front=Image.new('RGB',(W*S,H*S),'#104782')
rear=Image.new('RGB',front.size,'#124881')
f,b=ImageDraw.Draw(front),ImageDraw.Draw(rear)
shadow=Image.new('L',front.size)
sh=ImageDraw.Draw(shadow)
white='#dfebed'


def label(draw,x,y,value,size=1.15,color=white,bold=False):
    family='STHeiti Medium.ttc' if not value.isascii() else 'Supplemental/Arial '+('Bold' if bold else 'Narrow')+'.ttf'
    font=ImageFont.truetype('/System/Library/Fonts/'+family,round(size*S))
    draw.text((round(x*S),round(y*S)),value,font=font,fill=color,anchor='mm')


def rect(x,y,w,h):
    return tuple(round(a*S) for a in (x-w/2,y-h/2,x+w/2,y+h/2))


def part(ref,title,pn,x,y,w,h,z,pins='',interaction='inspect',package='unknown',page=4,back=False):
    assert ref not in m.extra,ref
    m.group=ref
    m.extra[ref]=dict(componentID=ID+'/'+ref,referenceDesignator=ref,title=title,
        partNumber=pn,package=package,positionMM=[x,y,-T if back else 0],rotation=[0,0,0],
        dimensionsMM=[w,h,z],modelAsset='SmartLock.glb#'+ref,
        pinMapping=dict(t.split('=',1) for t in pins.split()),interactionType=interaction,
        simulationBinding={'endpoint':ID+'/'+ref,'connected':False},
        evidenceSource=['DSC04424' if back else 'DSC04420/21/22/23']+([f'V2.3 p{page}'] if page else []),
        verificationStatus='estimated')
    if not back and z>.25:
        sh.rounded_rectangle(rect(x+.18,y+.36,w+.32,h+.38),radius=round(min(w,h)*S*.12),fill=105)


def print_top(ref,x,y,w,h,z,lines,color='252629',ink='#aaaaa0',size=1.1):
    img=Image.new('RGB',(round(w*S),round(h*S)),'#'+color)
    for i,line in enumerate(lines):
        label(ImageDraw.Draw(img),w/2,h/2+(i-(len(lines)-1)/2)*size*1.24,line,size,ink,True)
    mark(ref,x,y,w,h,z,img)


def mark(ref,x,y,w,h,z,img):
    mat='Mark '+ref
    m.material(mat,'ffffff',.22,.45,img)
    m.face(mat,[(x+dx*w/2,y+dy*h/2,z+.006) for dx,dy in [(-1,-1),(1,-1),(1,1),(-1,1)]],
           (0,0,1),[(0,0),(1,0),(1,1),(0,1)])


part('PCB','信盈达智能锁开发平台','V2.51',W/2,H/2,W,H,T,page=0)
m.extra['PCB']['positionMM'][2]=-T
m.board(2.9,slots=[rounded(70.9,31.9,20,2.05,1,8),rounded(87,81.5,11,4,1.8,8)])
label(b,75.8,46.4,'信盈达智能锁开发平台V2.51',4.25)
label(b,90,20.4,'P1')
label(f,65.8,37.6,'信盈达®',2.9,'#b4ac94')
label(f,65.8,42.4,'www.edu118.com',2,'#99afa9')
label(f,65.8,44.7,'www.xinyingda.cn',1.6,'#99afa9')
# Visible cross-hatching only; no inferred signal routing.
for draw,left in [(f,101),(b,0)]:
    for direction in [-1,1]:
        for a in range(-70,112,3):
            lo=max(0,a-65); hi=min(43,a)
            if hi>lo:
                draw.line([((left+(v if direction==1 else 43-v))*S,(29+a-v)*S) for v in (lo,hi)],'#305788',2)

part('RFID','板载感应线圈','MFRC522 · U11',21,20,40,39,.05,'RF=U11','card',page=6)
for i in range(4):
    loop=rounded(21,20,39-i*2.15,38-i*2.15,2.3)
    m.walls('Coil',loop,loop,0,.04)
    f.rounded_rectangle(rect(21,20,39-i*2.15,38-i*2.15),radius=46,outline='#0c386d',width=11)
for r in range(2,15,2):
    for angle in (-45,135):
        f.arc(rect(21,20,2*r,2*r),angle,angle+90,fill=white,width=5)
label(f,21,31.6,'RFID识别',3.1)
# A thin, pickable plane underneath the antenna graphics.
m.face('Front print',[(x,y,.004) for x,y in [(1.5,1),(40.5,1),(40.5,39),(1.5,39)]],(0,0,1),[(x/W,y/H) for x,y in [(1.5,1),(40.5,1),(40.5,39),(1.5,39)]])
for i,(key,legend,tk) in enumerate(zip('123456789*0#',
        ['符号','ABC','DEF','GHI','JKL','MNO','PQRS','TUV','WXYZ','<--','└──┘',''],
        [3,4,8,2,5,9,12,7,11,1,6,10])):
    x,y=108.1+i%3*14.7,34.4+i//3*14.85
    ref=f'TK{tk}'
    part(ref,'触摸键 '+key,'CY8CMBR3116 · U13',x,y,11.6,12,.04,'SCL=PB6 SDA=PB7 XRES=PA1','touch')
    m.box(x,y,11.6,12,0,.035,'Pad',.35)
    img=Image.new('RGB',(226,234),'#164782')
    draw=ImageDraw.Draw(img)
    draw.rounded_rectangle(rect(5.65,5.3,9.7,9.1),radius=7,fill='#1a5189')
    label(draw,5.65,3.25,key,4.7,bold=True)
    label(draw,5.65,7.1,legend,3.05,bold=True)
    label(draw,5.65,10.65,ref,1.48)
    mark(ref,x,y,11.3,11.7,.035,img)
    m.disk(x-3.9,y+3.9,.25,.04,.055,'Gold',12)

# Schematic page 1, in package order. Pin 1 orientation is estimated.
pin_names = """
VBAT PC13 PC14 PC15 PH0 PH1 NRST PC0 PC1 PC2 PC3 VSSA VDDA PA0 PA1 PA2
PA3 VSS VDD PA4 PA5 PA6 PA7 PC4 PC5 PB0 PB1 PB2 PB10 VCAP1 VSS VDD
PB12 PB13 PB14 PB15 PC6 PC7 PC8 PC9 PA8 PA9 PA10 PA11 PA12 PA13 VSS VDD
PA14 PA15 PC10 PC11 PC12 PD2 PB3 PB4 PB5 PB6 PB7 BOOT0 PB8 PB9 VSS VDD
""".split()
pin_nets = """
VBAT BACKUP LSE_IN LSE_OUT OSC_IN OSC_OUT RESET ZY002_DETECT ZY002_PWR - - VSSA VDDA MCU-WKUP CapSense_RESET USART2_TXD
USART2_RXD GND 3V3 FLASH_CS FLASH_SCK FLASH_MISO FLASH_MOSI VOICE_BUSY VOICE_DATA - LCD_LEDK BOOT1 LCD_RESET VCAP1 GND 3V3
LCD_CS LCD_SCK LCD_DC LCD_MOSI USART6_TXD USART6_RXD - EEPROM_SDA EEPROM_SCL USART1_TXD USART1_RXD USB_DM USB_DP SWDIO GND 3V3
SWCLK RFID_CS RFID_SCK RFID_MISO RFID_MOSI RFID_RST MOTOR_IB MOTOR_IA - CapSense_SCL CapSense_SDA BOOT0 LED_R LED_G GND 3V3
""".split()
assert len(pin_names)==len(pin_nets)==64
with (OUT/'MCU-pins.csv').open('w',encoding='utf-8-sig',newline='') as out:
    writer=csv.writer(out,lineterminator='\n')
    writer.writerow(['U1','pin','net (V2.3 p1)','physical orientation'])
    for num,(name,net) in enumerate(zip(pin_names,pin_nets),1):
        writer.writerow([num,name,net,'estimated'])

def chip(ref,title,pn,x,y,w,h,leads,pins='',page=4,mode='inspect'):
    sides=4 if leads>8 else 2
    n=leads//sides
    pitch=.5 if leads==64 else (1.25 if sides==2 else .48)
    pkg='LQFP64' if leads==64 else ('SOP8' if sides==2 else f'QFN{leads}')
    part(ref,title,pn,x,y,w,h,1.45,pins,mode,pkg,page)
    m.box(x,y,w,h,.12,1.44,'IC',.32,.12)
    m.disk(x-w/2+.58,y+h/2-.58,.24,1.44,1.46,'Black')
    for i in range(n):
        v=(i-(n-1)/2)*pitch
        for d in (-1,1):
            length=1.35 if sides==2 else (1.24 if leads==64 else .42)
            t=pitch*.47
            for turn in range(sides//2):
                if leads==64:
                    # Counterclockwise on the front, starting at the left end of the bottom edge.
                    num=(1+i if d>0 else 48-i) if turn else (32-i if d>0 else 49+i)
                    refpin=f'U1.{num:02d}'
                    lead=d*(w/2+length*.48)
                    px,py=(x+v,y+lead) if turn else (x+lead,y+v)
                    name,net=pin_names[num-1],pin_nets[num-1]
                    part(refpin,f'引脚 {num} · {name}','STM32F401RET6',round(px,3),round(py,3),
                         t if turn else 1.42,1.42 if turn else t,.57,
                         f'{name}={net}' if net!='-' else '', 'pin','LQFP64',1)
                def foot(offset,length,z0,z1,mat):
                    a=d*(w/2+offset)
                    if turn:m.box(x+v,y+a,t,length,z0,z1,mat)
                    else:m.box(x+a,y+v,length,t,z0,z1,mat)
                foot(length*.48,length+.18,0,.14,'Tin')
                foot(length*.24,length*.52,.14,.57,'Tin')
    m.group=ref
    label(f,x,y-h/2-.92,ref)
    if leads==64:
        print_top(ref,x,y,8,7,1.44,['ARM   Cortex-M4','STM32F401','RET6','ST'],size=1)
    elif pn!='unknown':
        print_top(ref,x,y,w-.6,h-1.4,1.44,[pn.split('-')[0][:9]],size=min(.78,w/6))

chip('U1','主控 · 84 MHz · 512 KB Flash / 96 KB SRAM','STM32F401RET6',65.2,58.7,10,10,64,
     'TX1=PA9 RX1=PA10 TX2=PA2 RX2=PA3 TX6=PC6 RX6=PC7 SWDIO=PA13 SWCLK=PA14',1,'mcu')
chip('U3','USB 转串口','CP2102',21.6,81.1,5,5,28,'UART=S2/J2待核',2)
chip('U4','EEPROM','AT24C04A',36.5,50.6,3.7,4.9,8,'SCL=PA8 SDA=PC9')
chip('U5','语音播放','NV400F',141,22.7,3.8,4.9,8,'BUSY=PC4 DATA=PC5')
chip('U6','锁电机驱动','L9110S',45.7,8.4,3.9,4.9,8,'IA=PB4/TIM3_CH1 IB=PB3/TIM2_CH2',4,'motor')
chip('U10','SPI Flash','unknown',93.6,53,4.9,5.1,8,'CS=PA4 SCK=PA5 MISO=PA6 MOSI=PA7')
chip('U11','射频读卡','MFRC522',20.5,51.3,5,5,32,'CS=PA15 SCK=PC10 MISO=PC11 MOSI=PC12 RST=PD2',6)
chip('U13','电容触摸控制器','CY8CMBR3116-LQXIT',123.4,90.3,4,4,24,'SCL=PB6 SDA=PB7 XRES=PA1')

part('LCD','1.3 英寸 TFT · 240 × 240','ST7789VW（规格指定）',66.8,15.25,26.4,29.9,3.1,
     'CS=PB12 SCK=PB13 DC=PB14 MOSI=PB15 RST=PB10 LEDK=PB1','framebuffer','FPC24',3)
m.box(66.8,15.25,26.4,29.9,0,2.4,'Black',.42,.2)
m.box(66.8,13.8,26,26.4,2.4,3.1,'Glass',.38,.16)
m.box(66.8,28.6,25.5,1.6,2.4,2.87,'IC',.32,.14)
m.box(71,30.9,12,1.5,0,1,'Black')
m.box(71,31.7,12,.38,-2.1,.8,'Flex')
part('P1','屏幕排线','FPC24',71,21,19,4,2,'LCD=SPI2',page=3,back=True)
m.box(71,21,19,4,-3.6,-T,'White',.25)
m.box(71,27.25,12,8.5,-2.1,-1.81,'Flex')
for i in range(24):
    m.box(65.25+i*.5,27,.13,8,-2.13,-2.1,'Gold')
    m.box(65.25+i*.5,18.55,.22,.9,-2.3,-T,'Tin')

part('U9','Wi-Fi / BLE','Ai-WB2-13',99.3,9.5,18,19,3.4,'TX=BT/WIFI-TXD RX=BT/WIFI-RXD 路由=待核','uart',page=5)
m.box(99.3,9.5,18,19,0,1,'Blue',.2)
m.box(99.3,12.5,15.9,12.3,1,3.4,'Shell',.4,.24)
print_top('U9',99.3,12.5,15,11.6,3.4,['Ai-WB2-13','Ai-Thinker','CE   FCC'],'aca491','#e4dece',1.55)
for i in range(9):
    for x in (90.4,108.2):m.box(x,6.7+1.42*i,1.17,.87,0,1.05,'Tin')
for i in range(7):
    m.box(92.4+2.2*i,3,.42,3.8,1,1.06,'Coil')
    if i<6:m.box(93.5+2.2*i,1.3+(i%2)*3.4,2.2,.4,1,1.06,'Coil')

def rim(x,y,r1,r2,z0,z1,mat):
    for r,inner in [(r1,True),(r2,False)]:
        path=circular(x,y,r,64)
        m.walls(mat,path,path,z0,z1,inner)
    m.ring(x,y,r1,r2,z1,mat,64)
    m.ring(x,y,r1,r2,z0,mat,64,True)

part('BZ1','语音扬声器','unknown',127.4,11.9,22.8,22.8,9,'输出=NV400F','audio')
m.disk(127.4,11.9,11.4,0,8.3,'Black',64)
m.disk(127.4,11.9,11.1,8.3,9,'IC',64)
for count,r in [(12,5.7),(6,2.8),(1,0)]:
    for x,y in circular(127.4,11.9,r,count):
        m.disk(x,y,.89,9,9.02,'Black',16)
        rim(x,y,.88,.98,9,9.06,'Black')

part('MG200','指纹感应区','MG200（图纸网络 ZY002）',88.5,84.6,21.2,21.2,6.3,
     'TX6=PC6 RX6=PC7 DETECT=PC0 PWR=PC1 路由=S2待核','finger')
rim(88.5,84.6,9.2,10.6,0,6.3,'White')
m.disk(88.5,84.6,9.2,0,6.18,'Black',64)
m.disk(88.5,84.6,6.5,6.18,6.2,'Glass',64)
part('BAT1','RTC 备用电池座','unknown',37.6,69.9,15.4,15.4,4,'VBAT=RTC',page=1)
m.disk(37.6,69.9,7.7,0,.9,'Holder',48)
rim(37.6,69.9,6.8,7.7,.9,3.8,'Holder')
m.disk(37.6,69.9,6.72,.9,.94,'Black',48)
m.box(37.6,69.9,3.4,11,.94,1.5,'Gold',.4)
m.box(37.6,69.9,1.85,7,1.5,1.54,'Holder',.4)
m.box(37.6,69.9,.66,6,1.54,1.92,'Gold',.2)
m.box(37.6,62.5,1.8,4,0,4.2,'Gold',.3,.1)
m.box(37.6,64.4,10.3,.73,3.8,4.13,'Gold')
for i,(ref,y,pins) in enumerate([('USB1',81.6,'DP=CP2102-DP DM=CP2102-DM'),('USB2',61.6,'DM=PA11 DP=PA12')]):
    part(ref,'USB Type-C','Type-C',3.5,y,8.8,9,3.4,pins,'plug',page=2)
    for z in [0,3.1]:m.box(3.5,y,8.8,9,z,z+.3,'Tin',.3)
    for d in [-1,1]:m.box(3.5,y+d*4.32,8.8,.36,.3,3.1,'Tin')
    m.box(6.6,y,2.6,8.25,.3,3.1,'Black')
    m.box(3.2,y,4.2,6.7,1.48,1.95,'IC')
    for k in range(12):m.box(7.9,y-3.3+.6*k,1.4,.31,0,.4,'Tin')
    for dy in (-2.45,2.45):m.box(1.5,y+dy,2,.74,3.4,3.43,'IC',.18)
    label(f,6.6,y-5.6,ref)
for ref,x,y,n,pins in [('J1',43.2,37.4,4,'VCC=3V3 SWDIO=PA13 SWCLK=PA14 GND=GND'),('J5',69.9,92,6,'接口=MG200')]:
    w,h=(6.4,13.2) if n==4 else (9,5.5)
    part(ref,'SWD 下载口' if n==4 else '指纹连接器','unknown',x,y,w,h,5,pins,'plug',page=1 if n==4 else 4)
    m.box(x,y,w,h,0,1,'White')
    for d in (-1,1):
        m.box(x+d*(w/2-.3),y,.6,h,1,5,'White')
        m.box(x,y+d*(h/2-.3),w,.6,1,5,'White')
    for k in range(n):
        m.box(x+(k-2.5 if n==6 else 0),y+((k-1.5)*2.54 if n==4 else 0),.44,.44,1,4.4,'Tin')
        if n==4: label(f,x-5.8,y+(k-1.5)*2.54,['VCC','SWD','SWC','GND'][k],1.5)
for idx,mat in enumerate(['Black','WireBlue','Green','Yellow','Red','White']):
    m.group='J5'
    def path(t):
        return (67.4+idx+18*t+3*math.sin(math.pi*t),95.7-14*t+(4+idx)*math.sin(math.pi*t),-2.5-idx*.54-4*math.sin(math.pi*t))
    for k in range(32):
        x,y,z=path(k/32);u,v,q=path((k+1)/32)
        m.rotated_box((x+u)/2,(y+v)/2,math.hypot(u-x,v-y)+.18,.47,min(z,q)-.22,max(z,q)+.22,mat,math.degrees(math.atan2(v-y,u-x)))
    m.box(67.4+idx,95.7,.47,.47,-2.5-idx*.54,2,mat)
    m.box(67.4+idx,94.9,.47,1.6,1.6,2,mat)
    m.box(85.4+idx,81.5,.47,.47,-2.5-idx*.54,.2,mat)

for ref,x,y,title,pin in [
    ('KEY0',54.8,91.4,'复位','RESET=NRST'),('KEY1',47.2,28.4,'门铃','WKUP=PA0'),
    ('KEY2',44,91.4,'备用按键','BACKUP=PC13'),('KEY4',86.5,41.8,'无线模块按键',''),
    ('KEY5',97.1,41.8,'无线模块按键',''),('KEY6',48.5,68.8,'启动','BOOT=BOOT0'),
    ('SW1',47.2,21.4,'模拟防撬','WKUP=PA0')]:
    w,h=(6,6) if ref=='SW1' else ((3.7,6) if ref[-1] in '456' else (6,3.7))
    part(ref,title,'unknown',x,y,w,h,3.2,pin,'press',page=1 if ref in ['KEY0','KEY6'] else 5 if ref in ['KEY4','KEY5'] else 4)
    m.box(x,y,w+.8,h+.5,0,.6,'Tin',.2)
    m.box(x,y,w,h,.6,2.2,'Shell',.3,.14)
    m.box(x,y,w*.55,h*.53,2.2,3.2,'White',.26,.14)
    label(f,x,y-h/2-1,'模拟防撬' if ref=='SW1' else ref)
for ref,x,y,title in [('S1',4.4,69.9,'电源'),('S2',53.8,79.9,'指纹串口切换'),('S3',95,68,'通信切换 · 待核'),('S4',84.2,68,'通信切换 · 待核')]:
    w,h=(9,4) if ref in ['S1','S2'] else (3.8,9)
    part(ref,title,'unknown',x,y,w,h,4,'端点=CP2102/USART6/ZY002' if ref=='S2' else '','switch',page=2 if ref=='S1' else 5 if ref=='S2' else 0)
    m.box(x,y,w,h,0,2.5,'Tin',.3,.18)
    m.box(x,y,w*.52,h*.52,2.5,2.61,'Black')
    m.box(x,y,1.7,1.7,2.61,4,'IC',.15)
    for k in [-2.55,0,2.55]:
        for d in [-1,1]:
            if h>w:m.box(x+d*2.5,y+k,1.4,.7,0,.6,'Tin')
            else:m.box(x+k,y+d*2.5,.7,1.4,0,.6,'Tin')
    label(f,x,y-h/2-.86,ref)
for ref,x,y,title in [('J3',45.8,2.8,'门锁接口'),('J6',111.9,21.9,'接口待核')]:
    part(ref,title,'2P',x,y,5.2,2.55,7,'OA=U6.OA OB=U6.OB' if ref=='J3' else '','plug')
    m.box(x,y,5.2,2.55,0,2,'Yellow',.3)
    for dx in [-1.27,1.27]:m.box(x+dx,y,.62,.62,-2.45,7,'Gold',.06,.05)
    label(f,x,y-1.94,title,1.25)
for i,(x,y,pin,title) in enumerate([(1.8,50.3,'','电源'),(17.8,91,'TXD=CP2102','TXD'),(11.7,91,'RXD=CP2102','RXD'),(37.4,91,'G=PB9','绿灯 · 低有效'),(32,91,'R=PB8','红灯 · 低有效'),(86.3,1.4,'','无线电源'),(112,13,'IO12=U9','无线状态')]):
    ref=f'LED{i}'
    part(ref,title,'LED',x,y,1.5,3,.95,pin,'led',page=2 if i<3 else 4 if i<5 else 5)
    m.box(x,y,1.5,3,0,.43,'Tin')
    m.box(x,y,1.42,1.89,.43,.95,'Lens',.18,.07)
    m.box(x,y,.96,.7,.95,.96,'White')
    label(f,x,y+2.3 if i in [5,6] else y-2.3,ref)
for ref,x,y,pn in [('Y1',54.3,70.9,'32.768 kHz'),('Y2',63.4,75,'25 MHz'),('Y3',13.3,51.3,'unknown')]:
    part(ref,'晶振',pn,x,y,2.8,3.6,1.2,'IN=PC14 OUT=PC15' if ref=='Y1' else 'IN=PH0 OUT=PH1' if ref=='Y2' else '',page=6 if ref=='Y3' else 1)
    m.box(x,y,2.8,3.6,0,.4,'Tin')
    m.box(x,y,2.5,3.3,.4,1.2,'Shell',.35,.14)
    label(f,x,y-2.4,ref)
for ref,x,y in [('U2',20,65),('U8',90.2,28.7)]:
    part(ref,'稳压器','unknown',x,y,6,6,1.8,page=2 if ref=='U2' else 5)
    m.box(x,y,4,6,0,.28,'Tin')
    m.box(x,y,6,3.4,.28,1.8,'IC',.2)
    for d in [-2,0,2]:m.box(x+d,y+2.6,1,2,0,.6,'Tin')
    label(f,x-4,y,ref)

# Visible passives only. Coordinates follow the front photo, not a routed netlist.
for x,y,refs,dx,dy in [
    (9.4,45.2,'C36 R49 R48 C46',0,1.48),(18.4,42.1,'C38 C40',0,1.56),
    (22.1,42.1,'C39 C41',0,1.56),(16.7,45.8,'C42 C44',0,1.5),
    (26.3,49.2,'C37 R50 C45 R26',0,1.65),(54.9,59.3,'R5 C6',0,1.65),
    (77.9,53.4,'C5 C12 R6',0,1.68),(71.9,68.3,'C2 C1 R1',0,2.05),
    (61.1,70.9,'C8 C7',4.1,0),(50.9,6.1,'R37 R36',0,2),
    (45.8,14,'C27 R35',0,1.82),(82.9,12,'C21 C20 R14 R18',0,1.75),
    (83.3,25.1,'R17 R16',0,1.7),(90,22.6,'C31 C32',4.3,0),
    (19.3,87.2,'R7 C16 C15',3.3,0),(104.8,86.6,'R31 R32',3.5,0),
    (116.5,88.9,'C50 C49 C25',0,1.65),(52.1,31.4,'R25 R4 R3',0,3.5),
    (57.4,73.25,'C9',0,0),(93.9,48.8,'R30',0,0),(131,24.8,'D1',0,0),
    (12.3,59,'DZ4 DZ6',0,3.6),(12.3,78.5,'DZ2 DZ3',0,3.5),
    (15.1,73.9,'DZ1',0,0),(38.5,87.7,'R23',0,0),(60.1,49.4,'C3',0,0)]:
    for ref in refs.split():
        part(ref,'贴片电容' if ref[0]=='C' else '二极管' if ref[0]=='D' else '贴片电阻','unknown',x,y,2.6,1.16,.83,page=0)
        m.box(x,y,2.6,1.16,0,.68,'Tin')
        m.box(x,y,1.46,1.18,.12,.83,'Ceramic' if ref[0]=='C' else 'IC',.09,.05)
        f.rectangle(rect(x,y,2.95,1.43),outline=white,width=1)
        if dy>1.5:label(f,x+2.67,y,ref,1)
        x+=dx;y+=dy
for i,(x,y) in enumerate([(53.2,64.1),(34.7,84),(30.2,79.8),(83.4,21.1),(73,82),(70.5,78.4)]):
    part('Q'+str(i+1),'开关管','unknown',x,y,2,2.8,1,page=0)
    m.box(x,y,1.35,2.8,0,1,'IC',.08)
    for d,v in [(-1,-.85),(-1,.85),(1,0)]:m.box(x+d*.94,y+v,.83,.43,0,.5,'Tin')
for x,y,s in [(11.7,93.5,'RXD'),(17.8,93.5,'TXD'),(48.5,73,'BOOT0'),(54.8,94,'复位'),
              (54,76.8,'MG-T    U6-R'),(54,83.4,'MG-R    U6-T'),(37.6,60.9,'BAT1')]:
    label(f,x,y,s,1.29)

# Exposed solder joints on the rear, aligned with through-hole components.
for ref,x,y,columns,rows in [
    ('J1',43.2,37.4,[0],[-3.81,-1.27,1.27,3.81]),
    ('SW1',47.2,21.4,[-2.25,2.25],[-2,0,2]),
    ('BZ1',127.4,11.9,[0],[-5,5]),
    ('USB1',3.5,81.6,[-2,2],[-4,4]),('USB2',3.5,61.6,[-2,2],[-4,4]),
    ('S1',4.4,69.9,[-4,-2,0,2,4],[0])]:
    m.group=ref
    for dx in columns:
        for dy in rows:
            m.disk(x+dx,y+dy,.73,-1.71,-T,'Tin',16)
            m.walls('Tin',circular(x+dx,y+dy,.28,16),circular(x+dx,y+dy,.63,16),-2.25,-1.71)
            m.disk(x+dx,y+dy,.28,-2.28,-2.25,'Shell',16)

# Partial parallel trace bundles visible in the photos, purely cosmetic.
for draw,points,count in [
    (b,[(5,23.7),(20,23.7),(21.6,25.3),(47,25.3),(54,32.3),(54,49)],5),
    (b,[(54,34),(56,36),(91,36),(98,43)],4),
    (b,[(93,62),(93,73),(104,84),(126,84)],4),
    (f,[(25,54),(46,54),(49,57),(58,57)],4),
    (f,[(39,52),(51,52),(54,49),(57,49)],3),
    (f,[(68,51.7),(73,46.7),(81,46.7),(84,43.7)],5)]:
    for i in range(count):
        pts=[((x-i*.51)*S,(y+i*.51)*S) for x,y in points]
        draw.line(pts,'#0a396e',width=4)
        draw.line([(x,y+2) for x,y in pts],'#20588c',width=1)
front=Image.composite(Image.new('RGB',front.size,'#061428'),front,shadow.filter(ImageFilter.GaussianBlur(8)))
m.material('Front print','ffffff',.15,.46,front)
m.material('Rear print','ffffff',.15,.46,rear)
for ref,meta in m.extra.items():
    meta['materialID']=list(m.items[ref])
    positions=[v[:3] for primitive in m.items[ref].values() for v in primitive.vertices]
    meta['boundsMeters']=[[op(axis) for axis in zip(*positions)] for op in (min,max)]
assert m.extra.keys()==m.items.keys()
board=dict(boardID=ID,name='XYD SmartLock V2.3',physicalRevision='V2.51',schematicRevision='V2.3',
           coordinateSystem='front top left, x right, y down, +z outward, mm; estimated',
           components=list(m.extra.values()))
with (OUT/'Components.csv').open('w',encoding='utf-8-sig',newline='') as out:
    fields=['referenceDesignator','title','partNumber','package','positionMM','dimensionsMM','interactionType','pinMapping','verificationStatus']
    writer=csv.DictWriter(out,fields,extrasaction='ignore',lineterminator='\n')
    writer.writeheader()
    writer.writerows(m.extra.values())
(OUT/'SmartLock.json').write_text(json.dumps(board,ensure_ascii=False,indent=2))
raw=m.glb()
(OUT/'SmartLock.glb').write_bytes(raw)
template=Path(__file__).with_name('viewer.html').read_text()

def replace(before,after):
    global template
    assert before in template,before
    template=template.replace(before,after)


replace('STM32F407','XYD SmartLock V2.3')
replace('XYD / V3.2.1','F401 · PCB V2.51')
replace('信盈达开发板 · 三维查看器','信盈达智能锁 · 仅模型检查 · 尺寸估算')
replace('w/119,h/135',"w/158,h/(pose==='three'?131:108)")
replace('背面</button>','背面</button><button data-pose="side">侧面</button><button data-pose="iso">等轴</button>')
replace("rotation=name==='front'", """rotation=name==='side'?axis(1,0,0,-Math.PI/2):
    name==='iso'?multiply(axis(1,0,0,-Math.atan(Math.sqrt(2))),axis(0,0,1,Math.PI/4)):
    name==='front'""")
replace('w/158','w/(pose==="iso"?182:158)')
replace('function tint(p){',"""function tint(p){
  if(p.mat==='Lens' && p.name==='LED4' && observedLights.red===true)return [1,.09,.08];
  if(p.mat==='Lens' && p.name==='LED3' && observedLights.green===true)return [.09,1,.32];
  if(selected===p.name)return [.99,.65,.18];""")
replace('p.texture>=0);','p.texture>=0&&selected!==p.name);')
replace('t=tex[p.texture]','t=selected===p.name?null:tex[p.texture]')
replace("pose=name;tag.textContent", "pose=name;selected=null;tag.textContent")
replace('</style>',"""#selection{max-width:92%;white-space:normal;overflow-wrap:anywhere;border-color:#dd9425;background:#ffffffee}
@media(max-width:640px){header,.toolbar .set:last-child{display:none}.toolbar{flex-wrap:wrap;gap:2px}button{min-width:22px;padding:0 5px}}
</style>""")
a=template.index('  const names=',template.index('function pick'))
b=template.index('const pointers=',a)
inspector=Path(__file__).with_name('smartlock_viewer.js').read_text()
template=template[:a]+"  inspect(hit);\n}\n"+inspector+"\n"+template[b:]
replace('  textures=await decodeModel();','  textures=await decodeModel();installInspector();')
replace('<div class="hint">',"""<form id="search">
<input type="search" aria-label="定位位号、型号或 MCU 引脚" id="lookup" list="references" placeholder="位号 / PC6 / 型号">
<datalist id="references"></datalist><button>定位</button></form><div class="hint">""")
replace('</style>', """#search{position:absolute;right:10px;top:9px;display:flex;align-items:center;
background:#ffffffef;border:1px solid #becbce;border-radius:9px;padding:0 3px}
#lookup{font:12px system-ui;border:none;background:transparent;width:142px;padding:6px}
#search button{color:#146455;font-weight:600}
@media(max-width:720px){.hint{display:none}}
</style>""")
replace('installInspector();','installInspector();installLCD();')
replace('  gl.enable(gl.DEPTH_TEST);',"""  const lcdMap=gl.createTexture();
  maps.push(lcdMap);
  let uploaded=null;
  gl.enable(gl.DEPTH_TEST);""")
replace('for(const p of parts){gl.bindVertexArray(p.vao);',"""if(lcdFrame && uploaded!==lcdFrame){
      gl.bindTexture(gl.TEXTURE_2D,lcdMap);
      gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,240,240,0,gl.RGBA,gl.UNSIGNED_BYTE,lcdFrame.data);
      gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.NEAREST);
      gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.NEAREST);
      uploaded=lcdFrame;
    }
    for(const p of parts){if(p.lcd&&!lcdFrame)continue;gl.bindVertexArray(p.vao);""")
replace('for(const p of parts){const t=selected===p.name?null:tex[p.texture]',
        'for(const p of parts){if(p.lcd&&!lcdFrame)continue;const t=selected===p.name?null:p.lcd?lcdFrame:tex[p.texture]')
replace('__BOARD_DATA__',base64.b64encode(raw).decode())
(ROOT/'Sources/LabCore/Resources/BoardViewerSmartLock.html').write_text(template)
print(len(m.extra),'nodes,',len(raw),'bytes')
