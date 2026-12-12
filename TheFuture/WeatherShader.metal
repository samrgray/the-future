// The weather drawn into each week row's day cells: billowy clouds peeking into the date
// strip, warm sunlight with shafts through gaps, rain that pools and ripples, snow that drifts
// and glints, fog, wind lines and storm flashes. Applied as a layer effect over the cells'
// backgrounds, so it composites onto whatever shade each day already has.
//
// Ported from the WebGL sandbox Sam tuned on 2026-12-11 ("Gently lumpy" Billows).
// Lengths are in points. Each day's values ease into its neighbors' across the outer 35% of
// its cell, so matching days share one scene and different days blend.

#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>
using namespace metal;

// Per day in `data`: sun, cloud, rain, snow, storm, fog, wind (0...1), unused,
// snow depth (pt), water depth (pt), cell top (pt), has forecast (0/1).
constant int STRIDE = 12;

struct Ctx {
  float T, colW, H, wg;
  float EDGED, FLAT, LAYER;
  device const float *d;
};

float ss(float a, float b, float x) { float t = clamp((x - a) / (b - a), 0.0, 1.0); return t * t * (3.0 - 2.0 * t); }
float gmod(float a, float b) { return a - b * floor(a / b); }

float get(thread const Ctx &C, int k, int i) { i = clamp(i, 0, 6); return C.d[i * STRIDE + k]; }
bool hasDay(thread const Ctx &C, int i) { return i >= 0 && i <= 6 && C.d[i * STRIDE + 11] > 0.5; }
// Each day's value holds through the middle of its cell and eases toward its neighbor at the
// edges. A day without a forecast counts as no weather, so the forecast's first and last days
// fade out into the days beside them instead of stopping at a hard edge.
float prof(thread const Ctx &C, int k, float x) {
  float p = x / C.colW; int c = clamp(int(floor(p)), 0, 6); float u = p - float(c);
  float own = get(C, k, c); float e = 0.35;
  if (u < e && c > 0) return mix(own, get(C, k, c - 1), 0.5 * ss(0.0, 1.0, 1.0 - u / e));
  if (u > 1.0 - e && c < 6) return mix(own, get(C, k, c + 1), 0.5 * ss(0.0, 1.0, 1.0 - (1.0 - u) / e));
  return own;
}

// Integer hashes: sin-based ones lose precision on phone GPUs and smear into streaks.
uint mixu(uint u){ u^=u>>16; u*=0x7feb352du; u^=u>>15; u*=0x846ca68bu; u^=u>>16; return u; }
float h11(float x){ return float(mixu(as_type<uint>(x)))/4294967295.0; }
float h21(float2 p){ int2 i=int2(floor(p)); return float(mixu(uint(i.x+50000)*73856093u ^ mixu(uint(i.y+50000)*19349663u)))/4294967295.0; }
float vn(float2 p){ float2 i=floor(p),f=fract(p); f=f*f*f*(f*(f*6.0-15.0)+10.0);
  return mix(mix(h21(i),h21(i+float2(1,0)),f.x),mix(h21(i+float2(0,1)),h21(i+float2(1,1)),f.x),f.y); }
float fbm(float2 p){ float s=0.0,a=0.5; for(int i=0;i<5;i++){ s+=a*vn(p); p=p*2.03+float2(1.7,9.2); a*=0.5; } return s; }

// Drift speed for anything that moves sideways. It must not vary with x: a speed that
// changes across the screen shears the pattern more every second, until it folds and chops.
float windG(thread const Ctx &C){ return C.wg; }

// k: 0 sun 1 cloud 2 rain 3 snow 4 storm 5 fog 6 wind 8 snow depth px 9 water depth px
// ---- noise for the clouds -------------------------------------------------
constant float2x2 ROT=float2x2(float2(0.8,0.6),float2(-0.6,0.8));   // each octave turned, so shapes don't line up with the pixel grid
float2 grad2(float2 i){ float a=h21(i)*6.2831853; return float2(cos(a),sin(a)); }
float gn(float2 p){ float2 i=floor(p), f=fract(p); float2 u=f*f*f*(f*(f*6.0-15.0)+10.0);
  float a=dot(grad2(i),f), b=dot(grad2(i+float2(1,0)),f-float2(1,0)), c=dot(grad2(i+float2(0,1)),f-float2(0,1)), d=dot(grad2(i+float2(1,1)),f-float2(1,1));
  return mix(mix(a,b,u.x),mix(c,d,u.x),u.y); }
