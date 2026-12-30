#include <math.h>
#include <stdint.h>
static double hash2(int x,int y) {
    uint32_t a= ((uint32_t)x*1597334677u) ^ ((uint32_t)y*3812015801u);
    a^=a>>16;a*=0x7feb352du;a^=a>>15;a*=0x846ca68bu;a^=a>>16;return a*(2./4294967296.)-1;
}
double n(double a,double b){
    int x=floor(a),y=floor(b);double u=a-x,v=b-y;
    u=u*u*(3-2*u);v=v*v*(3-2*v);
    return (hash2(x,y)*(1-u)+hash2(x+1,y)*u)*(1-v)+(hash2(x,y+1)*(1-u)+hash2(x+1,y+1)*u)*v;
}
double ridges(double a,double b){
    double sum=0,g=.72,v=1;
    for(int i=0;i<8;i++){
        double h=1-fabs(n(a,b));h*=h;sum+=g*v*h;
        v=fmin(1,.5+h*1.3);g*=.536;
        double x=a;a=(a*.8-b*.6)*2.113+19.44;b=(.6*x+b*.8)*2.113-4.84;
    }return sum;
}
double fb(double a,double b){
    double sum=0,g=.72;
    for(int i=0;i<8;i++){sum+=g*n(a,b);g*=.55;double x=a;a=(a*.8-b*.6)*2.031+19.4;b=(.6*x+b*.8)*2.031+4.15;}
    return sum;
}
double fissure(double y,double z,double sign){
    z=z+sign*51.;
    double warp=z+.13*y+.143*fb(y*.73,z*.84);
    double h=y-.42*z-.23*fb(z*.82,y*.54);
    double a=fb(warp*1.23,h*.71);
    double b=ridges(warp*1.41,h*.29);
    double c=ridges(warp*2.15,h*4.05);
    return .38*a-.65*b-.21*c+.26*fb(.39*z,y*.35)+.085*fb(11*warp,1.91*h);
}
