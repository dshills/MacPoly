#include <stdio.h>
#include <stdlib.h>
#include <zlib.h>
#include "rough.c"
enum {S=2048};
static uint8_t roughmap[S][1+3*S],patina[S][1+3*S];
static int sat(double x){return fmin(255,fmax(0,x*255));}
static void number(FILE *f,uint32_t n) {
    fputc(n>>24,f); fputc(n>>16,f); fputc(n>>8,f); fputc(n,f);
}
static void chunk(FILE *f,char *name,uint8_t *buf,int len){
    number(f,len);fwrite(name,1,4,f);uint32_t c=crc32(0,(void *)name,4);
    if(len){fwrite(buf,1,len,f);c=crc32(c,buf,len);}
    number(f,c);
}
static void png(char *file,uint8_t *data){
    FILE *f=fopen(file,"wb");if(!f)exit(1);
    fwrite("\211PNG\r\n\032\n",1,8,f);
    uint8_t head[]={0,0,8,0,0,0,8,0,8,2,0,0,0};
    chunk(f,"IHDR",head,13);
    uLongf size=compressBound(sizeof roughmap);
    uint8_t *p=malloc(size);
    if(compress2(p,&size,data,sizeof roughmap,4)!=Z_OK)exit(2);
    chunk(f,"IDAT",p,size);chunk(f,"IEND",0,0);fclose(f);free(p);
}
int main(){
    for(int i=0;i<S;i++) for(int j=0;j<S;j++){
        double x=j*4.4/S,y=i*4.4/S;
        double a=fb(x*.93,y*1.34),b=fb(x*4.86+13,y*5.3),c=fb(x*17.33,y*16.14);
        double sand=hash2(j,i)-.5;
        double damp=.5+.48*tanh(7*(a+.24*b+.18*c-.02));
        double grit=fmin(.993,fmax(.025,.192+damp*.51+.22*c+.37*sand+.19*b));
        int k=1+3*j;
        roughmap[i][k]=255;roughmap[i][k+1]=sat(grit);roughmap[i][k+2]=sat(.619+.14*b+.32*sand);
        double streak=fb(x*38+1.05*a,y*1.56),weather=.795+.243*a+.143*b+.115*c+.243*streak+.083*sand;
        double rust=fmin(.77,fmax(0,-.38-1.45*streak-.49*b-.41*c));
        patina[i][k]=sat(weather+.18*rust);
        patina[i][k+1]=sat(weather-.14*rust);
        patina[i][k+2]=sat(weather-.28*rust);
    }
    png("Film.png",(void*)roughmap);png("Wear.png",(void*)patina);
    return 0;
}