float gfbm(float2 p,int oct){ float s=0.0,a=0.5; for(int i=0;i<7;i++){ if(i>=oct) break; s+=a*gn(p); p=ROT*p*2.03+float2(1.7,9.2); a*=0.5; } return 0.5+s; }
float snowTop(thread const Ctx &C, float x){ float d=prof(C, 8,x); if(d<0.2) return C.H; d*=0.8+0.5*(gfbm(float2(x*0.035,3.0),2)-0.5)*1.6; return C.H-d; }
float waterTop(thread const Ctx &C, float x){ float d=prof(C, 9,x); return C.H-d+sin(x*0.18+C.T*1.6)*0.3*min(d,1.0); }
float groundAt(thread const Ctx &C, float x){ return min(snowTop(C, x), waterTop(C, x)); }

// How far rain and snow lean (dx per dy, positive = toward the right, the way the wind blows).
// Averaged over a wide span so the lean changes gently between days.
float slantAt(thread const Ctx &C, float x){ float s=0.0; for(int k=-4;k<=4;k++) s+=prof(C, 6,x+float(k)*C.colW*0.3); return s/9.0*0.9; }

constant float NEAR_SP=6.0, NEAR_LEN=10.0;
float rainStreaks(thread const Ctx &C, float2 p){
  float a=0.0;
  float sl=slantAt(C, p.x);
  float2 q=float2(p.x-p.y*sl, p.y);
  float ground=groundAt(C, p.x);
  if(p.y>ground+0.5) return 0.0;
  for(int L=0;L<2;L++){
    float sp = L==0?4.0:NEAR_SP; float len = L==0?6.0:NEAR_LEN;
    float speed=(L==0?1.1:1.6)*C.H+40.0;
    float fall=C.H+len+speed*0.3;
    float ci=floor(q.x/sp);
    if(h11(ci*1.37+float(L)*91.0)>0.75) continue;
    float cx=(ci+0.5+0.4*(h11(ci*3.1+float(L)*7.0)-0.5))*sp;
    for(int m=0;m<3;m++){
      float ph=gmod(C.T*speed+h11(ci*5.7+float(L)+float(m)*17.3)*fall, fall);
      float y=ph-len+8.0; float dy=q.y-y; float dx=abs(q.x-cx);
      if(dy>0.0&&dy<len){ float t=dy/len;
        a+=ss(0.6,0.0,dx)*(0.15+0.85*pow(t,1.6))*(L==0?0.35:0.55)*ss(10.0,22.0,y); }
    }
  }
  return a;
}
// Where a near drop lands: a few droplets thrown up and out, and on water a brief bright bulge.
float2 rainSplash(thread const Ctx &C, float2 p){
  float a=0.0, bulge=0.0;
  float sl=slantAt(C, p.x);
  float speed=1.6*C.H+40.0; float dur=speed*0.3; float fall=C.H+NEAR_LEN+dur;
  float qg=p.x-(C.H-6.0)*sl;
  for(int dc=-2;dc<=2;dc++){
    float ci=floor(qg/NEAR_SP)+float(dc);
    if(h11(ci*1.37+91.0)>0.75) continue;
    float cx=(ci+0.5+0.4*(h11(ci*3.1+7.0)-0.5))*NEAR_SP;
    float gx=cx+(C.H-6.0)*sl;
    float surf=groundAt(C, gx);
    bool wet=prof(C, 9,gx)>0.2;
    for(int m=0;m<3;m++){
      float ph=gmod(C.T*speed+h11(ci*5.7+1.0+float(m)*17.3)*fall, fall);
      float k=(ph+8.0-surf)/dur; if(k<0.0||k>1.0) continue;
      float s=h11(ci*13.0+float(m)); if(s>0.8) continue;   // not every drop throws spray
      for(int j=0;j<3;j++){
        float side = j==1 ? 1.0 : -1.0;
        float spread=0.4+h11(ci*7.0+float(j)+float(m)*0.37); float up=0.4+0.6*h11(ci*11.0+float(j)+float(m)*0.53);
        float2 d=float2(gx+side*spread*4.0*k+sl*4.0*k, surf-up*8.0*k+12.0*k*k);
        if(d.y>surf+0.5) continue;
        a+=ss(0.75,0.15,length(p-d))*0.65*pow(1.0-k,1.3);
      }
    }
  }
  return float2(a,bulge);
}
// How far the pool's surface is pushed up (+) or down (-) at x by drops landing in it.
// Each drop punches a small crater that rebounds, then sends a train of short waves outward
// both ways. The train spreads and loses height as it travels, and dies out in about a second.
float ripple(thread const Ctx &C, float x){
  float h=0.0;
  float sl=slantAt(C, x);
  float speed=1.6*C.H+40.0; float dur=speed*0.3; float fall=C.H+NEAR_LEN+dur;
  float qg=x-(C.H-6.0)*sl;
  for(int dc=-4;dc<=4;dc++){
    float ci=floor(qg/NEAR_SP)+float(dc);
    if(h11(ci*1.37+91.0)>0.75) continue;
    float cx=(ci+0.5+0.4*(h11(ci*3.1+7.0)-0.5))*NEAR_SP;
    float gx=cx+(C.H-6.0)*sl;
    float wd=prof(C, 9,gx); if(wd<0.2) continue;
    float surf=C.H-wd;
    for(int m=0;m<3;m++){
      float ph=gmod(C.T*speed+h11(ci*5.7+1.0+float(m)*17.3)*fall, fall);
      float age=(ph+8.0-surf)/speed; if(age<0.0||age>1.3) continue;
      float d=abs(x-gx);
      h-=0.8*exp(-d*d/10.0)*exp(-age*12.0);                          // crater
      h+=0.45*exp(-d*d/12.0)*sin(age*24.0)*exp(-age*6.0);               // rebound bob
      float front=24.0*age, wdt=3.0+8.0*age;
      float q=(d-front)/wdt;
      h+=0.6*exp(-q*q)*cos((d-front)*0.55)*exp(-age*2.2)/(1.0+d*0.04);  // outgoing waves
    }
  }
  return h*clamp(prof(C, 9,x)*0.5,0.0,1.0);
}
// x: flake body, y: soft halo (so flakes still read on a white background)
float2 snowA(thread const Ctx &C, float2 p){
  float a=0.0, hal=0.0; float w=prof(C, 6,p.x); float ground=snowTop(C, p.x);
  if(p.y>ground) return float2(0.0);
  float sl=slantAt(C, p.x);
  for(int L=0;L<2;L++){
    float sp = L==0?6.0:9.0; float r = L==0?1.0:1.6; float speed=(L==0?0.1:0.16)*C.H+5.0+windG(C)*12.0;
    float fall=C.H+r*2.0;
    float drift=gmod(C.T*windG(C)*(L==0?30.0:45.0),3600.0);
    float2 q=float2(p.x-drift-p.y*sl, p.y);
    for(int dc=-1;dc<=1;dc++){
      float ci=floor(q.x/sp)+float(dc);
      float hs=h11(ci*2.13+float(L)*31.0); if(hs>0.6) continue;
      for(int m=0;m<2;m++){
        float y=gmod(C.T*speed+h11(ci*9.1+float(m)*3.3+float(L))*fall, fall)-r+4.0;
        float x=(ci+0.5)*sp+sin(C.T*(0.8+hs)+float(m)*2.0+ci)*3.0*(1.0-w*0.6);
        float d=length(q-float2(x,y));
        float tw=1.0+0.6*pow(max(0.0,sin(C.T*(3.0+hs*4.0)+ci*1.7+float(m)*2.3)),20.0);  // a flake catches the light now and then
        float f=(L==0?0.6:0.95)*ss(2.0,8.0,y);
        a+=ss(r,r*0.2,d)*f*tw;
        hal+=ss(r*2.2,r*0.8,d)*f;
      }
    }
  }
  return float2(a,hal);
}
float flash(thread const Ctx &C){ float c=gmod(C.T,7.0)/7.0; if(c<0.012) return 1.0; if(c<0.025) return 0.25; if(c<0.05) return 0.8*(1.0-(c-0.025)/0.025); return 0.0; }

