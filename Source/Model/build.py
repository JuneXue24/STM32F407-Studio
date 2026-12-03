"""Generate the standalone GLB and the offline viewer shared by macOS and browsers."""
import argparse
import base64
from pathlib import Path
import math
from mesh import Model,W,H,THICK,circular,rounded
from printing import artwork, chip_art

def generate():
    m=Model()
    for name,c,metal,rough in [
            ('Laminate','ab9469',.05,.84),('Bore','566e71',.26,.7),
            ('Tin','becbd0',.42,.4),('Brushed alloy','a9b6bd',.5,.46),('Rim','e2e7e5',.38,.33),
            ('Pin brass','c9ad72',.52,.35),('Solder','a1adb8',.5,.37),('Mask under pad','568292',.16,.65),
            ('Plastic','273640',.05,.65),('Socket well','152128',.05,.8),('IC','303b45',.04,.62),
            ('Ivory','e4e6d9',.02,.48),('Sky jumper','60a4c6',.04,.57),('Capacitor','bb9d81',.04,.69),
            ('Indicator','a4c8c4',.04,.42),('Buzzer port','182229',0,.86)]:
        m.material(name,c,metal,rough)
    m.material('Front print','ffffff',.04,.64,artwork(False))
    m.material('Rear print','ffffff',.04,.66,artwork(True))
    m.material('MCU marking','ffffff',.03,.65,chip_art())
    m.board()
    def box(*args,**kwargs): m.box(*args,**kwargs)
    def solder(x,y,pin=1):
        # Ring pad, tapered meniscus and clipped lead projecting behind the PCB.
        m.disk(x,y,.80,-THICK-.06,-THICK-.006,'Mask under pad',12)
        bottom=circular(x,y,.35,10); base=circular(x,y,.65,10)
        m.walls('Solder',bottom,base,-THICK-.60,-THICK-.06)
        m.face('Solder',[(*p,-THICK-.60) for p in bottom],(0,0,-1))
        if pin: box(x,y,.45,.45,-THICK-.95,-THICK-.42,'Tin')
    def header(name,x,y,nx,ny,kind,pitch=2.54):
        m.group=name
        cx=x+(nx-1)*pitch/2; cy=y+(ny-1)*pitch/2
        w=nx*pitch; h=ny*pitch
        box(cx,cy,w,h,.04,1.8 if kind=='male' else 1.12,'Plastic',.3,.1)
        for i in range(nx):
            for j in range(ny):
                xx=x+i*pitch; yy=y+j*pitch
                solder(xx,yy)
                if kind=='female':
                    # Each socket has four open sloping walls and a recessed contact.
                    outer=rounded(xx,yy,pitch,pitch,0)
                    inner=rounded(xx,yy,1.50,1.50,0)
                    base=rounded(xx,yy,1.10,1.10,0)
                    m.walls('Plastic',outer,outer,1.12,6.15)
                    for k in range(4):
                        nk=(k+1)%4
                        m.face('Plastic',[(*outer[k],6.15),(*outer[nk],6.15),(*inner[nk],6.15),(*inner[k],6.15)],(0,0,1))
                    m.walls('Socket well',base,inner,1.13,6.15,inner=True)
                    box(xx,yy,.53,.42,1.13,2.1,'Pin brass')
                else:
                    length=5.8 if kind=='shrouded' else 6.65
                    box(xx,yy,.62,.62,1.05,length-.48,'Tin')
                    base=rounded(xx,yy,.62,.62,0); tip=rounded(xx,yy,.25,.25,0)
                    m.walls('Pin brass',base,tip,length-.48,length)
                    m.face('Pin brass',[(*p,length) for p in tip],(0,0,1))
        if kind=='shrouded':
            left=x-2.6; right=x+(nx-1)*pitch+2.6
            top=y-2.6; bottom=y+(ny-1)*pitch+2.6
            for xx in [left,right]: box(xx,cy,.88,bottom-top+.9,.05,7.6,'Plastic',.14)
            box(cx,bottom,right-left,.88,.05,7.6,'Plastic',.14)
            half=(right-left-4.7)/2
            for xx in [left+half/2,right-half/2]: box(xx,top,half,.86,.05,7.6,'Plastic',.14)
    header('P1 · GPIO',6.05,22.6,2,22,'male')
    header('P2 · GPIO',80.1,20.6,2,22,'male')
    header('U3 · TFT',24,2.27,17,2,'female')
    header('J11 · I2C2',7.45,2.45,3,3,'male')
    header('Power headers',5.0,11.0,4,4,'male')
    header('J10 · USART2',74.0,3.25,3,1,'male')
    header('J12 · SPI2',75.9,7.3,1,5,'male')
    header('J9 · WiFi',84.1,95.6,2,4,'female')
    header('JTAG · SWD',13.8,110.2,10,2,'shrouded')
    def ic(name,x,y,w,h,pins=4):
        m.group=name
        box(x,y,w,h,.36,1.53,'IC',.32,.13)
        for i in range(pins):
            yy=y+(i-(pins-1)/2)*min(1.26,(h-.7)/pins)
            for sign in [-1,1]:
                box(x+sign*(w/2+.52),yy,1.45,.40,.09,.34,'Tin',.04)
                box(x+sign*(w/2+.04),yy,.46,.40,.28,.80,'Brushed alloy')
        m.disk(x-w/2+.69,y-h/2+.65,.22,1.535,1.56,'Brushed alloy',12)
    ic('U7 · W25Q64',57.2,22.3,4.8,5,4)
    ic('U5 · AT24C02',44.6,70.5,4.55,4.65,4)
    ic('U9 · CH340C',29.2,102.65,4.6,4.25,4)
    m.group='U4 · STM32F407VGT6'
    x,y=44.4,43.1
    box(x,y,13.8,13.8,.31,1.84,'IC',.38,.2)
    poly=rounded(x,y,13.24,13.24,0)
    m.face('MCU marking',[(*p,1.845) for p in poly],(0,0,1),[(0,0),(1,0),(1,1),(0,1)])
    for i in range(25):
        offset=(i-12)*.50
        for sign in [-1,1]:
            for vertical in [True,False]:
                xx=x+(offset if vertical else sign*7.46); yy=y+(sign*7.46 if vertical else offset)
                box(xx,yy,.22 if vertical else 1.35,1.35 if vertical else .22,.08,.37,'Tin')
                box(x+(offset if vertical else sign*6.95),y+(sign*6.95 if vertical else offset),.22 if vertical else .39,.39 if vertical else .22,.34,.70,'Brushed alloy')
    m.group='RTC battery holder'
    bx,by=27.9,70.1
    m.disk(bx,by,7.7,.13,1.36,'Plastic',48)
    m.disk(bx,by,6.94,1.38,1.54,'IC',48)
    m.ring(bx,by,5.76,6.44,1.55,'Brushed alloy',48)
    outer=circular(bx,by,7.33,48); inner=circular(bx,by,6.56,48)
    m.walls('Tin',outer,outer,1.35,3.24); m.walls('Brushed alloy',inner,inner,1.54,3.24,inner=True)
    m.ring(bx,by,6.56,7.33,3.24,'Rim',48)
    box(bx,by-4.95,12.3,1.15,3.15,3.57,'Tin',.3,.1)
    box(bx,by,2.05,7.8,1.55,2.28,'Tin',.48,.16)
    for sign in [-1,1]: box(bx,by+sign*7.44,1.65,2.65,.05,1.32,'Tin',.38)
    m.group='B1 · buzzer'
    box(55.4,73.1,10.05,10.05,.12,5.4,'Plastic',1.18,.28)
    m.disk(55.4,73.1,1.02,5.405,5.43,'Buzzer port',28)
    m.ring(55.4,73.1,1.0,1.45,5.44,'IC',28)
    for sign in [-1,1]: box(55.4+sign*5.25,73.1,1.55,1.25,.07,.40,'Tin',.14)
    def usb(name,x,y):
        m.group=name
        # Open Type-C shell along the left edge; a tongue and contacts sit inside.
        near=x-3.7; far=x+3.7
        outline=rounded(y,1.9,8.6,3.48,1.45,6)
        aperture=rounded(y,1.9,7.75,2.72,1.16,6)
        for idx,(a,b) in enumerate(zip(outline,outline[1:]+outline[:1])):
            c,d=aperture[idx],aperture[(idx+1)%len(aperture)]
            hint=(0,b[1]-a[1],a[0]-b[0])
            m.face('Brushed alloy',[(near,*a),(near,*b),(far,*b),(far,*a)],hint)
            m.face('Rim',[(near,*a),(near,*b),(near,*d),(near,*c)],(-1,0,0))
            m.face('Socket well',[(near,*c),(near,*d),(far,*d),(far,*c)],(0,-hint[1],-hint[2]))
        m.face('Plastic',[(far,*p) for p in outline],(1,0,0))
        box(x+.5,y,5.8,5.6,1.59,2.02,'Plastic',.4)
        for i in range(9): box(x-.88,y+(i-4)*.49,3.2,.20,2.025,2.08,'Pin brass')
        for dy in [-2.2,2.2]: box(x+1.6,y+dy,1.15,.74,3.640,3.68,'IC',.18)
        for dy in [-4.4,4.4]: box(x+.4,y+dy,2.0,.65,.06,.49,'Tin',.12)
    usb('USB device · Type-C',3.1,92.0); usb('USB UART · Type-C',3.1,102.9)
    m.group='Power switch'
    box(4.1,82.4,8.7,8.55,.1,1.6,'Brushed alloy',.5,.24)
    box(4.1,82.4,7.9,7.8,1.6,3.45,'Ivory',.55,.25)
    box(4.1,82.4,3.75,3.7,3.45,5.60,'Sky jumper',.36,.20)
    m.group='Power regulator'
    box(34.7,88.6,9.8,10.1,.18,1.20,'Tin',.2)
    box(33.9,88.6,8.9,9.3,.87,2.95,'IC',.32,.27)
    for i in range(3): box(27.4,88.6+(i-1)*2.18,5.4,.73,.09,.55,'Tin',.1)
    m.group='C1 · capacitor'
    box(47.5,87.8,6.9,7.0,.1,1.0,'Plastic',.6)
    m.disk(47.5,87.8,3.17,1.02,6.68,'Brushed alloy',32)
    m.disk(47.5,87.8,2.92,6.69,6.72,'Rim',32)
    for dx in [-.50,.50]: box(47.5+dx,87.8,.12,3.4,6.723,6.75,'Brushed alloy')
    def passive(x,y,w,h,col):
        box(x,y,w,h,.03,.37,'Tin',.07)
        box(x,y,w*.66,h*.94,.34,.78,col,.09,.05)
    m.group='Crystals and passives'
    for x,y,w,h in [(39.6,63.5,3.95,1.95),(46.4,63.4,3.6,2.95)]:
        box(x,y,w+.58,h+.56,.07,.49,'Plastic',.35)
        box(x,y,w,h,.5,1.29,'Rim',.5,.1)
    for x,y in [(34,32.4),(37,31.6),(51.5,33.3),(54,33.9),(56.8,49.1),(56.9,51.2),
                (32.4,51.9),(34.5,52.0),(34.8,56.7),(37.6,60.4),(41.1,60.4),(45.2,60.2),
                (49.1,63.3),(52,63.4),(54.1,63.3),(37.7,68.4),(38.0,70.1),(38.3,72.3),
                (44.5,76.4),(10.6,79.7),(11.1,82.2),(14.7,82.0),(10.8,85.2),(13.7,85.3),
                (19.2,87.2),(21.4,87.2),(23.0,87.2),(56.5,15.2),(56.5,16.8),(56.5,18.2)]:
        passive(x,y,2.2,1.02,'Capacitor' if int(x*10)%3 else 'IC')
    for i in range(5): passive(14+i*2.0,103.5,1.0,2.1,'IC')
    for i in range(8): passive(72.9,78.6+i*1.93,2.3,1.00,'IC')
    for i in range(6): passive(58.8+i*2.13,97.5,1.06,2.13,'IC')
    for light,x,y in [('L6 · Power',14.7,79.3),('L5 · UART',36.1,98.1),('L7 · UART',37.8,98.1)]:
        m.group=light
        passive(x,y,1.25,2.65,'Indicator')
    def jumper(name,x,y,rows):
        header(name,x,y,2,rows,'male')
        for xx in [x,x+2.54]:
            box(xx,y+(rows-1.5)*2.54,2.34,4.80,2.0,6.90,'Sky jumper',.30,.19)
            box(xx,y+(rows-1.5)*2.54,1.30,2.65,6.905,6.93,'Plastic',.18)
    jumper('UART1 jumpers',47.8,99.2,2); jumper('BOOT jumpers',45.0,108.6,3)
    for i in range(4):
        m.group='L'+str(i+1)
        m.extra[m.group]={'led':i}
        yy=96.4+i*2.30
        box(75.8,yy,3.12,1.65,.10,.55,'Tin',.14)
        box(75.8,yy,2.10,1.50,.55,1.04,'Indicator',.25,.10)
    for i,(x,y,vert) in enumerate([(74.1,108.9,False),(65.4,103.35,False),(56.8,108.95,False),(65.4,113.28,False),(81.4,83.25,True)]):
        m.group='K'+str(i+1)
        m.extra[m.group]={'key':i+1}
        w,h=(3.8,6.45) if vert else (6.45,3.8)
        box(x,y,w+.65,h+.6,.11,.58,'Plastic',.24)
        box(x,y,w,h,.56,1.86,'Brushed alloy',.49,.16)
        box(x,y,w-1.42,h-1.22,1.86,2.99,'Ivory',.39,.17)
        for sign in [-1,1]:
            for side in [-1,1]:
                box(x+sign*w*.48,y+side*h*.42,1.02,.78,.12,.53,'Tin',.09)
    m.group='U12 · microSD'
    # Coordinates are in the front reference system even for the rear card holder.
    x,y=80.4,85.7
    # The slot is open along +X. The card runs between base and cover.
    box(x,y,14.7,14.55,-THICK-.42,-THICK-.12,'Plastic',.45)
    box(x-6.8,y,.94,13.8,-THICK-1.9,-THICK-.39,'Plastic',.18)
    for j in range(8): box(x-.5,y-4.55+j*1.30,8.8,.43,-THICK-.49,-THICK-.43,'Pin brass',.08)
    box(x-.8,y,12.9,14.75,-THICK-2.22,-THICK-1.86,'Brushed alloy',.39,.10)
    for yy in [y-7.25,y+7.25]: box(x,y+(yy-y),14.5,.55,-THICK-2.22,-THICK-.1,'Tin',.13)
    box(x+6.7,y,.9,13.1,-THICK-2.22,-THICK-1.85,'Rim',.21)
    for j in range(8): box(x-7.7,y-4.58+j*1.30,1.68,.40,-THICK-.47,-THICK-.06,'Tin',.06)
    for dx in [-4,3.7]:
        box(x+dx,y+5.6,1.55,.43,-THICK-2.28,-THICK-2.23,'Plastic',.1)
    return m.glb()

if __name__=='__main__':
    ap=argparse.ArgumentParser()
    ap.add_argument('output',type=Path)
    dest=ap.parse_args().output; dest.mkdir(parents=True,exist_ok=True)
    glb=generate()
    (dest/'STM32F407-V3.2.1.glb').write_bytes(glb)
    source=(Path(__file__).parent/'viewer.html').read_text()
    (dest/'BoardViewer.html').write_text(source.replace('__BOARD_DATA__',base64.b64encode(glb).decode()))
