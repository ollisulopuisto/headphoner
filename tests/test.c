#include "../src/peq.h"
#include "../src/preflight.h"
#include "../src/route.h"
#include "../src/shortcut.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
static DSP build(const char *str,double rate) {
    Profile p; char err[256]; DSP d;
    if(!peq_parse(str,&p,err,sizeof err) || !peq_build(&p,rate,&d,err,sizeof err)) { fprintf(stderr,"%s\n",err); assert(0); }
    return d;
}
static float ratio(DSP d,float hz) {
    double in=0,out=0;
    for(int i=0;i<48000;i++) {float l=.02f*sinf(6.2831853f*hz*i/48000),r=0;
        if(i>24000) in+=l*l;
        peq_frame(&d,&l,&r); assert(r==0);
        if(i>24000) out+=l*l;
    }
    return (float)(10*log10(out/in));
}
int main(void) {
    Profile p; char err[256];
    assert(peq_parse("\xef\xbb\xbf# AutoEq\r\nPreamp: -5.5 dB\r\nFilter 1: ON PK Fc 1000 Hz Gain -12 dB Q 1\r\nFilter 2: OFF PK Fc 200 Hz Gain 23 dB Q 1\r\n",&p,err,sizeof err));
    assert(p.count==1 && p.preamp==-5.5 && p.bands[0].hz==1000);
    // Synthetic AutoEq.app EqualizerAPO ParametricEq export: no catalog data.
    assert(peq_parse("Preamp: -4.20 dB\n"
                     "Filter 1: ON LSC Fc 105.0 Hz Gain 3.0 dB Q 0.70\n"
                     "Filter 2: ON PK Fc 380.0 Hz Gain -2.0 dB Q 1.23\n"
                     "Filter 3: ON HSC Fc 9600.0 Hz Gain -1.5 dB Q 0.65\n",&p,err,sizeof err));
    assert(p.count==3 && p.preamp==-4.20 && p.bands[0].kind==LSHELF && p.bands[0].q==0.70
           && p.bands[1].kind==PEAK && p.bands[2].kind==HSHELF && p.bands[2].q==0.65);
    assert(peq_parse("Filter 1: ON LS Fc 150 Hz Gain 4 dB Q 0.71\n# comment",&p,err,sizeof err) && p.count==1);
    const char *reject[]={"", "GraphicEQ: 100 3", "Preamp: NaN dB", "Preamp: 99 dB", "Preamp: 0 dB\nPreamp: 0 dB", "Filter 1: ON PK Fc -1 Hz Gain 1 dB", "Filter 1: ON PK Fc 200 Hz Gain 1 dB Q 0", "Filter foo: ON HP Fc 200 Hz", "Filter 2: ON XYZ Fc 200 Hz", "Filter 4: ON PK Fc 100 Hz Q 1.0", "Filter 1: ON PK Fc 50 Hz Fc 100 Hz Gain 1 dB"};
    for(size_t i=0;i<sizeof reject/sizeof *reject;i++) assert(!peq_parse(reject[i],&p,err,sizeof err));
    assert(peq_parse("Filter 1: ON HP Fc 25000 Hz",&p,err,sizeof err)); DSP d;
    assert(!peq_build(&p,48000,&d,err,sizeof err)); assert(peq_build(&p,96000,&d,err,sizeof err));
    assert(fabsf(ratio(build("Preamp: -6.0 dB",48000),1000)+6.0f)<.02);
    assert(fabsf(ratio(build("Filter 1: ON PK Fc 1000 Hz Gain -12 dB Q 1",48000),1000)+12)<.02);
    assert(fabsf(ratio(build("Filter 1: ON LS Fc 250 Hz Gain 6 dB Q 0.71",48000),30)-6)<.10);
    assert(fabsf(ratio(build("Filter 1: ON HS Fc 750 Hz Gain 6 dB Q 0.71",48000),12000)-6)<.10);
    assert(ratio(build("Filter 1: ON HP Fc 1000 Hz Q 0.71",48000),100)<-39);
    assert(ratio(build("Filter 1: ON LP Fc 1000 Hz Q 0.71",48000),10000)<-39);
    assert(ratio(build("Filter 1: ON NO Fc 1000 Hz Q 1.1",48000),1000)<-65);
    assert(fabsf(ratio(build("Filter 1: ON AP Fc 1000 Hz Q 0.7",48000),1000))<.01);
    assert(fabsf(ratio(build("Filter 1: ON BP Fc 1000 Hz Q 0.7",48000),1000))<.01);
    // Simultaneous stereo input must match running each channel alone.
    DSP stereo=build("Filter 1: ON PK Fc 900 Hz Gain -6 dB Q 1\n"
                     "Filter 2: ON LS Fc 200 Hz Gain 4 dB Q 0.71",48000);
    DSP left=stereo, right=stereo;
    for(int i=0;i<2048;i++) {
        float a=(i%37-18)*.01f, b=(i%53-26)*.01f;
        float expectedL=a, expectedR=b, silentR=0, silentL=0;
        peq_frame(&stereo,&a,&b);
        peq_frame(&left,&expectedL,&silentR);
        peq_frame(&right,&silentL,&expectedR);
        assert(a==expectedL && b==expectedR && silentL==0 && silentR==0);
    }
    d=build("Preamp: +12 dB",48000); float l=1,r=-.5; peq_frame(&d,&l,&r); assert(l==1 && r==-.5f);
    l=NAN; r=0; peq_frame(&d,&l,&r); assert(l==0 && r==0);
    assert(jack_mode("Unplugged")==JACK_EMPTY && jack_mode("Low Impedance")==JACK_LOW && jack_mode("High Impedance")==JACK_HIGH);
    assert(jack_mode("Line out")==JACK_OTHER && jack_mode(NULL)==JACK_UNKNOWN);
    bool ready[JP_LEGACY_PRESET_COUNT]={true,true,true}; Jack b[JP_LEGACY_PRESET_COUNT]={JACK_LOW,JACK_HIGH,JACK_UNKNOWN};
    assert(peq_choose(JACK_LOW,b,ready,JP_LEGACY_PRESET_COUNT,-1,false)==0 && peq_choose(JACK_HIGH,b,ready,JP_LEGACY_PRESET_COUNT,-1,false)==1);
    assert(peq_choose(JACK_LOW,b,ready,JP_LEGACY_PRESET_COUNT,-1,true)==-1 && peq_choose(JACK_LOW,b,ready,JP_LEGACY_PRESET_COUNT,2,false)==2);
    assert(peq_choose(JACK_EMPTY,b,ready,JP_LEGACY_PRESET_COUNT,0,false)==-1 && peq_choose(JACK_UNKNOWN,b,ready,JP_LEGACY_PRESET_COUNT,0,false)==-1);
    assert(peq_choose(JACK_OTHER,b,ready,JP_LEGACY_PRESET_COUNT,-1,false)==-1);
    b[2]=JACK_LOW; assert(peq_choose(JACK_LOW,b,ready,JP_LEGACY_PRESET_COUNT,-1,false)==-1);
    ready[2]=false; assert(peq_choose(JACK_LOW,b,ready,JP_LEGACY_PRESET_COUNT,-1,false)==-1);
    ready[0]=false; b[2]=JACK_UNKNOWN; assert(peq_choose(JACK_LOW,b,ready,JP_LEGACY_PRESET_COUNT,0,false)==-1);
    assert(peq_slot_action(false,false)==SLOT_IMPORT && peq_slot_action(false,true)==SLOT_IMPORT);
    assert(peq_slot_action(true,false)==SLOT_UNAVAILABLE && peq_slot_action(true,true)==SLOT_SELECT);
    // Simulate choice of slot 1 from bypass, explicit switch to slot 2, then bypass.
    Jack allUnknown[JP_LEGACY_PRESET_COUNT]={JACK_UNKNOWN,JACK_UNKNOWN,JACK_UNKNOWN}; bool loaded[JP_LEGACY_PRESET_COUNT]={true,true,false};
    assert(peq_choose(JACK_LOW,allUnknown,loaded,JP_LEGACY_PRESET_COUNT,-1,true)==-1);
    assert(peq_choose(JACK_LOW,allUnknown,loaded,JP_LEGACY_PRESET_COUNT,0,false)==0);
    assert(peq_choose(JACK_LOW,allUnknown,loaded,JP_LEGACY_PRESET_COUNT,1,false)==1);
    assert(peq_choose(JACK_LOW,allUnknown,loaded,JP_LEGACY_PRESET_COUNT,1,true)==-1);
    RouteGate gate={0}; RouteSnapshot low={7,48000,JACK_LOW}, high={7,48000,JACK_HIGH}, un={7,48000,JACK_EMPTY}, other={8,0,JACK_UNKNOWN}, hz={7,96000,JACK_HIGH};
    assert(route_observe(&gate,low,0)==ROUTE_PENDING && !route_can_play(&gate));
    assert(route_observe(&gate,low,.09)==ROUTE_SAME && !route_can_play(&gate)); // duplicate doesn't extend settling
    assert(route_observe(&gate,low,.215)==ROUTE_STABLE && route_can_play(&gate));
    assert(route_observe(&gate,low,.22)==ROUTE_SAME && route_can_play(&gate));
    route_invalidate(&gate); // physical jack event can signal a different pair in the same bucket
    assert(route_observe(&gate,low,1)==ROUTE_PENDING && !route_can_play(&gate));
    assert(route_observe(&gate,high,1.07)==ROUTE_PENDING);
    assert(route_observe(&gate,high,1.24)==ROUTE_SAME && !route_can_play(&gate));
    assert(route_observe(&gate,high,1.29)==ROUTE_STABLE && route_can_play(&gate));
    assert(route_observe(&gate,hz,2)==ROUTE_PENDING && !route_can_play(&gate)); // sample-rate change
    assert(route_observe(&gate,hz,2.23)==ROUTE_STABLE && route_can_play(&gate));
    assert(route_observe(&gate,un,4)==ROUTE_PENDING && !route_can_play(&gate)); // missed event seen on fallback
    assert(route_observe(&gate,un,4.23)==ROUTE_STABLE && !route_can_play(&gate));
    assert(route_observe(&gate,other,5)==ROUTE_PENDING && !route_can_play(&gate));
    assert(!route_watchdog(false,false) && !route_watchdog(true,true) && route_watchdog(true,false));
    loaded[9]=true; assert(peq_choose(JACK_LOW,allUnknown,loaded,JP_LEGACY_PRESET_COUNT,9,false)==9);
    allUnknown[9]=JACK_LOW; assert(peq_choose(JACK_LOW,allUnknown,loaded,JP_LEGACY_PRESET_COUNT,-1,false)==9);
    allUnknown[0]=JACK_LOW; assert(peq_choose(JACK_LOW,allUnknown,loaded,JP_LEGACY_PRESET_COUNT,-1,false)==-1);
    // A fresh installation has one import target. Sparse legacy IDs stay put.
    bool growing[72]={0};
    assert(peq_next_import_slot(NULL,0)==0 && peq_next_import_slot(growing,10)==0);
    growing[4]=true; growing[8]=true;
    assert(peq_next_import_slot(growing,10)==0);
    for(size_t i=0;i<70;i++) growing[i]=true;
    assert(peq_next_import_slot(growing,70)==70);
    growing[37]=false;
    assert(peq_next_import_slot(growing,70)==37);
    // Reassign stale snapshots safely, including slots beyond a 32-bit mask.
    enum { MULTI=70 };
    Jack assigned[MULTI]={[0]=JACK_LOW,[37]=JACK_LOW,[49]=JACK_HIGH,[69]=JACK_HIGH};
    bool imported[MULTI]={[0]=true,[37]=true,[49]=true,[69]=true};
    const size_t lowSlots[]={0,37}, stale[]={0}, mismatch[]={0,38};
    assert(peq_assignment_count(JACK_LOW,assigned,MULTI)==2 && peq_assignment_count(JACK_UNKNOWN,assigned,MULTI)==0);
    assert(!peq_move_assignment(JACK_LOW,assigned,imported,MULTI,49,stale,1,JACK_HIGH));
    assert(!peq_move_assignment(JACK_LOW,assigned,imported,MULTI,49,mismatch,2,JACK_HIGH));
    assert(!peq_move_assignment(JACK_LOW,assigned,imported,MULTI,48,lowSlots,2,JACK_UNKNOWN));
    assert(!peq_move_assignment(JACK_LOW,assigned,imported,MULTI,49,lowSlots,2,JACK_UNKNOWN));
    assert(assigned[0]==JACK_LOW && assigned[37]==JACK_LOW && assigned[49]==JACK_HIGH && assigned[69]==JACK_HIGH);
    assert(peq_move_assignment(JACK_LOW,assigned,imported,MULTI,49,lowSlots,2,JACK_HIGH));
    assert(assigned[0]==JACK_UNKNOWN && assigned[37]==JACK_UNKNOWN && assigned[49]==JACK_LOW && assigned[69]==JACK_HIGH);
    assert(peq_choose(JACK_LOW,assigned,imported,MULTI,-1,false)==49);
    assert(peq_choose(JACK_LOW,assigned,imported,MULTI,69,false)==69);
    JPShortcut many[MULTI]={0}; many[69]=jp_default_shortcut(1);
    assert(jp_shortcut_conflict(many,MULTI,48,many[69])==69);
    JPShortcut shortcut[JP_LEGACY_SHORTCUT_ACTIONS];
    for(unsigned i=0;i<JP_LEGACY_SHORTCUT_ACTIONS;i++) shortcut[i]=jp_default_shortcut(i);
    for(unsigned i=0;i<JP_LEGACY_SHORTCUT_ACTIONS;i++) assert(jp_valid_shortcut(shortcut[i]) && jp_shortcut_conflict(shortcut,JP_LEGACY_SHORTCUT_ACTIONS,i,shortcut[i])==-1);
    assert(shortcut[0].key==14 && shortcut[10].key==29);
    assert(jp_shortcut_conflict(shortcut,JP_LEGACY_SHORTCUT_ACTIONS,0,shortcut[10])==10);
    assert(!jp_valid_shortcut((JPShortcut){true,2,JP_SHIFT}));
    assert(!jp_valid_shortcut((JPShortcut){true,53,JP_COMMAND}));
    assert(!jp_valid_shortcut((JPShortcut){true,56,JP_COMMAND}));
    shortcut[10]=(JPShortcut){0}; assert(jp_shortcut_conflict(shortcut,JP_LEGACY_SHORTCUT_ACTIONS,0,jp_default_shortcut(10))==-1);
    // A quiet room must not end the wait: EQ starts with the first sound.
    Preflight pre={0}; preflight_begin(&pre,100);
    assert(preflight_step(&pre,100.1,1,0,false)==PREFLIGHT_WAIT);
    for(int i=0;i<600;i++) assert(preflight_step(&pre,100.2+i*.18,2+(unsigned long)i,0,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&pre,208.6,700,1,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&pre,208.7,701,3,false)==PREFLIGHT_ENGAGE);
    // A tap that stops delivering buffers, or an unsupported layout, still ends the wait at once.
    Preflight dead={0}; preflight_begin(&dead,0);
    assert(preflight_step(&dead,.5,1,0,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&dead,1.9,1,0,false)==PREFLIGHT_TAP_DEAD);
    Preflight bad={0}; preflight_begin(&bad,0);
    assert(preflight_step(&bad,.5,1,0,true)==PREFLIGHT_BAD_BUFFERS);
    // Silence first, then sound in the same tap: engage once it settles.
    Preflight late={0}; preflight_begin(&late,0);
    assert(preflight_step(&late,5,20,0,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&late,5.1,21,2,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&late,5.2,22,4,false)==PREFLIGHT_ENGAGE);
    // Sound that has already stopped must not engage: the cut-over check would
    // bypass 0.6 s later and clear the armed flag. Only audio still playing,
    // heard on two ticks in a row, engages.
    Preflight blip={0}; preflight_begin(&blip,0);
    assert(preflight_step(&blip,30,40,3,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&blip,30.18,41,3,false)==PREFLIGHT_WAIT);
    // Sound heard only inside the settle is not consumed: the next sound engages.
    Preflight early={0}; preflight_begin(&early,0);
    assert(preflight_step(&early,.1,1,3,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&early,.3,2,3,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&early,.48,3,3,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&early,20,60,4,false)==PREFLIGHT_WAIT);
    assert(preflight_step(&early,20.2,70,6,false)==PREFLIGHT_ENGAGE);
    puts("PASS: parser, filter response, channel isolation, clipping, preset rules, missed/duplicate route events, watchdog gating and the wait-for-audio preflight");
}