float coverAt(thread const Ctx &C, float x){ return max(max(prof(C, 1,x), max(prof(C, 2,x),prof(C, 3,x))*0.95), prof(C, 4,x)); }


constant float LOW=14.0;   // "Peeking": roughly where cloud undersides sit
float driftUV(thread const Ctx &C){ return gmod(C.T*(0.03+windG(C)*0.09),400.0); }

// Cloud model. The outline comes from a smooth, broad field that slowly changes shape as it
// drifts; the fine billow detail only shades the inside (and nudges the edge by C.EDGED).
float silField(thread const Ctx &C, float2 uv, float seed){
  return gfbm(uv*0.85+float2(seed*13.7, seed*5.1+gmod(C.T*0.012,400.0)),2);
}
// How far down clouds reach varies along the row, so undersides aren't one straight line.
float vbias(thread const Ctx &C, float y, float2 uv, float seed){
  float b0=LOW*0.75+4.0*gn(float2(uv.x*0.6+seed*3.0,7.0))+2.5*gn(float2(uv.x*1.9+seed*4.0+17.0,9.0));
  float k=mix(8.0,3.0,C.FLAT);   // flat bases end more abruptly
  // Tops: low and rounded, poking a few points above the cell into the day above, at
  // heights that vary along the row.
  float t0=-11.0+8.0*gn(float2(uv.x*0.8+seed*5.0+11.0,3.0))+4.0*gn(float2(uv.x*2.3+seed*7.0+29.0,5.0))+2.5*gn(float2(uv.x*5.0+seed*2.0+43.0,1.0));
  return ss(b0-k*0.3, b0+k, y)*0.6 + ss(t0+7.0, t0-4.0, y)*0.8;
}
// Inverse of the normal curve, close enough: the z-score below which a fraction p falls.
float zq(float p){ p=clamp(p,0.01,0.99); return log(p/(1.0-p))/1.702; }
// The threshold that makes the clouds cover the target share of the strip around x. It's measured
// from the field itself across a day-wide window, so as one cloud drifts out of a cloudy day
// others grow in place to keep the cover, and a clear day pushes arriving clouds to shrink.
float thFor(thread const Ctx &C, float x, float target, float drift, float seed){
  float s=0.0, s2=0.0;
  for(int k=-4;k<=4;k++){
    float xs=x+float(k)*C.colW*0.15;
    float2 uvs=float2(xs*0.022+drift, (LOW*0.5+LOW)*0.06);
    float m=silField(C, uvs, seed)-vbias(C, LOW*0.5,uvs,seed);
    s+=m; s2+=m*m;
  }
  float mu=s/9.0, sd=sqrt(max(s2/9.0-mu*mu,1e-5));
  sd=max(sd,0.035);
  return mu+sd*zq(1.0-target);
}
float billowD(float2 q){ float b=0.0,a=0.5; for(int i=0;i<4;i++){ b+=a*abs(gn(q)); q=ROT*q*2.03+float2(3.1,1.7); a*=0.5; } return b; }

