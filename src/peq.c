#include "peq.h"
#include <ctype.h>
#include <float.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <stdarg.h>

static bool bad(char *msg,size_t cap,const char *fmt,...) {
    if (cap) { va_list a; va_start(a,fmt); vsnprintf(msg,cap,fmt,a); va_end(a); }
    return false;
}
static char *trim(char *s) {
    while (isspace((unsigned char)*s)) s++;
    char *e=s+strlen(s); while(e>s && isspace((unsigned char)e[-1])) *--e=0;
    return s;
}
static bool val(const char *s,double *v) {
    char *end; if(!s || !*s) return false;
    *v=strtod(s,&end); return !*end && isfinite(*v);
}
static bool kind(const char *s, Filter *v) {
    // AutoEq's EqualizerAPO export uses the center-frequency shelf names.
    if(!strcasecmp(s,"LSC")) { *v=LSHELF; return true; }
    if(!strcasecmp(s,"HSC")) { *v=HSHELF; return true; }
    const char *names[]={"PK","LS","HS","LP","HP","NO","AP","BP"};
    for (int i=0;i<8;i++) if(!strcasecmp(s,names[i])) { *v=(Filter)i; return true; }
    return false;
}
bool peq_parse(const char *text,Profile *out,char *err,size_t cap) {
    if (!text || strlen(text)>131072) return bad(err,cap,"File exceeds 128 KB or is empty.");
    Profile p={0}; bool pre=false; unsigned line=0;
    if (!strncmp(text,"\xef\xbb\xbf",3)) text+=3;
    for (const char *start=text; *start;) {
        const char *end=strchr(start,'\n'); if (!end) end=start+strlen(start);
        size_t len=(size_t)(end-start); line++;
        if (len>=512) return bad(err,cap,"Line %u is too long.",line);
        char buf[512]; memcpy(buf,start,len); buf[len]=0; start=*end?end+1:end;
        char *hash=strchr(buf,'#'); if(hash)*hash=0;
        char *s=trim(buf); if(!*s || *s==';') continue;
        char *colon=strchr(s,':'); if(!colon) return bad(err,cap,"Line %u: expected Preamp: or Filter n:.",line);
        *colon=0; s=trim(s);
        char *kv[17],*save=NULL; size_t n=0;
        for(char *t=strtok_r(colon+1," \t\r",&save);t;t=strtok_r(NULL," \t\r",&save)) {
            if(n==17) return bad(err,cap,"Line %u: too many fields.",line);
            kv[n++]=t;
        }
        if(!strcasecmp(s,"Preamp")) {
            if(pre || n!=2 || strcasecmp(kv[1],"dB") || !val(kv[0],&p.preamp) || p.preamp< -40 || p.preamp>12)
                return bad(err,cap,"Line %u: expected one preamp between -40 and +12 dB.",line);
            pre=true; continue;
        }
        if(strncasecmp(s,"Filter",6) || (s[6] && !isspace((unsigned char)s[6]))) return bad(err,cap,"Line %u: unsupported directive.",line);
        char *num=trim(s+6); if(!*num) return bad(err,cap,"Line %u: invalid filter number.",line);
        for(char *t=num;*t;t++) if(!isdigit((unsigned char)*t)) return bad(err,cap,"Line %u: invalid filter number.",line);
        if(n && !strcasecmp(kv[0],"OFF")) continue;
        if(n<2 || strcasecmp(kv[0],"ON") || p.count==PEQ_MAX) return bad(err,cap,"Line %u: expected ON and at most %d enabled bands.",line,PEQ_MAX);
        Band b={.q=.7071067811865476};
        if(!kind(kv[1],&b.kind)) return bad(err,cap,"Line %u: unsupported filter type. Use PK, LS/LSC, HS/HSC, LP, HP, NO, AP or BP.",line);
        bool hz=false,db=false,q=false;
        for(size_t i=2;i<n;) {
            if(!hz && !strcasecmp(kv[i],"Fc") && i+2<n && !strcasecmp(kv[i+2],"Hz") && val(kv[i+1],&b.hz)) {hz=true;i+=3;}
            else if(!db && !strcasecmp(kv[i],"Gain") && i+2<n && !strcasecmp(kv[i+2],"dB") && val(kv[i+1],&b.db)) {db=true;i+=3;}
            else if(!q && !strcasecmp(kv[i],"Q") && i+1<n && val(kv[i+1],&b.q)) {q=true;i+=2;}
            else return bad(err,cap,"Line %u: invalid or repeated Fc, Gain or Q.",line);
        }
        bool needs=b.kind==PEAK || b.kind==LSHELF || b.kind==HSHELF;
        if(!hz || (needs && !db) || (!needs && db && b.db!=0) || b.hz<10 || b.hz>30000 || fabs(b.db)>24 || b.q<.10 || b.q>20)
            return bad(err,cap,"Line %u: invalid frequency, gain or Q.",line);
        p.bands[p.count++]=b;
    }
    if(!p.count && !pre) return bad(err,cap,"No enabled filters or preamp found.");
    *out=p; return true;
}

