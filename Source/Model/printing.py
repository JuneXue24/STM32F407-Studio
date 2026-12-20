"""Stylized board artwork, drawn in board coordinates. Traces are illustrative."""
from functools import lru_cache
from math import cos, sin, pi
from pathlib import Path
import os
import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter
from mesh import W,H
S=18
SILK='#e1ecf2'
MUTED='#9cc2d2'
FONTS=Path('/System/Library/Fonts/Supplemental')
@lru_cache(None)
def font_path(family):
    names={'regular':'Arial.ttf','bold':'Arial Bold.ttf','narrow':'DIN Condensed Bold.ttf','cn':'Arial Unicode.ttf'}
    linux={
        'regular': '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf',
        'bold': '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf',
        'narrow': '/usr/share/fonts/truetype/dejavu/DejaVuSansCondensed-Bold.ttf',
        'cn': '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
    }
    key='STUDIO_FONT_'+family.upper()
    # 默认 Mac 字体保持原样；Linux 使用有明确中文覆盖的字体，不退回缺字方框。
    path=Path(os.environ.get(key) or (str(FONTS/names[family]) if sys.platform=='darwin' else linux[family]))
    if not path.is_file():
        raise FileNotFoundError(f"缺少 {family} 字体：{path}；请安装 fonts-dejavu-core、fonts-noto-cjk，或设置 {key}")
    return path

@lru_cache(None)
def pixel_font(size, family):
    return ImageFont.truetype(str(font_path(family)),size)

@lru_cache(None)
def font(mm, family):
    return pixel_font(max(9,round(S*mm)),family)

def contacts(image, back):
    # A small baked contact shadow anchors the components to their board surface.
    mask=Image.new('L',image.size,0)
    draw=ImageDraw.Draw(mask)
    def shadow(x,y,w,h,level,rounded=.36):
        x+=.32; y+=.48
        draw.rounded_rectangle(((x-w/2)*S,(y-h/2)*S,(x+w/2)*S,(y+h/2)*S),
                               radius=max(1,round(rounded*S)),fill=level)
    if back:
        shadow(9.6,85.7,15.1,15.0,160)
    else:
        for x,y,w,h in [(7.3,49.3,5.3,56),(81.4,47.3,5.3,56),(44.3,3.5,43.5,5.4),
                        (26,111.5,29.9,8.4),(55.4,73.1,10.8,10.8),(44.4,43.1,16,16),
                        (3.1,92,8.4,9.3),(3.1,102.9,8.4,9.3),(4.1,82.4,9,9),
                        (34,88.6,10,10),(74.1,108.9,6.9,4.2),(65.4,103.35,6.9,4.2),
                        (56.8,108.95,6.9,4.2),(65.4,113.28,6.9,4.2),(81.4,83.25,4.2,6.9),
                        (85.4,99.4,5.5,10.8),(75.9,12.4,2.8,13),(8.8,14.8,10.7,10.7),
                        (10,5.0,8,8),(49.1,100.5,5.4,5.4),(46.3,111.1,5.4,8.0)]:
            shadow(x,y,w,h,145)
        shadow(27.9,70.1,16.1,16.1,155,7.7)
        shadow(47.5,87.8,7.3,7.3,135,3.5)
    return Image.composite(Image.new('RGB',image.size,'#163247'), image, mask.filter(ImageFilter.GaussianBlur(S*.50)))

