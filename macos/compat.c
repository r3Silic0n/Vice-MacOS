/* minimal compiler-rt availability helper */
#include <sys/sysctl.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
static int maj,min_,sub,init;
static void rd(void){char b[64]={0};size_t l=sizeof b-1;if(sysctlbyname("kern.osproductversion",b,&l,0,0)==0){char*p=b;maj=(int)strtol(p,&p,10);if(*p=='.')min_=(int)strtol(p+1,&p,10);if(*p=='.')sub=(int)strtol(p+1,&p,10);}init=1;}
int32_t __isOSVersionAtLeast(int32_t a,int32_t b,int32_t c){if(!init)rd();if(maj!=a)return maj>a;if(min_!=b)return min_>b;return sub>=c;}
int32_t __isPlatformVersionAtLeast(uint32_t p,uint32_t a,uint32_t b,uint32_t c){return __isOSVersionAtLeast(a,b,c);}
