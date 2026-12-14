#include "../src/peq.h"
#include "../src/catalog.h"
#include "../src/route.h"
#include "../src/shortcut.h"
#include <assert.h>
#include <stdlib.h>
#include <unistd.h>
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
    d=build("Preamp: +12 dB",48000); float l=1,r=-.5; peq_frame(&d,&l,&r); assert(l==1 && r==-.5f);
    l=NAN; r=0; peq_frame(&d,&l,&r); assert(l==0 && r==0);
    assert(jack_mode("Unplugged")==JACK_EMPTY && jack_mode("Low Impedance")==JACK_LOW && jack_mode("High Impedance")==JACK_HIGH);
    assert(jack_mode("Line out")==JACK_OTHER && jack_mode(NULL)==JACK_UNKNOWN);
    bool ready[PRESET_COUNT]={true,true,true}; Jack b[PRESET_COUNT]={JACK_LOW,JACK_HIGH,JACK_UNKNOWN};
    assert(peq_choose(JACK_LOW,b,ready,-1,false)==0 && peq_choose(JACK_HIGH,b,ready,-1,false)==1);
    assert(peq_choose(JACK_LOW,b,ready,-1,true)==-1 && peq_choose(JACK_LOW,b,ready,2,false)==2);
    assert(peq_choose(JACK_EMPTY,b,ready,0,false)==-1 && peq_choose(JACK_UNKNOWN,b,ready,0,false)==-1);
    assert(peq_choose(JACK_OTHER,b,ready,-1,false)==-1);
    b[2]=JACK_LOW; assert(peq_choose(JACK_LOW,b,ready,-1,false)==-1);
    ready[2]=false; assert(peq_choose(JACK_LOW,b,ready,-1,false)==-1);
    ready[0]=false; b[2]=JACK_UNKNOWN; assert(peq_choose(JACK_LOW,b,ready,0,false)==-1);
    assert(peq_slot_action(false,false)==SLOT_IMPORT && peq_slot_action(false,true)==SLOT_IMPORT);
    assert(peq_slot_action(true,false)==SLOT_UNAVAILABLE && peq_slot_action(true,true)==SLOT_SELECT);
    // Simulate choice of slot 1 from bypass, explicit switch to slot 2, then bypass.
    Jack allUnknown[PRESET_COUNT]={JACK_UNKNOWN,JACK_UNKNOWN,JACK_UNKNOWN}; bool loaded[PRESET_COUNT]={true,true,false};
    assert(peq_choose(JACK_LOW,allUnknown,loaded,-1,true)==-1);
    assert(peq_choose(JACK_LOW,allUnknown,loaded,0,false)==0);
    assert(peq_choose(JACK_LOW,allUnknown,loaded,1,false)==1);
    assert(peq_choose(JACK_LOW,allUnknown,loaded,1,true)==-1);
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
    loaded[9]=true; assert(peq_choose(JACK_LOW,allUnknown,loaded,9,false)==9);
    allUnknown[9]=JACK_LOW; assert(peq_choose(JACK_LOW,allUnknown,loaded,-1,false)==9);
    allUnknown[0]=JACK_LOW; assert(peq_choose(JACK_LOW,allUnknown,loaded,-1,false)==-1);
    JPShortcut shortcut[JP_SHORTCUT_ACTIONS];
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) shortcut[i]=jp_default_shortcut(i);
    for(unsigned i=0;i<JP_SHORTCUT_ACTIONS;i++) assert(jp_valid_shortcut(shortcut[i]) && jp_shortcut_conflict(shortcut,i,shortcut[i])==-1);
    assert(shortcut[0].key==14 && shortcut[10].key==29);
    assert(jp_shortcut_conflict(shortcut,0,shortcut[10])==10);
    assert(!jp_valid_shortcut((JPShortcut){true,2,JP_SHIFT}));
    assert(!jp_valid_shortcut((JPShortcut){true,53,JP_COMMAND}));
    assert(!jp_valid_shortcut((JPShortcut){true,56,JP_COMMAND}));
    shortcut[10]=(JPShortcut){0}; assert(jp_shortcut_conflict(shortcut,0,jp_default_shortcut(10))==-1);
    // Catalog: fixture checks plus a full validation of the bundled OPRA catalog.
    char tmp[256]; snprintf(tmp,sizeof tmp,"%s/catalog-test.XXXXXXXX",(getenv("TMPDIR")?:"/tmp"));
    int fd=mkstemp(tmp); assert(fd>=0);
    const char *fixture="# comment\n"
        "E\tSennheiser HD 650 \u00b7 Measured by oratory1990 \u00b7 AutoEQ\tPreamp: -4.7 dB\\nFilter 1: ON LS Fc 105 Hz Gain 5.2 dB Q 0.7\\nFilter 2: ON PK Fc 177 Hz Gain -2.9 dB Q 0.52\\n\n"
        "E\tApple AirPods Pro 2 \u00b7 Harman Target \u00b7 Rtings/AutoEQ\tPreamp: -3.4 dB\\nFilter 1: ON PK Fc 88 Hz Gain 2.1 dB Q 0.55\\n\n";
    assert(write(fd,fixture,strlen(fixture))==(ssize_t)strlen(fixture)); close(fd);
    Catalog cat; assert(catalog_load(tmp,&cat) && cat.count==2);
    remove(tmp);
    size_t hits[8];
    assert(catalog_search(&cat,"hd 650",hits,8)==1 && hits[0]==0);
    assert(catalog_search(&cat,"SENNHEISER",hits,8)==1);
    assert(catalog_search(&cat,"",hits,8)==2 && catalog_search(&cat,"nothing matches this",hits,8)==0); // empty query lists all
    assert(strstr(cat.entries[0].settings,"Preamp: -4.7 dB\nFilter 1: ON LS"));
    Profile cp; char cerr[256];
    for(size_t k=0;k<cat.count;k++) assert(peq_parse(cat.entries[k].settings,&cp,cerr,sizeof cerr));
    catalog_free(&cat); assert(cat.count==0 && !cat.entries);
    FILE *bundled=fopen("Resources/opra-catalog.txt","rb");
    if(bundled) {
        fclose(bundled);
        assert(catalog_load("Resources/opra-catalog.txt",&cat) && cat.count>10000);
        for(size_t k=0;k<cat.count;k++) {
            if(!peq_parse(cat.entries[k].settings,&cp,cerr,sizeof cerr)) { fprintf(stderr,"catalog %zu: %s\n%s\n",k,cerr,cat.entries[k].display); assert(0); }
            DSP cd;
            if(!peq_build(&cp,48000,&cd,cerr,sizeof cerr)) { fprintf(stderr,"catalog %zu build: %s\n%s\n",k,cerr,cat.entries[k].display); assert(0); }
        }
        catalog_free(&cat);
    }
    puts("PASS: parser, filter response, channel isolation, clipping, preset rules, missed/duplicate route events, watchdog gating and catalog");
}