bool peq_build(const Profile *p,double rate,DSP *out,char *err,size_t cap) {
    if(!isfinite(rate) || rate< 22050 || rate>384000 || p->count>PEQ_MAX) return bad(err,cap,"Unsupported audio format.");
    DSP d={.count=p->count,.preamp=(float)pow(10,p->preamp/20)};
    for(size_t i=0;i<p->count;i++) {
        Band b=p->bands[i];
        if(b.hz>=rate*.5) return bad(err,cap,"Band %zu exceeds this output's Nyquist frequency.",i+1);
        double w=6.283185307179586*b.hz/rate, c=cos(w), alpha=sin(w)/(2*b.q), A=pow(10,b.db/40), beta=2*sqrt(A)*alpha;
        double b0,b1,b2,a0=1+alpha,a1=-2*c,a2=1-alpha;
        switch(b.kind) {
            case PEAK: b0=1+alpha*A; b1=-2*c; b2=1-alpha*A; a0=1+alpha/A; a2=1-alpha/A; break;
            case LSHELF: b0=A*((A+1)-(A-1)*c+beta); b1=2*A*((A-1)-(A+1)*c); b2=A*((A+1)-(A-1)*c-beta);
                a0=(A+1)+(A-1)*c+beta; a1=-2*((A-1)+(A+1)*c); a2=(A+1)+(A-1)*c-beta; break;
            case HSHELF: b0=A*((A+1)+(A-1)*c+beta); b1=-2*A*((A-1)+(A+1)*c); b2=A*((A+1)+(A-1)*c-beta);
                a0=(A+1)-(A-1)*c+beta; a1=2*((A-1)-(A+1)*c); a2=(A+1)-(A-1)*c-beta; break;
            case LOWPASS: b0=b2=(1-c)/2; b1=1-c; break;
            case HIGHPASS: b0=b2=(1+c)/2; b1=-(1+c); break;
            case NOTCH: b0=b2=1; b1=-2*c; break;
            case ALLPASS: b0=1-alpha; b1=-2*c; b2=1+alpha; break;
            case BANDPASS: b0=alpha; b1=0; b2=-alpha; break;
            default: return bad(err,cap,"Unknown band type.");
        }
        Coeff f={(float)(b0/a0),(float)(b1/a0),(float)(b2/a0),(float)(a1/a0),(float)(a2/a0)};
        if (!(1.0+(double)f.a1+f.a2>0 && 1.0-(double)f.a1+f.a2>0 && fabs(f.a2)<1))
            return bad(err,cap,"Band %zu is unstable at this sample rate.",i+1);
        d.co[i]=f;
    }
    *out=d; return true;
}
static inline float apply_band(Coeff c,float z[2],float x) {
    float y=c.b0*x+z[0]; z[0]=c.b1*x-c.a1*y+z[1]; z[1]=c.b2*x-c.a2*y;
    // The guards cost more than the filter does, so they take one branch each in the
    // common case: a finite, ordinary state asks three comparisons of one branch, and
    // two states above the denormal threshold ask one more. A NaN or an infinity fails
    // every comparison, so it is caught exactly as isfinite would catch it.
    if(!(fabsf(y)<=FLT_MAX && fabsf(z[0])<=FLT_MAX && fabsf(z[1])<=FLT_MAX)) { z[0]=z[1]=0; y=0; }
    if(fabsf(z[0])<1e-20f || fabsf(z[1])<1e-20f) {
        if(fabsf(z[0])<1e-20f) z[0]=0;
        if(fabsf(z[1])<1e-20f) z[1]=0;
    }
    return y;
}
void peq_frame(DSP *d,float *l,float *r) {
    float a=isfinite(*l)?*l*d->preamp:0, b=isfinite(*r)?*r*d->preamp:0;
    // Both channels use the same coefficients but keep separate filter history.
    for(size_t i=0;i<d->count;i++) {
        Coeff c=d->co[i];
        a=apply_band(c,d->z[0][i],a);
        b=apply_band(c,d->z[1][i],b);
    }
    float peak=fmaxf(fabsf(a),fabsf(b));
    if(peak>1) {a/=peak;b/=peak;}
    *l=a;*r=b;
}
Jack jack_mode(const char *s) {
    if(!s || !*s) return JACK_UNKNOWN;
    if(!strcmp(s,"Unplugged")) return JACK_EMPTY;
    if(!strcmp(s,"Low Impedance")) return JACK_LOW;
    if(!strcmp(s,"High Impedance")) return JACK_HIGH;
    return JACK_OTHER;
}
size_t peq_assignment_count(Jack mode,const Jack *bindings,size_t count) {
    if(mode!=JACK_LOW && mode!=JACK_HIGH) return 0;
    size_t matches=0;
    for(size_t i=0;i<count;i++) if(bindings[i]==mode) matches++;
    return matches;
}
bool peq_move_assignment(Jack mode,Jack *bindings,const bool *ready,size_t count,
                         size_t slot,const size_t *expected,size_t expected_count,Jack previous) {
    if((mode!=JACK_LOW && mode!=JACK_HIGH) || slot>=count || !ready[slot] || bindings[slot]!=previous) return false;
    size_t seen=0;
    for(size_t i=0;i<count;i++) if(bindings[i]==mode) {
        if(seen==expected_count || expected[seen++]!=i) return false;
    }
    if(seen!=expected_count) return false;
    for(size_t i=0;i<expected_count;i++) bindings[expected[i]]=JACK_UNKNOWN;
    bindings[slot]=mode;
    return true;
}
ptrdiff_t peq_choose(Jack j,const Jack *b,const bool *ready,size_t count,ptrdiff_t manual,bool bypass) {
    if(bypass || j==JACK_EMPTY || j==JACK_UNKNOWN) return -1;
    if(manual>=0 && (size_t)manual<count && ready[manual]) return manual;
    if(j!=JACK_LOW && j!=JACK_HIGH) return -1;
    ptrdiff_t match=-1;
    for(size_t i=0;i<count;i++) if(b[i]==j) { if(match>=0) return -1; match=(ptrdiff_t)i; }
    return match>=0 && ready[match] ? match : -1;
}

size_t peq_next_import_slot(const bool *ready, size_t count) {
    for(size_t i=0;i<count;i++) if(!ready[i]) return i;
    return count;
}

SlotAction peq_slot_action(bool ready,bool canPlay) {
    return !ready ? SLOT_IMPORT : canPlay ? SLOT_SELECT : SLOT_UNAVAILABLE;
}