// x alpha, y depth inside the cloud, z how much a bump of the interior catches light from above
float3 cloudLayer(thread const Ctx &C, float2 p, float cover, float seed, float dmul, float edgeD, thread float &thOut){
  float target=0.97*pow(cover,1.1);
  float drift=driftUV(C)*dmul;
  float2 uv=float2(p.x*0.022+drift, (p.y+LOW)*0.06);
  float th=thFor(C, p.x,target,drift,seed); thOut=th;
  // How much interior detail, and at what size, drifts slowly from place to place, and there's
  // less of it under heavy cover, so a sky full of cloud isn't one repeated texture.
  // Gentle ranges: always some texture, never a smooth blur, never extra lumpy.
  float amp=mix(0.65,1.0,ss(0.35,0.65,gfbm(uv*0.32+float2(31.0,17.0)+seed,2)))*mix(1.0,0.8,ss(0.6,1.0,cover));
  // Two fixed sizes of billow blended, rather than one size that changes from place to place:
  // a changing size stretches the pattern where it changes fastest.
  float wv=ss(0.35,0.65,gfbm(uv*0.28+float2(5.0,41.0)+seed,2));
  float2 o=float2(0.0,-0.12);
  float d=mix(billowD(uv*1.9+seed*9.0), billowD(uv*2.6+seed*9.0+13.0), wv);
  float dUp=mix(billowD((uv+o)*1.9+seed*9.0), billowD((uv+o)*2.6+seed*9.0+13.0), wv);
  // The billows also push the top and bottom edges up and down a few points, so big solid
  // clouds have lumpy tops and undersides instead of smooth bands.
  float m=silField(C, uv,seed)-vbias(C, p.y+(d-0.16)*14.0*edgeD*4.0,uv,seed);
  float tops=C.FLAT>0.5 ? ss(LOW*0.9,LOW*0.2,p.y) : 1.0;   // with flat bases, the lumps are on top
  float e=m+edgeD*tops*(d-0.16)*mix(0.6,1.0,amp);
  // A soft rim a few pixels wide, mostly on the inside so the outline doesn't grow: the very
  // edge fades instead of being one hard, aliased pixel. The body stays opaque.
  float a=ss(th-0.006, th+0.03, e);
  a*=ss(0.0,0.12,cover);                 // only the last wisps onto a clear day fade; real clouds are opaque
  float t=clamp((e-th)/0.09,0.0,1.0);
  t=clamp(t*0.75+(d-0.16)*2.2*amp*ss(0.0,0.5,t),0.0,1.0);   // interior texture from the billows
  float l=clamp((d-dUp)*5.0,0.0,1.0)*t*amp;
  return float3(a,t,l);
}
float3 cloudAt(thread const Ctx &C, float2 p, float cover){
  if(p.y>LOW+22.0 || p.y<-26.0) return float3(0.0);
  float th;
  float3 front=cloudLayer(C, p,cover,0.0,1.0,C.EDGED,th);
  if(C.LAYER<0.5) return front;
  // a second, slower layer behind: bigger, dimmer, smooth-edged
  float th2;
  float3 back=cloudLayer(C, p+float2(0.0,-4.0),cover,1.0,0.6,0.0,th2);
  back.y*=0.5; back.z*=0.5;
  float a=front.x+back.x*(1.0-front.x)*0.75;
  return float3(a, mix(back.y*0.6, front.y, front.x/max(a,1e-3)), mix(back.z, front.z, front.x/max(a,1e-3)));
}
// Cheaper version of the outline for shading sunlight under the clouds (uses this pixel's threshold).
float occAt(thread const Ctx &C, float2 p, float th, float cover){
  if(p.y>LOW+22.0) return 0.0;
  float2 uv=float2(p.x*0.022+driftUV(C), (p.y+LOW)*0.06);
  float m=silField(C, uv,0.0)-vbias(C, p.y,uv,0.0);
  return ss(th-0.02,th+0.04,m)*ss(0.0,0.3,cover);
}

