// SPDX-License-Identifier: GPL-3.0-or-later
// Firmware-independent profile math and the existing Core EEPROM bank format.
#ifndef CU_MODES_H
#define CU_MODES_H
#include <stdint.h>
#include <stdbool.h>
#include <math.h>
#define PM_MAGIC 1129661774u
#define PM_KID_MAGIC 1129661771u
#define PM_FIELDS 13

typedef struct {
    float table[13], owner[8], wanted[8];
    int bank, generation, mode, light, id;
    bool ready, kids, dirty;
    int mph, watts;
    float can_time, ble_time, mode_time;
} pm_state;
typedef bool (*pm_read)(int, uint32_t*);
typedef bool (*pm_write)(int, uint32_t);
static float pm_float(uint32_t v) { union {uint32_t u;float f;} x; x.u=v;return x.f; }
static uint32_t pm_bits(float v) { union {uint32_t u;float f;} x; x.f=v;return x.u; }
static bool pm_speed(int i) { return i==0 || i==4 || i==7 || i==10; }
static bool pm_valid(const float *v) {
    for (int i=0;i<13;i++) if (!isfinite(v[i]) || v[i]<(pm_speed(i)?1:0) || v[i]>(pm_speed(i)?250:1)) return false;
    return true;
}
static void pm_defaults(pm_state *s) {
    *s=(pm_state){0};s->bank=-1;s->mode=1;s->mph=26;s->watts=1500;
    s->can_time=s->ble_time=-1;s->mode_time=-1;
    for(int i=0;i<13;i++) s->table[i]=1;
    s->table[0]=15;s->table[1]=.5f;s->table[4]=20;s->table[5]=.5f;
    s->table[7]=25;s->table[8]=.6f;s->table[10]=250;
}
static bool pm_read_bank(pm_read rd,int bank,int *seq,float *v) {
    uint32_t x;int at=64+16*bank;
    if(!rd(at,&x)||x!=PM_MAGIC||!rd(at+15,&x)||x!=PM_MAGIC||!rd(at+1,&x)||x<1||x>65535)return false;
    *seq=(int)x;
    for(int i=0;i<13;i++){if(!rd(at+2+i,&x))return false;v[i]=pm_float(x);}
    return pm_valid(v);
}
static bool pm_commit(pm_state *s,pm_read rd,pm_write wr,const float *v) {
    if(!pm_valid(v))return false;
    int bank=s->bank==0?1:0,at=64+16*bank,seq=1+s->generation%65535;uint32_t x;
    if(!wr(at,0)||!rd(at,&x)||x!=0||!wr(at+1,seq))return false;
    for(int i=0;i<13;i++)if(!wr(at+2+i,pm_bits(v[i]))||!rd(at+2+i,&x)||x!=pm_bits(v[i]))return false;
    if(!rd(at+1,&x)||x!=(uint32_t)seq||!wr(at+15,PM_MAGIC)||!rd(at+15,&x)||x!=PM_MAGIC||!wr(at,PM_MAGIC))return false;
    float back[13];int got;
    if(!pm_read_bank(rd,bank,&got,back)||got!=seq)return false;
    for(int i=0;i<13;i++)s->table[i]=back[i];
    s->bank=bank;s->generation=seq;s->dirty=true;return true;
}
static bool pm_load(pm_state *s,pm_read rd,pm_write wr) {
    float a[13],b[13];int sa=0,sb=0;
    bool va=pm_read_bank(rd,0,&sa,a),vb=pm_read_bank(rd,1,&sb,b);
    unsigned delta=(unsigned)(sb-sa)&65535u;
    if(va||vb){bool use_b=vb&&(!va||(delta>0&&delta<32768));
        s->bank=use_b?1:0;s->generation=use_b?sb:sa;
        for(int i=0;i<13;i++)s->table[i]=use_b?b[i]:a[i];
    } else {
        uint32_t x;
        if(rd(0,&x)&&(x==240||x==1129661773u)){
            bool valid=true;
            for(int i=0;i<13;i++){if(!rd(8+i,&x)){valid=false;break;}a[i]=pm_float(x);}
            if(valid&&pm_valid(a)&&!pm_commit(s,rd,wr,a))return false;
        }
    }
    uint32_t m,on,mph,w;
    if(rd(203,&m)&&m==PM_KID_MAGIC&&rd(201,&mph)&&rd(202,&w)&&rd(200,&on)&&mph>=1&&mph<=99&&w>=1&&w<=30000){
        s->kids=on==1;s->mph=mph;s->watts=w;
    }
    return true;
}
// owner/wanted: brake scale, drive scale, min/max m/s, min/max duty, min/max watts.
static bool pm_capture(pm_state *s,const float *v,float uptime) {
    bool ok=uptime<30&&uptime>=0;
    for(int i=0;i<8;i++)if(!isfinite(v[i]))ok=false;
    ok=ok&&v[0]>=0&&v[0]<=1&&v[1]>0&&v[1]<=1&&v[2]<0&&v[3]>0&&v[4]>=0&&v[5]>v[4]&&v[5]<=1&&v[6]<=0&&v[7]>0;
    s->ready=ok;
    if(ok)for(int i=0;i<8;i++)s->owner[i]=v[i];
    s->dirty=true;return ok;
}
static void pm_limits(pm_state *s) {
    int idx=s->mode==0?0:s->mode==3?7:s->mode==4?10:4;
    float speed=s->table[idx]/3.6f;
    if(s->kids)speed=fminf(speed,s->mph*.44704f);
    for(int i=0;i<8;i++)s->wanted[i]=s->owner[i];
    s->wanted[0]=fminf(s->owner[0],s->table[s->mode==1?3:idx+2]);
    s->wanted[1]=s->mode==1?0:fminf(s->owner[1],s->table[idx+1]);
    s->wanted[2]=fmaxf(s->owner[2],-speed);s->wanted[3]=fminf(s->owner[3],speed);
    if(s->kids)s->wanted[7]=fminf(s->owner[7],s->watts);
}
static int pm_index(int key) { return ((key&4)?4:5)+3*(key&3); }
static int pm_units(pm_state *s,int key){return (int)(s->table[pm_index(key)]*((key&4)?100:10000)+.5f);}
// 0 success; 0x10 stale baseline; 0x20 busy; 0x30 invalid/storage error.
static int pm_field(pm_state *s,pm_read rd,pm_write wr,int key,int want,int expected,bool idle) {
    int max=(key&4)?25000:10000,min=(key&4)?100:0;
    if((key&3)>=3||key<0||key>6||want<min||want>max||expected<min||expected>max)return 48;
    if(!idle||s->mode!=1)return 32;
    if(expected!=pm_units(s,key))return 16;
    float v[13];for(int i=0;i<13;i++)v[i]=s->table[i];
    v[pm_index(key)]=(float)want/((key&4)?100:10000);
    if(v[pm_index(key)]==s->table[pm_index(key)])return 0;
    return pm_commit(s,rd,wr,v)?0:48;
}
#endif
