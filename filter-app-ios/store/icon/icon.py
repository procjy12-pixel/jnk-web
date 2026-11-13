import sys, math
from PIL import Image, ImageDraw, ImageFont, ImageFilter, ImageChops
font, out, scale, rot = sys.argv[1], sys.argv[2], float(sys.argv[3]), float(sys.argv[4])
S=2; N=1024*S; c=N//2
def glow(cx,cy,r,col,a,blur):
    L=Image.new("RGB",(N,N),(0,0,0)); d=ImageDraw.Draw(L)
    d.ellipse([cx-r,cy-r,cx+r,cy+r],fill=tuple(int(v*a) for v in col))
    return L.filter(ImageFilter.GaussianBlur(blur))
def ring(cx,cy,r,w,col,a,blur):
    L=Image.new("RGB",(N,N),(0,0,0)); d=ImageDraw.Draw(L)
    d.ellipse([cx-r,cy-r,cx+r,cy+r],outline=tuple(int(v*a) for v in col),width=w)
    return L.filter(ImageFilter.GaussianBlur(blur))
im=Image.new("RGB",(N,N),(6,6,7))
# 렌즈플레어: 오른쪽 위 광원에서 왼쪽 아래로 흐르는 고스트. 은은하게
sx,sy=int(N*0.80),int(N*0.24)
add=lambda L: None
layers=[glow(sx,sy,int(N*0.20),(255,150,70),0.30,N*0.07), glow(sx,sy,int(N*0.035),(255,235,210),0.9,N*0.012)]
# 가로 줄기
st=Image.new("RGB",(N,N),(0,0,0)); d=ImageDraw.Draw(st); d.ellipse([sx-int(N*0.42),sy-int(N*0.004),sx+int(N*0.42),sy+int(N*0.004)],fill=(120,90,60))
layers.append(st.filter(ImageFilter.GaussianBlur(N*0.006)))
for t,r,col,a,kind in [(0.42,0.055,(40,150,160),0.33,'g'),(0.62,0.030,(255,120,60),0.38,'g'),(0.80,0.085,(40,150,160),0.20,'r'),(1.02,0.12,(255,110,50),0.16,'g'),(1.22,0.045,(230,60,50),0.30,'g')]:
    x=int(sx+(c-sx)*t*1.6); y=int(sy+(c-sy)*t*1.6)
    layers.append(glow(x,y,int(N*r),col,a,N*0.012) if kind=='g' else ring(x,y,int(N*r),int(N*0.006),col,a*1.6,N*0.004))
for L in layers: im=ImageChops.add(im,L)
# 글자
f=ImageFont.truetype(font,int(N*scale))
T=Image.new("RGBA",(N,N),(0,0,0,0)); td=ImageDraw.Draw(T)
bb=td.textbbox((0,0),"Cinemory",font=f); w=bb[2]-bb[0]; h=bb[3]-bb[1]
td.text((c-w/2-bb[0], c-h/2-bb[1]+N*0.01),"Cinemory",font=f,fill=(248,244,236,255))
T=T.rotate(rot,resample=Image.BICUBIC,center=(c,c))
im.paste(T,(0,0),T)
im.resize((1024,1024),Image.LANCZOS).save(out); print(out, round(w/N,3))
