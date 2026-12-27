#include <metal_stdlib>
using namespace metal;
struct Pose { float4 frame,figure,face,paw,motion,first,second,effects; };
struct V { float4 position [[position]]; float2 uv; };
struct Hair { float4 position [[position]]; float4 color; float edge; };
constant float TAU = 6.28318530718f;
constant float GROUND = .755f;

float2 spin(float2 q,float a) { float c=cos(a),s=sin(a);return float2(c*q.x-s*q.y,s*q.x+c*q.y); }
float bell(float x) { return exp(-x*x); }
float soft(float2 p) { return exp(-dot(p,p)); }
float seeded(uint a) {
    a ^= a>>16; a *= 0x7feb352du; a ^= a>>15; a *= 0x846ca68bu; a ^= a>>16;
    return float(a>>8)*5.960464478e-8;
}
float4 premul(float3 c,float a) { return float4(c*a,a); }
float4 over(float4 front,float4 back) { return front+back*(1.-front.a); }
float2 sizes(constant Pose& u) {
    return float2( .583*(1.+u.figure.x*.30),.546*(1.-u.figure.x));
}
float2 center(constant Pose& u) {
    return float2(u.frame.z,GROUND-u.frame.w-sizes(u).y*1.133);
}
// The underside spreads against the tabletop. The top stays light and free.
float2 project(float2 q,constant Pose& u) {
    float2 wh=sizes(u);
    float squash=u.figure.x;
    float y=q.y;
    float contact=1.-smoothstep(.01,.26,u.frame.w);
    float foot=1.15*sin(min(1.56,max(0.,y)*1.12));
    q.y=mix(y,foot-.092*q.x*q.x+.013*sin(7.*q.x),smoothstep(.0,.76,y)*contact);
    q.x*=1.+.072*clamp(y,-.7,.9)+.18*squash*smoothstep(-.2,1.,y);
    return center(u)+q*wh;
}
float3 baseTone(float2 p,float z,float layer,constant Pose& u) {
    float light=clamp(.422+.381*z-.40*p.y+.165*p.x+.114*layer,0.,1.);
    float3 color=mix(float3(.774,.451,.256),float3(1.,.865,.666),smoothstep(-.2,.85,light));
    color=mix(color,float3(1.,.967,.866),.48*smoothstep(.80,1.05,light));
    color+=float3(.019,.011,.009)*bell(p.y);
    if (u.first.w>0.) {
        float ribbons=.055*sin(9.*p.x+6.*p.y)+.041*sin(15.*p.y);
        float patch=smoothstep(.03,.93,-p.x-.54*p.y+ribbons);
        float echo=smoothstep(.14,.89,p.x-.29*p.y-ribbons);
        float3 shine=float3(.69+.34*light)+.055*layer;
        float3 fresh=mix(u.first.rgb,float3(1.),.17+.12*light);
        float3 earlier=mix(u.second.rgb,float3(1.),.19+.12*light);
        color=mix(color,fresh*shine,patch*u.first.w);
        color=mix(color,earlier*shine,echo*u.second.w);
    }
    float2 cheeks=(float2(abs(p.x),p.y)-float2(.51,.25))/float2(.26,.18);
    color-=float3(.0,.09,.08)*soft(cheeks)*(.22+.78*u.motion.z);
    return color;
}
vertex V coverScreen(uint id [[vertex_id]]) {
    float2 uv=float2((id<<1)&2,id&2)*2.-1.;
    V o;o.position=float4(uv.x,-uv.y,0.,1.);o.uv=uv;return o;
}
fragment float4 undercoat(V in [[stage_in]],constant Pose& u [[buffer(0)]]) {
    float2 point=in.uv;
    float2 st=(point-float2(u.frame.z*.55,GROUND+.002));
    float s=1.+.65*u.frame.w;
    float shadow=soft(st/float2(.478*s,.062*s))*.258+soft(st/float2(.345*s,.033*s))*.21;
    float4 bottom=premul(float3(.335,.166,.084),shadow*exp(-6.*u.frame.w));
    float2 p=(point-center(u))/sizes(u);
    p.x/=1.+.072*clamp(p.y,-.7,.9);
    float r=length(p);
    float3 root=baseTone(p,sqrt(max(0.,1.-r*r)),0.,u);
    return over(premul(root,1.-smoothstep(.81,1.105,r)),bottom);
}

