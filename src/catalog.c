#include "catalog.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

static bool ci_contains(const char *haystack, const char *needle) {
    size_t n=strlen(needle);
    if (!n) return true;
    for (const char *p=haystack; *p; p++)
        if (!strncasecmp(p,needle,n)) return true;
    return false;
}
bool catalog_load(const char *path, Catalog *out) {
    FILE *f=fopen(path,"rb");
    if (!f) return false;
    Catalog c={0};
    char *line=NULL; size_t cap=0; ssize_t len; bool ok=true;
    while (ok && (len=getline(&line,&cap,f))>=0) {
        while (len>0 && (line[len-1]=='\n' || line[len-1]=='\r')) line[--len]=0;
        if (len<2 || line[0]!='E' || line[1]!='\t') continue;
        char *copy=strdup(line+2);
        if (!copy) { ok=false; break; }
        char *settings=strchr(copy,'\t');
        if (!settings) { free(copy); ok=false; break; }
        *settings++=0;
        if (!*copy || !*settings || strlen(settings)>131072) { free(copy); ok=false; break; }
        char *s=settings;
        for (char *p=settings; *p; p++) { if (p[0]=='\\' && p[1]=='n') { *s++='\n'; p++; } else *s++=*p; }
        *s=0;
        CatalogEntry *next=realloc(c.entries,(c.count+1)*sizeof *next);
        if (!next) { free(copy); ok=false; break; }
        c.entries=next;
        c.entries[c.count++]=(CatalogEntry){copy,copy,settings};
    }
    free(line);
    fclose(f);
    if (!ok || !c.count) { catalog_free(&c); return false; }
    *out=c;
    return true;
}
size_t catalog_search(const Catalog *c, const char *query, size_t *indices, size_t cap) {
    size_t n=0;
    if (!query) return 0;
    for (size_t i=0;i<c->count && n<cap;i++)
        if (ci_contains(c->entries[i].display,query)) indices[n++]=i;
    return n;
}
void catalog_free(Catalog *c) {
    if (!c) return;
    for (size_t i=0;i<c->count;i++) free(c->entries[i].storage);
    free(c->entries);
    c->entries=NULL; c->count=0;
}
