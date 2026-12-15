#include "../src/peq.h"
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    char *text=NULL;
    size_t capacity=0, profiles=0;
    ssize_t size;
    const double rates[]={44100,48000,88200,96000};
    while((size=getdelim(&text,&capacity,0,stdin))>=0) {
        Profile profile;
        DSP dsp;
        char why[256];
        profiles++;
        if(size<2 || text[size-1] || !peq_parse(text,&profile,why,sizeof why) || !profile.count) {
            fprintf(stderr,"Invalid PEQ at catalog row %zu\n",profiles); free(text); return 1;
        }
        for(size_t i=0;i<sizeof rates/sizeof *rates;i++) if(!peq_build(&profile,rates[i],&dsp,why,sizeof why)) {
            fprintf(stderr,"Catalog row %zu at %.0f Hz: %s\n",profiles,rates[i],why); free(text); return 1;
        }
    }
    free(text);
    if(ferror(stdin) || profiles!=648) return 1;
    printf("PASS: %zu catalog presets parse and build at all four test rates\n",profiles);
    return 0;
}
