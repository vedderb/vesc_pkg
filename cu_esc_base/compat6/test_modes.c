// SPDX-License-Identifier: GPL-3.0-or-later
#include <assert.h>
#include <stdio.h>
#include <string.h>
#include "modes.h"
static uint32_t ee[256];static bool present[256];static int fail_after=-1,writes;
static bool rd(int i,uint32_t *v){if(!present[i])return false;*v=ee[i];return true;}
static bool wr(int i,uint32_t v){if(fail_after>=0&&writes++==fail_after)return false;ee[i]=v;present[i]=true;return true;}
int main(void){
 pm_state s;pm_defaults(&s);assert(pm_load(&s,rd,wr));assert(s.mode==1&&s.bank==-1);
 float owner[8]={.7f,.8f,-3,40,.01f,.9f,-500,1200};assert(pm_capture(&s,owner,1));
 for(int m=0;m<5;m++){s.mode=m;pm_limits(&s);assert(s.wanted[0]<=.7f&&s.wanted[1]<=.8f&&s.wanted[2]>=-3&&s.wanted[3]<=40&&s.wanted[7]<=1200);if(m==1)assert(s.wanted[1]==0);}
 s.mode=1;assert(pm_field(&s,rd,wr,0,3500,5000,true)==0);assert(pm_units(&s,0)==3500);
 assert(pm_field(&s,rd,wr,0,5000,5000,true)==16);assert(pm_field(&s,rd,wr,4,1000,2000,false)==32);
 assert(pm_field(&s,rd,wr,4,0,2000,true)==48);assert(pm_field(&s,rd,wr,3,10,10,true)==48);
 s.mode=2;assert(pm_field(&s,rd,wr,0,5000,3500,true)==32);s.mode=1;
 uint32_t orig[256];bool op[256];memcpy(orig,ee,sizeof ee);memcpy(op,present,sizeof op);pm_state saved=s;
 for(int f=0;f<17;f++){memcpy(ee,orig,sizeof ee);memcpy(present,op,sizeof op);s=saved;fail_after=f;writes=0;assert(pm_field(&s,rd,wr,4,1400,2000,true)==48);pm_state boot;pm_defaults(&boot);assert(pm_load(&boot,rd,wr));assert(pm_units(&boot,4)==2000);}
 fail_after=-1;memcpy(ee,orig,sizeof ee);memcpy(present,op,sizeof op);s=saved;
 assert(pm_field(&s,rd,wr,4,1400,2000,true)==0);pm_state boot;pm_defaults(&boot);assert(pm_load(&boot,rd,wr));assert(pm_units(&boot,4)==1400&&pm_units(&boot,0)==3500);
 s.generation=65535;ee[64+16*s.bank+1]=65535;assert(pm_commit(&s,rd,wr,s.table));pm_defaults(&boot);assert(pm_load(&boot,rd,wr));assert(boot.generation==1);
 s.kids=true;s.mph=3;s.watts=400;s.mode=4;pm_limits(&s);assert(s.wanted[3]<=3*.44704f&&s.wanted[7]==400);
 owner[1]=0;assert(!pm_capture(&s,owner,1));owner[1]=1;assert(!pm_capture(&s,owner,31));owner[3]=NAN;assert(!pm_capture(&s,owner,1));
 puts("MODE_MATH_STORAGE_PASS: mode caps, validation, stale writes, neutral gate, 17 power-loss points, reboot, wrap, kids");
}
