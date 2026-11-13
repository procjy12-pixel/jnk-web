import sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops
font, out, style = sys.argv[1], sys.argv[2], sys.argv[3]
S=2; N=1024*S; c=N//2
def blob(box,col,blur):
    L=Image.new("RGB",(N,N),(0,0,0)); ImageDraw.Draw(L).ellipse(box,fill=col); return L.filter(ImageFilter.GaussianBlur(blur))
im=Image.new("RGB",(N,N),(4,4,5))
T=Image.new("L",(N,N),0); td=ImageDraw.Draw(T)
# 두 줄로 쌓아 네모를 가득 채움: 윗줄 왼쪽, 아랫줄 오른쪽으로 어긋나게
def fit(word, target):
    sz=int(N*0.3); f=ImageFont.truetype(font,sz); b=td.textbbox((0,0),word,font=f)
    sz=int(sz*target*N/(b[2]-b[0])); return ImageFont.truetype(font,sz)
for word,cx,cy in [("Cine",0.43,0.315),("mory",0.56,0.685)]:
    f=fit(word,0.76); b=td.textbbox((0,0),word,font=f)
    td.text((N*cx-(b[2]-b[0])/2-b[0], N*cy-(b[3]-b[1])/2-b[1]),word,font=f,fill=255,stroke_width=int(N*0.006),stroke_fill=255)
T=T.rotate(6,resample=Image.BICUBIC,center=(c,c))
if style=="1":   # 아나모픽 한 줄: 글자 뒤로 가는 푸른 빛줄기 + 오른쪽 끝 작은 광원
    y=int(N*0.50); x=int(N*0.80)
    for L in [blob([int(-N*0.1),y-int(N*0.003),int(N*1.1),y+int(N*0.003)],(40,95,150),N*0.004),
              blob([x-int(N*0.30),y-int(N*0.012),x+int(N*0.30),y+int(N*0.012)],(50,110,170),N*0.012),
              blob([x-int(N*0.05),y-int(N*0.05),x+int(N*0.05),y+int(N*0.05)],(70,130,190),N*0.03),
              blob([x-int(N*0.012),y-int(N*0.012),x+int(N*0.012),y+int(N*0.012)],(235,245,255),N*0.005)]: im=ImageChops.add(im,L)
elif style=="2": # 글자 자체가 빛을 받은 듯: 글자 뒤 따뜻한 번짐(할레이션)만
    g=Image.merge("RGB",[T.point(lambda v:int(v*0.75)),T.point(lambda v:int(v*0.22)),T.point(lambda v:int(v*0.08))]).filter(ImageFilter.GaussianBlur(N*0.022))
    im=ImageChops.add(im,g)
    x,y=int(N*0.84),int(N*0.30)
    im=ImageChops.add(im,blob([x-int(N*0.09),y-int(N*0.09),x+int(N*0.09),y+int(N*0.09)],(120,50,18),N*0.06))
else:            # 모서리에서 새어 드는 빛(라이트 리크) + 작은 고스트 두 개
    im=ImageChops.add(im,blob([int(N*0.62),int(-N*0.30),int(N*1.30),int(N*0.38)],(150,62,20),N*0.11))
    for t,r,col in [(0.55,0.022,(30,110,120)),(0.95,0.040,(120,45,20))]:
        x=int(N*0.86+(c-N*0.86)*t*1.7); y=int(N*0.12+(c-N*0.12)*t*1.7)
        im=ImageChops.add(im,blob([x-int(N*r),y-int(N*r),x+int(N*r),y+int(N*r)],col,N*0.006))
ink=Image.new("RGB",(N,N),(250,246,238)); im.paste(ink,(0,0),T)
im.resize((1024,1024),Image.LANCZOS).save(out)
