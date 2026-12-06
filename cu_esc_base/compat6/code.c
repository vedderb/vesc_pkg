// SPDX-License-Identifier: GPL-3.0-or-later
// VESC 6.00 adapter. No throttle/current commands; only RAM profile limits.
#include "vesc_c_if.h"
#include "modes.h"
HEADER
static pm_state *state(void){void **p=VESC_IF->get_arg(PROG_ADDR);return p?*p:0;}
// 6.00 has 128 custom slots; keep kids settings above the two mode banks.
static int slot6(int slot){return slot>=200&&slot<=203?slot-104:slot;}
static bool rd(int slot,uint32_t *v){eeprom_var x;if(!VESC_IF->read_eeprom_var(&x,slot6(slot)))return false;*v=x.as_u32;return true;}
static bool wr(int slot,uint32_t v){
    eeprom_var x;x.as_u32=v;bool ok=VESC_IF->store_eeprom_var(&x,slot6(slot));
    // Yield between flash writes so transport threads can drain their queues.
    VESC_IF->sleep_ms(1);return ok;
}
static bool idle(void){return fabsf(VESC_IF->mc_get_rpm())<50&&fabsf(VESC_IF->mc_get_tot_current_filtered())<.2f&&VESC_IF->mc_get_fault()==0;}
static lbm_value number(int x){return VESC_IF->lbm_enc_i(x);}
static lbm_value boolean(bool x){return x?VESC_IF->lbm_enc_sym_true:VESC_IF->lbm_enc_sym_nil;}
// The 6.00 reader accepts CHAR arrays; event-data-rx supplies BYTE arrays.
// Copy into an owned, terminated string before handing text to the reader.
static lbm_value text_data(lbm_value *a,lbm_uint n){
    if(n!=1||!VESC_IF->lbm_is_byte_array(a[0]))return VESC_IF->lbm_enc_sym_eerror;
    lbm_array_header_t *src=(lbm_array_header_t*)VESC_IF->lbm_car(a[0]);
    if(!src->size||src->size>511)return VESC_IF->lbm_enc_sym_eerror;
    lbm_value out;
    if(!VESC_IF->lbm_create_byte_array(&out,src->size+1))return VESC_IF->lbm_enc_sym_merror;
    lbm_array_header_t *dst=(lbm_array_header_t*)VESC_IF->lbm_car(out);
    uint8_t *data=(uint8_t*)dst->data;
    for(unsigned i=0;i<src->size;i++)data[i]=((uint8_t*)src->data)[i];
    data[src->size]=0;
    dst->elt_type=0x04u; // LBM_TYPE_CHAR in the bundled 6.00 ABI.
    return out;
}
// 6.00's built-in send-data rejects CHAR arrays (including string literals).
// Preserve its byte/list forms and add text for existing screen/iOS requests.
static lbm_value send_data(lbm_value *a,lbm_uint n){
    if(n!=1)return VESC_IF->lbm_enc_sym_eerror;
    char *text=VESC_IF->lbm_dec_str(a[0]);
    if(text){lbm_array_header_t *h=(lbm_array_header_t*)VESC_IF->lbm_car(a[0]);size_t len=0;
        while(len<h->size&&len<512&&text[len])len++;
        if(len>=h->size||len>511)return VESC_IF->lbm_enc_sym_eerror;
        VESC_IF->send_app_data((uint8_t*)text,len);return boolean(true);}
    if(VESC_IF->lbm_is_byte_array(a[0])){
        lbm_array_header_t *h=(lbm_array_header_t*)VESC_IF->lbm_car(a[0]);
        if(h->size>511)return VESC_IF->lbm_enc_sym_eerror;
        VESC_IF->send_app_data((uint8_t*)h->data,h->size);return boolean(true);
    }
    if(VESC_IF->lbm_is_cons(a[0])){
        uint8_t p[50];unsigned len=0;lbm_value tail=a[0];
        while(VESC_IF->lbm_is_cons(tail)&&len<50){lbm_value v=VESC_IF->lbm_car(tail);
            if(!VESC_IF->lbm_is_number(v))return VESC_IF->lbm_enc_sym_eerror;
            p[len++]=VESC_IF->lbm_dec_as_u32(v);tail=VESC_IF->lbm_cdr(tail);}
        VESC_IF->send_app_data(p,len);return boolean(true);
    }
    return VESC_IF->lbm_enc_sym_eerror;
}
static bool numbers(lbm_value *a,unsigned n,float *v,unsigned len){
    if(n!=len)return false;
    for(unsigned i=0;i<len;i++){if(!VESC_IF->lbm_is_number(a[i]))return false;v[i]=VESC_IF->lbm_dec_as_float(a[i]);if(!isfinite(v[i]))return false;}return true;
}
static bool table(lbm_value list,float *v){
    for(int i=0;i<13;i++){
        if(!VESC_IF->lbm_is_cons(list))return false;
        lbm_value x=VESC_IF->lbm_car(list);if(!VESC_IF->lbm_is_number(x))return false;
        v[i]=VESC_IF->lbm_dec_as_float(x);list=VESC_IF->lbm_cdr(list);
    }
    return VESC_IF->lbm_is_symbol_nil(list)&&pm_valid(v);
}
static lbm_value list(const float *v,int n){
    lbm_value out=VESC_IF->lbm_enc_sym_nil;
    for(int i=n-1;i>=0;i--)out=VESC_IF->lbm_cons(VESC_IF->lbm_enc_float(v[i]),out);
    return out;
}
static bool changed(pm_state *s,const float *live){
    if(!s->ready)return false;
    pm_limits(s);bool change=s->dirty;
    for(int i=0;i<8;i++)if(fabsf(live[i]-s->wanted[i])>fmaxf(.00001f,fabsf(s->wanted[i])*.000001f))change=true;
    s->dirty=false;return change;
}
static lbm_value start(lbm_value *a,lbm_uint n){
    pm_state *s=state();float v[9];if(!s||!numbers(a,n,v,9))return boolean(false);
    s->id=(int)v[8];bool ok=s->id>=0&&s->id<=253&&pm_load(s,rd,wr)&&pm_capture(s,v,VESC_IF->system_time());
    s->ready=ok;return boolean(ok);
}
static void status_frame(pm_state *s){
    uint8_t p[9]={25,0,0,0,0,3,0,0,0};p[2]=s->mode;p[4]=s->ready?0:1;
    VESC_IF->can_transmit_sid(25,p+1,8);
    if(s->ble_time>=0&&VESC_IF->system_time()-s->ble_time<5)VESC_IF->send_app_data(p,9);
}
static lbm_value tick(lbm_value *a,lbm_uint n){
    pm_state *s=state();float v[8];if(!s||!numbers(a,n,v,8))return boolean(false);
    bool update=changed(s,v);status_frame(s);
    // Let Lisp conf-set apply RAM limits. Injecting command 49 here would
    // replace 6.00's global transport reply callback and lose app replies.
    return update?list(s->wanted,8):boolean(false);
}
static lbm_value get_mode(lbm_value *a,lbm_uint n){(void)a;(void)n;return number(state()->mode);}
static lbm_value get_light(lbm_value *a,lbm_uint n){(void)a;(void)n;return number(state()->light);}
static lbm_value get_table(lbm_value *a,lbm_uint n){(void)a;(void)n;return list(state()->table,13);}
static lbm_value get_status(lbm_value *a,lbm_uint n){
    (void)a;(void)n;pm_state *s=state();float now=VESC_IF->system_time();
    float v[9]={s->mode,s->light,0,s->can_time<0?-1:now-s->can_time,s->ble_time<0?-1:now-s->ble_time,s->ready,s->kids,s->mph,s->watts};
    lbm_value out=VESC_IF->lbm_enc_sym_nil;
    for(int i=8;i>=0;i--)out=VESC_IF->lbm_cons((i==3||i==4)?VESC_IF->lbm_enc_float(v[i]):number((int)v[i]),out);
    return out;
}
static lbm_value save(lbm_value *a,lbm_uint n){
    pm_state *s=state();float expected[13],requested[13];
    if(n!=2||!table(a[0],expected)||!table(a[1],requested))return number(48);
    if(s->mode!=1||!idle())return number(32);
    bool changed=false;
    for(int i=0;i<13;i++){if(fabsf(expected[i]-s->table[i])>=.00001f)return number(16);if(requested[i]!=s->table[i])changed=true;}
    return number(!changed||pm_commit(s,rd,wr,requested)?0:48);
}
static void reply_field(pm_state *s,uint8_t *p,int via){
    int flags=p[3],key=flags&7,m=key&3;
    if(m>=3||(flags!=key&&flags!=(key|128)))return;
    int code=0;
    if(flags&128)code=pm_field(s,rd,wr,key,(p[4]<<8)|p[5],(p[6]<<8)|p[7],idle());
    int value=pm_units(s,key);uint8_t out[8]={0x57,0xB0,p[2],key|code,value>>8,value,1,0};
    if(via==1)VESC_IF->can_transmit_sid(0x540+s->id,out,8);else VESC_IF->send_app_data(out,8);
}
static bool kids(pm_state *s,uint8_t *p,unsigned len){
    if((len!=7&&len!=8)||p[0]!=0x4B||p[1]!=1||p[2]>1)return false;
    int mph=(p[3]<<8)|p[4],w=(p[5]<<8)|p[6];bool on=p[2];
    if(mph<1||mph>99||w<1||w>30000)return false;
    if(s->kids==on&&s->mph==mph&&s->watts==w)return true;
    // Write the enabled flag last, matching the shared 7.00 layout.
    if(!wr(201,mph)||!wr(202,w)||!wr(203,PM_KID_MAGIC)||!wr(200,on))return false;
    s->kids=on;s->mph=mph;s->watts=w;s->dirty=true;return true;
}
// sid = -1: direct app data. Other ids are real CAN standard identifiers.
static lbm_value receive(lbm_value *a,lbm_uint n){
    if(n!=2||!VESC_IF->lbm_is_number(a[0])||!VESC_IF->lbm_is_byte_array(a[1]))return boolean(false);
    pm_state *s=state();int sid=VESC_IF->lbm_dec_as_i32(a[0]);
    lbm_array_header_t *h=(lbm_array_header_t*)VESC_IF->lbm_car(a[1]);uint8_t *p=(uint8_t*)h->data;unsigned len=h->size;
    bool ble=sid==-1;
    if(!len)return boolean(false);
    if(ble&&p[0]==40)return boolean(false); // existing QML text channel, evaluated in Lisp
    if((ble||sid==0x500+s->id)&&len==8&&p[0]==0x57&&p[1]==0x32){reply_field(s,p,ble?2:1);return boolean(true);}
    if(ble){sid=*p++;len--;}
    float now=VESC_IF->system_time();
    if(sid==201&&len>=2&&len<=8){
        int m=p[0];s->light=p[1]==1;
        if(m>4)m=s->mode==0?1:s->mode;
        if(m!=s->mode&&now-s->mode_time>=.3f){s->mode=s->ready?m:1;s->mode_time=now;s->dirty=true;}
        if(ble)s->ble_time=now;else s->can_time=now;
        return boolean(true);
    }
    if(sid==212&&kids(s,p,len)){if(ble)s->ble_time=now;return boolean(true);}
    return boolean(true); // unsupported frames cannot drive a 6.00 input
}
static void stop(void *arg){VESC_IF->free(arg);}
INIT_FUN(lib_info *info){
    INIT_START
    pm_state *s=VESC_IF->malloc(sizeof(pm_state));if(!s)return false;
    pm_defaults(s);info->arg=s;info->stop_fun=stop;
    bool ok=VESC_IF->lbm_add_extension("ext-pm-start",start)&&VESC_IF->lbm_add_extension("ext-pm-tick",tick)&&
        VESC_IF->lbm_add_extension("ext-pm-mode",get_mode)&&VESC_IF->lbm_add_extension("ext-pm-light",get_light)&&VESC_IF->lbm_add_extension("ext-pm-table",get_table)&&
        VESC_IF->lbm_add_extension("ext-pm-status",get_status)&&VESC_IF->lbm_add_extension("ext-pm-save",save)&&VESC_IF->lbm_add_extension("ext-pm-rx",receive)&&
        VESC_IF->lbm_add_extension("ext-pm-text",text_data)&&VESC_IF->lbm_add_extension("send-data",send_data);
    // If registration fails, keep the allocated context until the loader stops
    // this library: already registered extensions must never see freed memory.
    return ok;
}
