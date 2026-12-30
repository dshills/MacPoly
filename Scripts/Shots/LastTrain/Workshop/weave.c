#define main weather_main
#include "surface.c"
#undef main
int main(){
 for(int mode=0;mode<2;mode++){
  for(int i=0;i<S;i++) for(int j=0;j<S;j++){
    double x=j/2048.,y=i/2048.,t=2*M_PI;
    double fleck=hash2(i,j),slub=n(211*x,195*y), yarn=fb(18*x,32*y);
    double u=x*112+.12*sin(12*t*y)+.04*slub,v=y*144+.03*yarn;
    double knit=cos(t*(v+.45*cos(t*u)))+.55*cos(t*u);
    double twill=.6*sin(t*(x*193+y*162))+.31*sin(t*x*413)+.47*cos(t*y*396);
    double h=mode?knit:twill, seam=mode?cos(t*u/4):sin(t*(x*62+y*51));
    double l=.811+.13*fleck+.065*slub+.045*yarn+.089*h+.034*seam;
    if(mode)l+=.046*cos(t*u/14);
    int k=1+3*j;
    for(int c=0;c<3;c++)patina[i][k+c]=sat(l);
    double dx=.23*fleck+.12*slub+.24*(mode?sin(t*u):twill),dy=.19*hash2(j,i)+.28*(mode?sin(t*(v+.45*cos(t*u))):sin(t*396*y));
    double mag=sqrt(1+dx*dx+dy*dy);
    roughmap[i][k]=sat(.5+.5*dx/mag);roughmap[i][k+1]=sat(.5+.5*dy/mag);roughmap[i][k+2]=sat(.5+.5/mag);
  }
  png(mode?"Knit.png":"Serge.png",(void*)patina);png(mode?"KnitNormal.png":"SergeNormal.png",(void*)roughmap);
 }
}