def artwork(back):
    img=Image.new('RGB',(W*S,H*S),'#265b82' if back else '#285e85')
    dr=ImageDraw.Draw(img)
    def line(points,fill,width=.12):
        dr.line([(round(x*S),round(y*S)) for x,y in points],fill,width=max(1,round(width*S)),joint='curve')
    def via(x,y,r=.22):
        for rad,c in [(r,'#78a8ac'),(r*.49,'#234e6a')]:
            dr.ellipse([(x-rad)*S,(y-rad)*S,(x+rad)*S,(y+rad)*S],fill=c)
    def label(txt,x,y,size=1.25,family='bold',color=SILK):
        dr.text((x*S,y*S),txt,font=font(size,family),fill=color,anchor='mm',stroke_width=0)
    def rect(x,y,w,h,c=MUTED,lw=.115):
        line([(x,y),(x+w,y),(x+w,y+h),(x,y+h),(x,y)],c,lw)
    trace='#347092' if not back else '#346c91'
    fine='#397798' if not back else '#397396'
    if back:
        for i in range(16):
            x=25+2.43*i
            k=i%8
            line([(x,4),(x,19+1.36*k),(x+(-1 if i<8 else 1)*5.2,24.2+1.36*k),
                  (x+(-1 if i<8 else 1)*5.2,42+.94*k)],trace,.19)
        for i in range(16):
            y=22+i*2.43; edge=8 if i%2==0 else 82; sign=1 if edge==8 else -1
            line([(edge,y),(edge+sign*(3+i*.39),y),(edge+sign*(12+i*.39),y+9),
                  (edge+sign*(12+i*.39),64+i*.9),(edge+sign*(17+i*.39),69+i*.9)],fine,.17)
        for i in range(11):
            x=30+i*1.65
            line([(x,102+i*.7),(x,81+i*.65),(x+10,71+i*.65),(x+10,60+.65*i)],trace,.16)
            via(x+10,60+.65*i)
        label('信盈达',45,16,3.8,'cn'); label('用芯设计  用心服务',45,20.3,2.3,'cn')
        label('XYD',45,34,6.4,'narrow')
        label('STM32F407',45,39.0,2.15)
        label('信盈达物联网创新学习套件',45,82.5,1.9,'cn')
        label('XYD-DEVB-STM32F407-V3.2.1',45,85.0,1.75,'narrow')
        label('TF  /  microSD',9.5,94.8,1.28)
        label('U12',9.5,92.8,.98)
        return contacts(img, True)
    for i in range(22):
        y=23.2+2.45*i
        for right in [False,True]:
            edge=81 if right else 9
            sg=-1 if right else 1
            bend=3+(i%11)*.66
            cx=(53.8 if right else 36.7)
            end=34+i*.76
            line([(edge,y),(edge+sg*bend,y),(cx-sg*3,end),(cx,end)],trace,.19)
    for i in range(16):
        x=24+2.54*i
        line([(x,5.4),(x,9+i*.35),(x-3.4,12.4+i*.35),(x-3.4,20.3+i*.39)],fine,.14)
        via(x-3.4,20.3+i*.39,.19)
    for i in range(12):
        x=38+i*1.12
        line([(x,50.0),(x,53+i*.34),(x-3.2,56.2+i*.34),(x-3.2,58.2+i*.33)],fine,.15)
    for i in range(13):
        x=11+i*1.98
        line([(x,111),(x,103-i*.28),(x+4.6,98.4-i*.28),(x+4.6,94.5-i*.38)],trace,.14)
    left1='PB12 PB14 PD8 PD10 PD12 PD14 PC6 PC8 PA8 PA10 PA12 PA14 PC10 PC12 PD1 PD3 PD5 PD7 PB4 PB6 PB8 PE0'.split()
    left2='PB13 PB15 PD9 PD11 PD13 PD15 PC7 PC9 PA9 PA11 PA13 PA15 PC11 PD0 PD2 PD4 PD6 PB3 PB5 PB7 PB9 PE1'.split()
    right1='3.3V GND 5V PB10 PE14 PE12 PE10 PE8 PB2 PB0 PC4 PA6 PA4 PA2 PA0 PC2 PC0 3.3V GND PE6 PE4 PE2'.split()
    right2='3.3V GND 5V PB11 PE15 PE13 PE11 PE9 PE7 PB1 PC5 PA7 PA5 PA3 PA1 PC3 PC1 3.3V GND PC13 PE5 PE3'.split()
    for x,labels,y in [(2.5,left1,22.6),(12.6,left2,22.6),(75.0,right1,20.6),(87.5,right2,20.6)]:
        rect(x-2.15,y-1.25,4.3,22*2.54)
        for i,name in enumerate(labels):
            yy=y+i*2.54
            if i: line([(x-2.15,yy-1.26),(x+2.15,yy-1.26)],MUTED)
            label(name,x,yy,.99,'narrow')
    for name,x,y,f in [('LCD / TFT',43.3,9.0,1.34),('I2C',15.9,4.0,1.33),('USART2',72.4,3.4,1.16),('SPI2',83.1,13.1,1.16),
            ('U4',44.2,33.0,1.27),('W25Q64',57,27.3,1.17),('AT24C02',44.2,72.9,.97),('VBAT',28.1,79.6,1.16),
            ('B1',55.4,79.3,1.04),('POWER',12.5,79.7,1.18),('USB  /  DEV',13.8,91.5,1.05),('USB  /  UART',14,103,1.05),
            ('JTAG / SWD',23.8,105.7,1.18),('BOOT',46.2,105.2,1.02),('UART1',48.4,96.2,1.04),
            ('WIFI',85.7,92.4,1.05),('K5',78,81.7,1.13),('NRST',77.0,84.1,1.04),('K1',72.3,105.9,1.08),
            ('K2',66.5,99.8,1.08),('K3',56.0,106,1.08),('K4',64.1,111.1,1.08),('Y1',46.8,66.8,1.02),('Y2',38.4,65.7,1.02)]:
        label(name,x,y,f)
    for i in range(4):
        label('L'+str(i+1),72.7,96.3+i*2.34,.95)
    label('信盈达',60,87.2,3.65,'cn'); label('XYD  /  STM32F407',60,90.8,1.12,'narrow',MUTED)
    for x,y,w,h in [(35.8,34.2,17.8,17.8),(48.6,66.8,11.8,11.6),(53.0,19.5,8.3,6.2),
                    (22.4,.65,44.3,6.9),(42.5,96.9,11.5,7.4),(42.7,107.0,6.2,8.5),(82.7,93.3,6.6,13.2)]:
        rect(x,y,w,h)
    for i in range(8):
        label(['CS','WR','RST','D1','D3','D5','D7','D9'][i],24.0+i*2.54,8.0,.68,'narrow')
    return contacts(img, False)

def chip_art():
    img=Image.new('RGB',(400,400),'#303b45'); dr=ImageDraw.Draw(img)
    f=lambda size:pixel_font(size,'bold')
    for text,y,s,color in [('STM32',165,63,'#d9e6e8'),('F407VGT6',225,37,'#c2d4d9'),('ARM  CORTEX-M4',280,19,'#a8bdc5')]:
        dr.text((200,y),text,font=f(s),fill=color,anchor='mm')
    dr.ellipse((29,337,48,356),fill='#758994')
    return img