// A strand is rooted on an ellipsoid, with bend, twist and axial lift. Each
// strip keeps its own seed during breathing, head turns and finger contact.
vertex Hair comb(uint v [[vertex_id]], uint id [[instance_id]],constant Pose& u [[buffer(0)]]) {
    const uint seq=id*17u+37u;
    float a=seeded(seq)*TAU;
    float b=seeded(seq+1),c=seeded(seq+2),d=seeded(seq+3),h=seeded(seq+4);
    float t=float(v>>1)/10.;
    float edge=(v&1)?1.:-1.;
    float time=u.frame.x;
    float rnd=seeded(seq+5);
    bool fringe=id<8100;
    bool guardHair=id>=27700;
    float radius=fringe?mix(.838,1.,b):sqrt(b)*.999;
    float3 root=float3(float2(cos(a),sin(a))*radius,sqrt(max(.0,1.-radius*radius)));
    if(fringe)root.z*=2.*d-1.;
    float2 rel=root.xy;
    float top=smoothstep(.14,.98,-rel.y);
    float lengthBias=.5+.5*sin(6.*a+1.4*sin(a*5.));
    float clump=sin(rel.y*8.-rel.x*5.+2.2*sin(rel.x*7.+rel.y*3.));
    float curl=sin(rel.y*20.+rel.x*7.+2.*clump);
    float2 part=rel-float2(.025,-.09);
    float2 outdir=normalize(part+float2(.001,0.));
    float2 crossdir=float2(-outdir.y,outdir.x);
    float2 dir=normalize(outdir+crossdir*(.33*clump+.095*curl+.27*(d-.5))+
                   float2(.025,-.15*top+.36*smoothstep(-.34,.7,rel.y)));
    float len=(.15+.139*c+.095*radius*radius)*(.825+.24*lengthBias);
    if(fringe)len=.172+.168*c+.075*lengthBias;
    if(guardHair)len*=1.08;
    bool down=id<3150;
    len*=1.+.11*top;
    float flex=(.055*clump+.026*curl+.083*(h-.5));
    float wave=(.012+.015*d)*sin(TAU*(t*(.75+.12*c)+.17*h-.12)+clump*1.06);
    float sway=.017*sin(time*1.60+4.*a+2.*b)+.012*sin(time*2.11+clump*2.-4.*a);
    float2 offset=dir*(len*t);
    offset+=crossdir*(flex*sin(t*2.8)+t*wave);
    offset+=float2(sway+.17*u.motion.x,.04*u.motion.w)*t*t*(.18+radius*radius);
    offset+=float2(.025*sin(a*4.+time*.6),.06*(1.-top))*t*t;
    // Head rotation, including foreshortening at the outside of each cheek.
    if(down) {
        float bend=(d>.51?1.:-1.);
        float curve=(2.30+.86*c)*t;
        offset=outdir*((.32+.211*h)*sin(curve*.78))+
               crossdir*(bend*(.134+.23*c)*(1.-cos(curve))*.56+flex*sin(3.6*t));
        offset+=float2(sway*1.65+.16*u.motion.x,.057*u.motion.w)*t*t;
    }
    float3 p=root;
    p.xy+=offset;
    p.z+=root.z*.12*t;
    p.xz=spin(p.xz,-u.figure.z);
    p.yz=spin(p.yz,-u.figure.w);
    p.xy=spin(p.xy,u.figure.y);
    float2 sp=project(p.xy,u);
    float2 r=sp-u.paw.xy;
    float dent=u.paw.z*soft(r/float2(.246,.19));
    sp+=dent*float2(.105*u.paw.w*t-.056*root.x,.064-.05*root.y)*(.32+.68*t);
    float limit=1.-smoothstep(.765,.955,abs(sp.x));
    limit*=smoothstep(-.993,-.81,sp.y);
    float lightLayer=t*.65+.25*(c-.5)+.17*clump;
    float3 pigment=baseTone(rel,max(root.z,0.),lightLayer,u);
    float value=seeded(seq+8);
    pigment+=(.237*(value-.5)+.085*t-.036+.046*curl+.018*clump)*float3(.58,.9,1.);
    pigment+=float3(.006,.021,.016)*(.5+.5*sin(a*13.+.5*clump));
    pigment-=float3(.09,.113,.085)*dent;
    float3 tip=mix(float3(.965,.692,.42),float3(1.,.975,.883),value);
    if(guardHair)pigment=mix(pigment,tip,.64);
    if(down)pigment=mix(float3(.86,.568,.32),float3(.995,.89,.704),h);
    float alpha=(fringe?.49:(guardHair?.64:.78))*(.58+.42*h)*(1.-.84*t*t*t);
    if(down)alpha*=.58;
    alpha*=limit*(1.-.62*smoothstep(.84,1.,t));
    float2 tangent=spin(dir+crossdir*(flex*2.8*cos(2.8*t)+wave),u.figure.y);
    if(down)tangent=spin(outdir*cos(1.985*t)+crossdir*(d>.51?1.:-1.)*.55*sin(2.69*t),u.figure.y);
    float2 norm=normalize(float2(-tangent.y,tangent.x));
    float width=(fringe?.00223:(guardHair?.00185:.00289))*(.65+.65*rnd)*(1.-.65*t);
    float pix=1.55/u.frame.y;
    alpha*=min(1.,width/(pix*.80));
    sp+=edge*norm*max(width,pix);
    Hair o; o.position=float4(sp.x,-sp.y,0,1);o.edge=edge;
    o.color=premul(clamp(pigment,0.,1.),alpha);
    return o;
}
fragment float4 threadColor(Hair in [[stage_in]]){
    return in.color*(1.-smoothstep(.03,1.,abs(in.edge)));
}

