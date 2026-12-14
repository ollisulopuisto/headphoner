// Run from the repo root: cc -O2 -Isrc src/peq.c tests/bench_peq.c -lm -o /tmp/bench-peq
// Then run /tmp/bench-peq with a band count, e.g. 0, 1, 10, or 32.
#include "peq.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
static double now(void) {struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t); return t.tv_sec*1e9+t.tv_nsec;}
int main(int argc, char **argv) {
  if(argc!=2) return 1;
  enum { frames=480000 }; static float l[frames],r[frames];
  size_t n=strtoul(argv[1],NULL,10); if(n>PEQ_MAX) return 1; Profile p={.preamp=-3,.count=n}; DSP d; char err[128];
  for(size_t i=0;i<n;i++) p.bands[i]=(Band){PEAK,100.0+210*i,i%2?3:-3,.8};
  if(!peq_build(&p,48000,&d,err,sizeof err)){puts(err);return 1;}
  uint32_t s=17;
  for(int i=0;i<frames;i++){s=s*1664525u+1013904223u;l[i]=((s>>16)-32768.0f)/65536; s=s*1664525u+1013904223u;r[i]=((s>>16)-32768.0f)/65536;}
  double start=now(); for(int i=0;i<frames;i++) peq_frame(&d,&l[i],&r[i]); double ns=(now()-start)/frames;
  printf("%zu %.2f %a %a\n",n,ns,(double)l[frames-1],(double)r[frames-1]);
}