float windA(thread const Ctx &C, float2 p){
  float w=prof(C, 6,p.x); if(w<0.05) return 0.0;
  float rowH=19.0;
  float ri=floor(p.y/rowH);
  float ry=(ri+0.5)*rowH+(h11(ri*3.7)-0.5)*6.0;
  float len=46.0, per=150.0;
  float sp=95.0*(0.6+0.8*windG(C));
  float u=p.x-C.T*sp+h11(ri*9.1)*per;
  float xx=gmod(u, per);
  float y=ry+sin((p.x+C.T*sp)*0.04+ri)*1.5;
  float body=ss(0.0,len*0.3,xx)*ss(len,len*0.5,xx);
  float a=body*ss(0.5,0.0,abs(p.y-y))*0.26;
  a*=step(0.35,h21(float2(ri,floor(u/per))));
  return a*w;
}



// Everything drawn for one week's days at p (p.y measured from the day cell's top). With
// spill, this is the row below's weather reaching up into this row: only its cloud tops and
// a little sunlight, which keeps the top of each day from ending in a hard edge.
float3 scene(thread const Ctx &C, float2 p, float3 col, bool dark, float2 fragPx, bool spill) {
  float x=p.x, y=p.y;
  float sun=prof(C, 0,x), cl=prof(C, 1,x), rn=min(1.0,prof(C, 2,x)+prof(C, 4,x)), sn=prof(C, 3,x), st=prof(C, 4,x), fg=prof(C, 5,x);
  float wet=min(1.0,rn+sn);
  float cover=coverAt(C, x);
  float partly=min(1.0,cl*2.5)*(1.0-ss(0.6,0.9,cl));

  // clouds
  float3 cd=cover>0.01 ? cloudAt(C, p,cover) : float3(0.0);
  float ca=cd.x, ct=cd.y, cl_l=cd.z;
  // light under the clouds: many soft, jittered samples so the shadow edge is smooth, not stepped
  float occ=0.0;
  if (sun > 0.01 && cover > 0.01 && y < LOW+60.0) {
    float thO=thFor(C, p.x,0.97*pow(cover,1.1),driftUV(C),0.0);
    float jit=h21(fragPx+float2(3.0,7.0));
    for(int k=0;k<8;k++){ occ+=occAt(C, p+float2(0.4,-1.0)*(float(k)+jit)*4.5, thO, cover); }
    occ/=8.0;
  }

  // sunlight: warm glow along the top, shafts through gaps when partly cloudy
  // Below the cell's top the glow spreads down; above it (drawn by the row above) it reaches
  // up only a few points, so the day's top edge isn't a hard line.
  float up=exp(min(y,0.0)/4.0);
  float yy=max(y,0.0);
  float glow=(exp(-yy/16.0)*0.34+exp(-yy/50.0)*0.085)*(1.0-occ*0.85)*up;
  float shafts=(1.0-occ)*exp(-yy/45.0)*0.24*partly*up;
  float shimmer=pow(0.5+0.5*sin(x*0.11+y*0.045+C.T*0.12),6.0)*exp(-yy/40.0)*0.07*up;
  float light=(glow+shafts+shimmer)*sun;
  if(dark) col+=float3(1.0,0.70,0.32)*light*0.75;   // a little softer in dark mode
  else col*=1.0-float3(0.0,0.2,0.5)*((exp(-yy/18.0)*0.38+exp(-yy/50.0)*0.06)*(1.0-occ*0.85)*up+shafts*2.2+shimmer*4.0)*sun;   // rays stronger against a lighter glow

  // a faint even ceiling on overcast days, behind the separate clouds
  float sheet=0.35*ss(0.45,1.0,cover)*ss(LOW*1.2+6.0,0.0,y)*ss(-6.0,0.0,y);
  col=mix(col, dark ? float3(0.12,0.125,0.14)+wet*0.03 : float3(0.86,0.87,0.90)-wet*0.05, sheet);

  // thin parts of a cloud glow when the sun is behind it (silver lining)
  // The backlit edge reaches full brightness with only some sun, so it shows on partly sunny
  // days too; the sunlight itself stays as it was.
  float rim=(1.0-ct)*ss(0.05,0.45,sun);
  if(dark){
    // dimmer than before so clouds sit back in dark mode; rain and storm clouds stay a touch lighter and bluer
    float3 cc=mix(float3(0.12,0.125,0.14), float3(0.29,0.30,0.33), ct)+cl_l*0.13+wet*float3(0.05,0.06,0.08);
    cc*=1.0-sun*0.3*ct;
    cc+=float3(1.0,0.88,0.68)*rim*0.6;
    col=mix(col, cc, ca);
    col+=float3(0.8,0.85,1.0)*flash(C)*st*0.35*ca;
  } else {
    float under=ct*(1.0-cl_l)*0.75;   // build 230's steadier texture deepened this; keep light mode as it was
    float3 base=mix(float3(0.70,0.73,0.78), float3(0.52,0.55,0.61), wet);
    float3 cc=mix(float3(0.93,0.94,0.96), base, 0.25+0.75*under);
    cc=mix(cc, float3(1.0,0.95,0.82), clamp(rim*1.2,0.0,1.0));
    col=mix(col, cc, ca);
    col=mix(col, float3(1.0), flash(C)*st*0.5*ca);
  }

  if (spill) return col;   // the row above only gets cloud tops and a little glow

  float fn=fg<0.01 ? 0.0 : fbm(float2(x*0.01-C.T*0.03,y*0.05));
  col=mix(col, dark ? float3(0.75,0.77,0.8) : float3(0.78,0.80,0.84), fg*(dark?0.16:0.3)*ss(0.35,0.8,fn));
  col=mix(col, dark ? float3(0.85,0.88,0.95) : float3(0.55,0.60,0.68), clamp(windA(C, p),0.0,1.0));

  // what has built up at the bottom
  float waterD0=prof(C, 9,x);
  float wTop=waterTop(C, x)-((rn>0.01 && waterD0>0.2 && y>C.H-waterD0-6.0)?ripple(C, x)*rn:0.0), sTop=snowTop(C, x);
  float waterD=prof(C, 9,x), snowD=prof(C, 8,x);
  float2 spl=float2(0.0);   // splashes off (Sam, 2026-12-11)
  if(waterD>0.2 && y>wTop-1.0){
    float depth=clamp((y-(C.H-waterD))/max(waterD,1.0),0.0,1.0);   // from the resting surface, so ripples don't streak the body
    float3 wc = dark ? mix(float3(0.21,0.29,0.42), float3(0.09,0.12,0.18), depth) : mix(float3(0.70,0.80,0.92), float3(0.55,0.67,0.83), depth);
    float a=ss(wTop-0.6, wTop+0.6, y)*ss(0.2,1.5,waterD)*(dark?0.75:0.65);
    col=mix(col, wc, a);
    // a thin lit layer just under the surface, so the moving ripples read
    col=mix(col, dark ? float3(0.42,0.54,0.74) : float3(0.86,0.91,0.98), ss(wTop+2.2,wTop+0.3,y)*a*0.6);
  }
  if(snowD>0.2){
    float sa_=ss(sTop-0.7,sTop+0.7,y);
    if(sa_>0.0){
      float k=clamp((y-sTop)/14.0,0.0,1.0);
      float3 sc = dark ? mix(float3(0.98,0.99,1.0), float3(0.80,0.84,0.92), k) : mix(float3(0.93,0.95,0.99), float3(0.82,0.86,0.93), k);
      col=mix(col, sc, 0.94*sa_);
      // glints: tiny four-pointed sparkles that come and go
      float2 g=floor(p/3.0); float2 f=fract(p/3.0)*3.0-1.5;
      float cyc=C.T*0.7+h21(g+float2(5.0,9.0))*7.0;
      float ep=floor(cyc);                                  // a new draw every cycle, so glints wander
      float tw=h21(g+float2(17.0+ep*31.0,ep*7.0));
      if(tw>0.85){
        float ph=pow(sin(3.14159*fract(cyc)),4.0);
        float star=max(ss(1.5,0.0,abs(f.x))*ss(0.4,0.0,abs(f.y)), ss(1.5,0.0,abs(f.y))*ss(0.4,0.0,abs(f.x)));
        star=max(star, ss(0.7,0.0,length(f)));
        col=mix(col, float3(1.0), star*ph*(1.0-k*0.5)*sa_);
      }
    } else if(!dark){
      col=mix(col, float3(0.72,0.77,0.86), ss(2.0,0.0,sTop-y)*0.45);   // soft shadow line so white snow reads on white
    }
    // more glints right on the crest, where they show against the sky behind
    if(abs(y-sTop)<4.0){
      for(int dc=-2;dc<=2;dc++){
        float i=floor(x/5.0)+float(dc);
        float cyc=C.T*0.6+h11(i*5.3+0.7)*9.0;
        float ep=floor(cyc);
        float tw=h11(i*3.7+0.5+ep*1.618); if(tw<0.78) continue;
        float gx=(i+0.5)*5.0+(h11(i*1.9+ep*0.77)-0.5)*4.0;
        float2 f=p-float2(gx, snowTop(C, gx)+0.7);
        float ph=pow(sin(3.14159*fract(cyc)),3.0);
        float star=max(ss(3.6,0.0,abs(f.x))*ss(0.5,0.0,abs(f.y)), ss(3.6,0.0,abs(f.y))*ss(0.5,0.0,abs(f.x)));
        star=max(star, ss(1.1,0.0,length(f)));
        float halo=exp(-dot(f,f)/5.0)*0.55;
        col=mix(col, dark ? float3(1.0) : float3(1.0,0.97,0.86), clamp((star+halo)*ph,0.0,1.0));
      }
    }
  }

  float3 rainC = dark ? float3(0.72,0.82,1.0) : float3(0.38,0.48,0.64);
  if (rn > 0.01) col=mix(col, rainC, clamp((rainStreaks(C, p)*1.3+spl.x)*rn,0.0,1.0)*0.75);
  float2 sa=sn>0.01 ? snowA(C, p)*sn : float2(0.0);
  if(dark) col=mix(col, float3(1.0), clamp(sa.x,0.0,1.0)*0.9);
  else col=mix(col, float3(0.70,0.75,0.85), clamp(sa.x,0.0,1.0)*0.85);   // pale slate flakes on white

  return col;
}