// The hearts and motes drift independently of the squashed body.
float4 heart(float2 pt,float t,float side,float size) {
    if (t<=0. || t>=1.) return float4(0.);
    float2 pos=float2(side*(.39+.25*t+.043*sin(t*7.)),-.33-.51*t);
    float w=smoothstep(0.,.17,t)*(1.-smoothstep(.64,1.,t));
    float2 q=spin(pt-pos,.28*side)/(size*(.68+.32*w));
    q.y+=.68*sqrt(abs(q.x))-.32;
    float d=length(q*float2(1.,1.11));
    float3 coral=mix(float3(1.,.33,.36),float3(1.,.69,.69),saturate(.40-.57*q.y));
    coral+=.28*soft((q+float2(.46,.47))/.22);
    float4 rim=premul(float3(1.,.94,.82),w*.85*(1.-smoothstep(.90,1.11,d)));
    return over(premul(coral,w*(1.-smoothstep(.76,.91,d))),rim);
}
float4 spark(float2 pt,float t,float2 pos,float3 tint) {
    if (t<=0. || t>=1.) return float4(0.);
    float w=sin(3.14159*t);
    float2 q=(pt-pos-float2(.036*sin(7.*t),-.36*t))/float2(.078,.11);
    float2 r=sqrt(abs(q));
    float alpha=1.-smoothstep(.74*w,1.15*w+.01,r.x+r.y);
    float4 glow=premul(mix(tint,float3(1.),.25),.69*w*soft(q));
    return over(premul(float3(1.,1.,.94),alpha),glow);
}
float4 response(float2 pt,constant Pose& u) {
    float4 result=0.;
    if(u.effects.x>0.) {
        float t=1.-u.effects.x;
        result=over(heart(pt,t*1.17,-1.,.098),heart(pt,(t-.20)*1.25,1.,.072));
    }
    if(u.effects.y>0.) {
        float t=1.-u.effects.y;
        float3 glow=u.first.w>.01 ? u.first.rgb : float3(1.,.63,.14);
        result=over(spark(pt,t*1.43,float2(-.68,-.13),glow),result);
        result=over(spark(pt,(t-.15)*1.4,float2(.39,-.54),glow),result);
        result=over(spark(pt,(t-.31)*1.46,float2(-.29,-.52),glow),result);
        result=over(spark(pt,(t-.43)*1.76,float2(.69,-.05),glow),result);
    }
    return result;
}
fragment float4 eyes(V in [[stage_in]],constant Pose& u [[buffer(0)]]) {
    float open=saturate(u.face.x);
    float smile=u.face.y;
    float2 wh=sizes(u);
    float2 p=(in.uv-center(u))/wh;
    p=spin(p,-u.figure.y);
    float3 e=float3(.341,.089+.13*u.motion.y-.065*smile,.94);
    float side=p.x<sin(u.figure.z)*e.z?-1.:1.;
    e.x*=side;
    e.xz=spin(e.xz,-u.figure.z);
    e.yz=spin(e.yz,-u.figure.w);
    float2 delta=(p-e.xy)*wh;
    float faceR=.069*(1.-.03*smile);
    float2 q=delta/faceR;
    float2 cheek=(delta-float2(side*.078,.091))/float2(.108,.057);
    float4 blush=premul(float3(1.,.491,.448),soft(cheek)*(.32+.24*smile-.21*u.motion.y));
    float4 responseLayer=response(in.uv,u);
    if(dot(q,q)>13.)return over(responseLayer,blush);
    float focus=smoothstep(.0,.68,open);
    // A shallow depression in the coat, small amber eyes, two softbox reflections.
    float2 irisQ=q/float2(.97,.16+.94*open);
    float rad=length(irisQ);
    float3 brown=mix(float3(.175,.092,.068),float3(.578,.332,.164),smoothstep(-.2,1.,irisQ.y));
    float2 pupil=irisQ-float2(u.face.z,u.face.w)*.18;
    brown=mix(brown,float3(.17,.087,.058),.84*(1.-smoothstep(.48,.89,length(pupil))));
    brown+=float3(.107,.111,.132)*soft((pupil+float2(.22,.49))/float2(.86,.53));
    brown*=.65+.35*(1.-smoothstep(.73,1.,rad));
    float2 glint=pupil-float2(.258,-.361);
    brown=mix(brown,float3(1.,.967,.874),.94*(1.-smoothstep(.135,.245,length(glint))));
    brown+=float3(.71,.661,.565)*soft((pupil+float2(.357,-.198))/.105);
    brown+=float3(.247,.128,.045)*soft((pupil-float2(-.04,.758))/float2(.403,.096));
    float4 socket=premul(float3(.606,.297,.123),(.44*soft(q/float2(1.24,1.36))+.105*soft(q/1.89))*focus);
    float4 iris=premul(saturate(brown),(1.-smoothstep(.83,1.02,rad))*smoothstep(.07,.33,open));
    float arch=(smile*2.-1.)*.265;
    float v=q.y-arch*(q.x*q.x-.55);
    float taper=1.-smoothstep(.50,1.48,abs(q.x));
    float lid=bell(v/(.068+.078*taper))*taper;
    float4 closed=over(premul(float3(.305,.143,.073),lid*.98),
       premul(float3(.53,.256,.12),.48*taper*bell((v-.066)/.36)));
    return over(responseLayer,over(closed*(1.-smoothstep(.0,.36,open)),over(iris,over(socket,blush))));
}

// Tent reconstruction in premultiplied RGBA for the fine perimeter hairs.
fragment float4 downsample(V in [[stage_in]], texture2d<float> silk [[texture(0)]]) {
    constexpr sampler bilinear(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 uv=in.uv*.5+.5;
    float2 d=.78/float2(silk.get_width(),silk.get_height());
    float4 c=silk.sample(bilinear,uv)*.60;
    c+=.10*(silk.sample(bilinear,uv+d)+silk.sample(bilinear,uv-d)+
            silk.sample(bilinear,uv+float2(d.x,-d.y))+silk.sample(bilinear,uv+float2(-d.x,d.y)));
    return c;
}