[[ stitchable ]] half4 weatherScene(float2 position, SwiftUI::Layer layer, float t, float colW, float height,
                                     float darkMode, float scale, device const float *data, int count) {
  half4 under = layer.sample(position);
  if (under.a < 0.01h || count < 7 * STRIDE) return under;   // the gap above a new month's days
  Ctx C;
  C.T = t; C.colW = colW; C.H = height; C.d = data;
  C.EDGED = 0.25; C.FLAT = 0.0; C.LAYER = 0.0;   // "Gently lumpy" outlines
  float wg = 0.0; for (int i = 0; i < 7; i++) wg = max(wg, data[i * STRIDE + 6]);
  C.wg = wg;
  bool dark = darkMode > 0.5;
  int c = clamp(int(floor(position.x / colW)), 0, 6);
  // Each day's cell can sit lower than the row's top (the first days of a new month).
  float2 p = float2(position.x, position.y - data[c * STRIDE + 10]);
  float2 fragPx = position * scale;
  float3 col = float3(under.rgb);
  // The next week's cloud tops and glow, reaching up into the bottom of this week's days.
  // Drawn first, so nothing of the week below ever covers this week's own clouds.
  if (count >= 14 * STRIDE) {
    Ctx N = C;
    N.d = data + 7 * STRIDE;
    float nwg = 0.0; for (int i = 0; i < 7; i++) nwg = max(nwg, N.d[i * STRIDE + 6]);
    N.wg = nwg;
    float2 pn = float2(position.x, position.y - N.d[c * STRIDE + 10]);
    if (pn.y > -26.0 && (hasDay(N, c) || hasDay(N, c - 1) || hasDay(N, c + 1)))
      col = scene(N, pn, col, dark, fragPx, true);
  }

  // A day without a forecast only shows the fade from a neighbor that has one.
  if (hasDay(C, c) || hasDay(C, c - 1) || hasDay(C, c + 1))
    col = scene(C, p, col, dark, fragPx, false);

  col+=(h21(fragPx+float2(gmod(floor(C.T*30.0),64.0)*17.0,0.0))-0.5)/255.0*1.5;
  return half4(half3(clamp(col,0.0,1.0)), 1.0h) * under.a;
}
